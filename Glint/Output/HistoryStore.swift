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
        var id: URL { fileURL }
        var isVideo: Bool { ["mp4", "mov", "m4v"].contains(fileURL.pathExtension.lowercased()) }
        var isGIF: Bool { fileURL.pathExtension.lowercased() == "gif" }
        var folder: URL { fileURL.deletingLastPathComponent() }
    }

    private struct Metadata: Codable {
        var sourceApp: String?
        var cloud: CloudLink?
    }
    private static let metadataName = ".glint.json"

    func newFileURL(name: String, ext: String, sourceApp: String? = nil) -> URL {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let sourceApp, let data = try? Self.encoder.encode(Metadata(sourceApp: sourceApp)) {
            try? data.write(to: folder.appendingPathComponent(Self.metadataName))
        }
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
        guard let folder = historyFolder(of: file) else { return }
        var meta = metadata(in: folder) ?? Metadata()
        meta.cloud = link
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
            return Entry(fileURL: file, date: date, sourceApp: meta?.sourceApp, isProject: isProject, cloud: meta?.cloud)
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
