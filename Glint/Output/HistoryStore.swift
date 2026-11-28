import AppKit

/// Keeps every capture in ~/Library/Application Support/Glint/History for "Capture History" and drag & drop.
/// Each capture has its own folder (so the file keeps its user-facing name) with a small metadata file.
final class HistoryStore {
    static let shared = HistoryStore()

    var lastCapture: CaptureItem?

    let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Glint/History", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// One capture in the history.
    struct Entry: Identifiable, Equatable {
        let fileURL: URL
        let date: Date
        /// Bundle id of the app that was in front when it was captured (shown as a badge).
        let sourceApp: String?
        /// A Studio Mode recording (its pointer, keys and camera are kept next to it, so it stays editable).
        var isProject = false
        /// Its Glint Cloud link, as last recorded (may have expired).
        var cloud: CloudLink?
        /// The text in it (screenshots; read by `TextIndexer`), nil until read.
        var text: String?
        var id: URL { fileURL }
        var isVideo: Bool { ["mp4", "mov", "m4v"].contains(fileURL.pathExtension.lowercased()) }
        var isGIF: Bool { fileURL.pathExtension.lowercased() == "gif" }
        var folder: URL { fileURL.deletingLastPathComponent() }
    }

    private struct Metadata: Codable {
        var sourceApp: String?
        var cloud: CloudLink?
        var text: String?
    }
    private static let metadataName = ".glint.json"

    func newFileURL(name: String, ext: String, sourceApp: String? = nil) -> URL {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let sourceApp, let data = try? Self.encoder.encode(Metadata(sourceApp: sourceApp)) {
            try? data.write(to: folder.appendingPathComponent(Self.metadataName))
        }
        // Its text is read once the file is written.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { TextIndexer.shared.run() }
        return folder.appendingPathComponent(name).appendingPathExtension(ext)
    }

    private func metadata(in folder: URL) -> Metadata? {
        (try? Data(contentsOf: folder.appendingPathComponent(Self.metadataName))).flatMap { try? Self.decoder.decode(Metadata.self, from: $0) }
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    /// The capture's folder, if the file is one of the history's captures.
    private func historyFolder(of file: URL) -> URL? {
        let folder = file.deletingLastPathComponent()
        return folder.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path ? folder : nil
    }

    /// The Glint Cloud link recorded for a capture (nil for files outside the history).
    func cloudLink(for file: URL) -> CloudLink? {
        historyFolder(of: file).flatMap { metadata(in: $0)?.cloud }
    }

    func setCloudLink(_ link: CloudLink?, for file: URL) {
        updateMetadata(of: file) { $0.cloud = link }
    }

    /// The text found in a capture (nil for files outside the history or not read yet).
    func text(for file: URL) -> String? {
        historyFolder(of: file).flatMap { metadata(in: $0)?.text }
    }

    func setText(_ text: String, for file: URL) {
        updateMetadata(of: file) { $0.text = text }
    }

    /// The text recognition's full result (lines and words with their boxes), kept beside the capture so the editor
    /// doesn't read the text again. Boxes are stored as fractions of the image (any scale fits).
    private struct StoredOCR: Codable {
        struct Box: Codable { var x, y, w, h: CGFloat }
        struct Word: Codable { var text: String; var box: Box; var start: Int; var end: Int }
        struct Line: Codable { var text: String; var box: Box; var words: [Word] }
        var lines: [Line]
    }
    private static let ocrName = ".glint-ocr.json"

    /// The stored lines for a capture, in the points of an image `size` big; nil when there's none.
    func ocrLines(for file: URL, size: CGSize) -> [TextRecognizer.Line]? {
        guard let folder = historyFolder(of: file),
              let data = try? Data(contentsOf: folder.appendingPathComponent(Self.ocrName)),
              let stored = try? JSONDecoder().decode(StoredOCR.self, from: data) else { return nil }
        func rect(_ b: StoredOCR.Box) -> CGRect { CGRect(x: b.x * size.width, y: b.y * size.height, width: b.w * size.width, height: b.h * size.height) }
        return stored.lines.map { line in
            TextRecognizer.Line(text: line.text, rect: rect(line.box), words: line.words.map {
                TextRecognizer.Word(text: $0.text, rect: rect($0.box), start: $0.start, end: $0.end, lineText: line.text)
            })
        }
    }

    /// Keeps a capture's lines (in the points of an image `size` big) and its plain text.
    func setOCR(_ lines: [TextRecognizer.Line], size: CGSize, for file: URL) {
        guard let folder = historyFolder(of: file), size.width > 0, size.height > 0 else { return }
        func box(_ r: CGRect) -> StoredOCR.Box { StoredOCR.Box(x: r.minX / size.width, y: r.minY / size.height, w: r.width / size.width, h: r.height / size.height) }
        let stored = StoredOCR(lines: lines.map { line in
            StoredOCR.Line(text: line.text, box: box(line.rect), words: line.words.map { StoredOCR.Word(text: $0.text, box: box($0.rect), start: $0.start, end: $0.end) })
        })
        if let data = try? JSONEncoder().encode(stored) { try? data.write(to: folder.appendingPathComponent(Self.ocrName)) }
        setText(TextRecognizer.text(from: lines, keepLineBreaks: true), for: file)
    }

    private func updateMetadata(of file: URL, _ change: (inout Metadata) -> Void) {
        guard let folder = historyFolder(of: file) else { return }
        var meta = metadata(in: folder) ?? Metadata()
        change(&meta)
        if let data = try? Self.encoder.encode(meta) { try? data.write(to: folder.appendingPathComponent(Self.metadataName)) }
    }

    /// Every capture, newest first.
    func entries() -> [Entry] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
        return folders.compactMap { folder -> Entry? in
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            let kinds = ["png", "jpg", "jpeg", "heic", "tiff", "gif", "mp4", "mov", "m4v"]
            guard let file = files.first(where: { kinds.contains($0.pathExtension.lowercased()) }) else { return nil }
            let date = (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let meta = metadata(in: folder)
            let isProject = fm.fileExists(atPath: StudioRecording.folder(for: file).appendingPathComponent("studio.json").path)
            return Entry(fileURL: file, date: date, sourceApp: meta?.sourceApp, isProject: isProject, cloud: meta?.cloud, text: meta?.text)
        }
        .sorted { $0.date > $1.date }
    }

    /// Deletes a capture for good. (The history is the only safety net: what leaves Quick Access stays here until
    /// "Keep history" runs out.)
    func delete(_ entry: Entry) {
        QuickAccessManager.shared.close(file: entry.fileURL)
        try? FileManager.default.removeItem(at: entry.folder)
        if lastCapture?.fileURL == entry.fileURL { lastCapture = nil }
    }

    /// "Clear History": everything is deleted.
    func clear() {
        entries().forEach(delete)
        lastCapture = nil
    }

    /// What's older than this leaves the history ("Keep history": 0 = forever, -1 = never keep).
    private var keepCutoff: Date? {
        let days = Defaults[Prefs.historyDays]
        guard days != 0 else { return nil }
        // "Never" still keeps the last hour, so open overlays and editors keep their files.
        return Date().addingTimeInterval(days < 0 ? -3600 : -Double(days) * 86_400)
    }

    /// Deletes captures older than the "Keep history" setting. Also removes what an older version kept in its Trash.
    func prune() {
        if let cutoff = keepCutoff {
            for entry in entries() where entry.date < cutoff && !QuickAccessManager.shared.isShowing(entry.fileURL) { delete(entry) }
        }
        let oldTrash = directory.deletingLastPathComponent().appendingPathComponent("Trash", isDirectory: true)
        if FileManager.default.fileExists(atPath: oldTrash.path) { try? FileManager.default.removeItem(at: oldTrash) }
    }
}

/// Reads the text in every screenshot of the history, in the background, one after another: new captures a moment
/// after they're saved, older ones once (on launch). Capture History and Glint Cloud search it.
final class TextIndexer {
    static let shared = TextIndexer()
    private var running = false
    private var again = false

    func run() {
        guard !running else { again = true; return }
        running = true
        Task {
            repeat {
                again = false
                for entry in HistoryStore.shared.entries() where entry.text == nil && !entry.isVideo && !entry.isGIF {
                    await index(entry.fileURL)
                }
            } while again
            running = false
            NotificationCenter.default.post(name: Self.didIndex, object: nil)
        }
    }

    static let didIndex = Notification.Name("GlintTextIndexed")

    /// Reads one file's text and keeps it with the capture ("" when there is none, so it isn't read again).
    private func index(_ file: URL) async {
        let age = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { -$0.timeIntervalSinceNow } ?? 0
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            // Still being written: next time. Unreadable for a while: nothing to find.
            if age > 30 { HistoryStore.shared.setText("", for: file) }
            return
        }
        let lines = await TextRecognizer.recognize(image, scale: 1)
        HistoryStore.shared.setOCR(lines, size: CGSize(width: image.width, height: image.height), for: file)
    }
}
