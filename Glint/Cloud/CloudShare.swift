import AppKit

/// A capture's Glint Cloud link, kept in its history folder's metadata.
struct CloudLink: Codable, Equatable {
    let id: String
    /// The share page.
    let url: URL
    /// The file itself (for Markdown and the like).
    let fileURL: URL
    let uploaded: Date
    let expires: Date
    /// The capture's file name when it was uploaded (Markdown's alt text). Older records have none.
    var name: String?

    var isExpired: Bool { expires <= Date() }
}

/// Uploads captures to Glint Cloud and hands out their links: what Quick Access, History and pins call.
@Observable
final class CloudShare {
    static let shared = CloudShare()

    enum State: Equatable {
        case uploading(Double)
        /// Just uploaded (shown briefly as "Link copied").
        case done
    }

    /// Uploads in flight (and just finished), by file.
    private(set) var states: [URL: State] = [:]
    /// Links uploaded or deleted this session, over what History read from disk (`.some(nil)` = deleted).
    private(set) var changedLinks: [URL: CloudLink?] = [:]

    private init() {}

    /// The file's current link: none when it expired or the file changed since it was uploaded.
    func link(for file: URL) -> CloudLink? { link(for: file, stored: HistoryStore.shared.cloudLink(for: file)) }

    /// The same, for a link already read from disk (History's entries).
    func link(for file: URL, stored: CloudLink?) -> CloudLink? {
        let link: CloudLink? = if let changed = changedLinks[file] { changed } else { stored }
        guard let link, !link.isExpired else { return nil }
        let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        return modified > link.uploaded.addingTimeInterval(1) ? nil : link
    }

    /// The "Upload to Glint Cloud" after-capture action, when it's on for this kind of capture.
    static func uploadAfterCapture(_ file: URL, kind: CaptureKind) {
        guard GlintCloud.isAvailable, Defaults[Prefs.afterCapture(.uploadToCloud, kind)] else { return }
        shared.share(file)
    }

    /// "Glint Cloud Library" (menu bar, shortcut, `glint://open-cloud-library`): the library window.
    static func openLibrary() {
        CloudLibraryWindow.show()
    }

    /// Bumped when "Who Can See" changed something, so Settings › Cloud reloads its list.
    private(set) var accessVersion = 0

    func accessChanged() { accessVersion += 1 }

    /// Opens one of this account's uploads or collections in the browser, signed in, so ones that aren't public open too.
    static func openOwned(_ item: GlintCloud.CloudItem, fallback: URL) {
        Task {
            let url = (try? await GlintCloud.libraryLink(opening: item)) ?? fallback
            NSWorkspace.shared.open(url)
        }
    }

    /// "Upload Last Capture" (menu bar, shortcut, `glint://upload-last-capture`).
    /// The newest capture (also after a relaunch, from the history). Uploaded already: its link is copied again, no
    /// second upload; uploading right now: the progress shows. The upload's progress shows in a toast, as nothing
    /// else on screen may show it.
    static func uploadLastCapture() {
        let file = HistoryStore.shared.lastCapture?.fileURL ?? HistoryStore.shared.entries().first?.fileURL
        guard GlintCloud.isAvailable, let file, FileManager.default.fileExists(atPath: file.path) else { NSSound.beep(); return }
        shared.share(file, showsProgress: true)
    }

    /// Copies the file's link, uploading it first if it has none yet. `showsProgress`: a toast follows the upload
    /// (for uploads started where no Quick Access card or History shows it), and says so when it was uploaded before.
    func share(_ file: URL, showsProgress: Bool = false) {
        guard GlintCloud.isAvailable else { return }
        if let state = states[file] {
            if showsProgress, case .uploading = state { Toast.showUpload(of: file) }
            return
        }
        if let link = link(for: file) {
            copyAndAnnounce(link, again: showsProgress)
            return
        }
        guard confirmFirstUpload() else { return }
        states[file] = .uploading(0)
        if showsProgress { Toast.showUpload(of: file) }
        Task {
            do {
                let result = try await GlintCloud.upload(file) { fraction in
                    if case .uploading = self.states[file] { self.states[file] = .uploading(fraction) }
                }
                let link = CloudLink(id: result.id, url: result.url, fileURL: result.fileURL, uploaded: Date(), expires: result.expiresAt,
                                     name: file.lastPathComponent)
                HistoryStore.shared.setCloudLink(link, for: file)
                Task { await CloudText.send(file, id: result.id) }
                changedLinks[file] = link
                states[file] = .done
                copyAndAnnounce(link)
                try? await Task.sleep(for: .seconds(1.6))
                if states[file] == .done { states[file] = nil }
            } catch {
                states[file] = nil
                if showsProgress { Toast.dismiss() }
                glintLog("Glint Cloud upload failed: \(error)")
                showFailure(error, title: "Couldn't upload to Glint Cloud")
            }
        }
    }

    /// Copies a link in the format chosen in Settings › Cloud and returns what was copied.
    @discardableResult
    func copy(url: URL, fileURL: URL, name: String?) -> String {
        let title = (name.map { ($0 as NSString).deletingPathExtension } ?? "Capture").replacingOccurrences(of: "[", with: "(")
            .replacingOccurrences(of: "]", with: ")")
        let isImage = ["png", "jpg", "jpeg", "gif", "heic", "tiff"].contains(fileURL.pathExtension.lowercased())
        let text = switch Defaults[Prefs.cloudCopyFormat] {
        case .link: url.absoluteString
        case .file: fileURL.absoluteString
        case .markdown: isImage ? "![\(title)](\(fileURL.absoluteString))" : "[\(title)](\(url.absoluteString))"
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return text
    }

    @discardableResult
    func copy(_ link: CloudLink) -> String { copy(url: link.url, fileURL: link.fileURL, name: link.name) }

    /// Copies the link and says so in a toast (with an Open button).
    /// `again`: it was uploaded before, and the toast says so (nothing was uploaded this time).
    private func copyAndAnnounce(_ link: CloudLink, again: Bool = false) {
        let text = copy(link)
        let copied = Defaults[Prefs.cloudCopyFormat] == .markdown ? "Markdown copied" : "Link copied"
        Toast.show(title: again ? "Already uploaded · \(copied)" : copied, detail: text, link: link.url)
    }

    /// Deletes the file's upload after asking: its link stops working.
    func deleteUpload(of file: URL) {
        guard let link = link(for: file) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete this upload?"
        alert.informativeText = "The link stops working for everyone who has it. The capture stays on your Mac."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        guard run(alert) == .alertFirstButtonReturn else { return }
        Task {
            do {
                try await GlintCloud.delete(id: link.id)
                forget(file)
                Toast.show(title: "Upload deleted", detail: link.url.absoluteString)
            } catch {
                showFailure(error, title: "Couldn't delete the upload")
            }
        }
    }

    /// Deletes every upload from this Mac (Settings › Cloud). The caller asks first.
    func deleteAll() async throws {
        try await GlintCloud.deleteAll()
        for entry in HistoryStore.shared.entries() where entry.cloud != nil || changedLinks[entry.fileURL] != nil {
            forget(entry.fileURL)
        }
    }

    /// Deletes an upload listed in Settings › Cloud, and forgets its link on the capture it came from.
    func delete(_ upload: GlintCloud.RemoteUpload) async throws {
        try await GlintCloud.delete(id: upload.id)
        for entry in HistoryStore.shared.entries() {
            let stored: CloudLink? = if let changed = changedLinks[entry.fileURL] { changed } else { entry.cloud }
            if stored?.id == upload.id { forget(entry.fileURL) }
        }
    }

    private func forget(_ file: URL) {
        HistoryStore.shared.setCloudLink(nil, for: file)
        changedLinks[file] = .some(nil)
    }

    /// The first upload explains what Glint Cloud does with it.
    private func confirmFirstUpload() -> Bool {
        guard !Defaults[Prefs.cloudAcceptedTerms] else { return true }
        let alert = NSAlert()
        alert.messageText = "Upload to Glint Cloud (Beta)?"
        alert.informativeText = """
            Glint uploads the capture and copies a link to it. Anyone with the link can see it.

            Uploads are deleted after 30 days, and storage is limited during the beta. You can delete uploads any time in Settings › Cloud.
            """
        alert.addButton(withTitle: "Upload")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Terms…")
        while true {
            switch run(alert) {
            case .alertFirstButtonReturn:
                Defaults[Prefs.cloudAcceptedTerms] = true
                return true
            case .alertThirdButtonReturn:
                if let terms = GlintCloud.serverURL?.appending(path: "terms") { NSWorkspace.shared.open(terms) }
            default:
                return false
            }
        }
    }

    private func showFailure(_ error: Error, title: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = (error as? GlintCloud.Failure)?.message ?? error.localizedDescription
        alert.addButton(withTitle: "OK")
        if (error as? GlintCloud.Failure)?.isQuotaExceeded == true { alert.addButton(withTitle: "Open Cloud Settings") }
        if run(alert) == .alertSecondButtonReturn { SettingsWindowController.shared.show(pane: .cloud) }
    }

    /// Alerts step in front of the History overlay, which otherwise covers them.
    private func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        if CaptureHistory.shared.isVisible { return CaptureHistory.shared.runAlert(alert) }
        NSApp.bringToFront()
        return alert.runModal()
    }
}

/// The Share menu everywhere in Glint: the system's services, with Glint Cloud first when this build has it.
final class SharePicker: NSObject, NSSharingServicePickerDelegate {
    /// The picker's delegate is weak: the one on screen is kept here.
    private static var current: SharePicker?

    static func show(_ file: URL, relativeTo rect: NSRect, of view: NSView, preferredEdge: NSRectEdge) {
        let picker = NSSharingServicePicker(items: [file])
        let helper = SharePicker()
        current = helper
        picker.delegate = helper
        picker.show(relativeTo: rect, of: view, preferredEdge: preferredEdge)
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, sharingServicesForItems items: [Any],
                              proposedSharingServices proposed: [NSSharingService]) -> [NSSharingService] {
        guard GlintCloud.isAvailable, let file = items.first as? URL,
              let icon = NSImage(systemSymbolName: "cloud.fill", accessibilityDescription: "Glint Cloud") else { return proposed }
        let cloud = NSSharingService(title: "Glint Cloud", image: icon, alternateImage: nil) { CloudShare.shared.share(file) }
        return [cloud] + proposed
    }
}

/// The text Glint found in an uploaded screenshot goes to Glint Cloud too, so the library finds uploads by it.
enum CloudText {
    private static let sentKey = "cloud.textSent"

    /// Sends a capture's text for its upload (read now if the history hasn't yet); videos and GIFs have none.
    static func send(_ file: URL, id: String) async {
        guard ["png", "jpg", "jpeg", "heic", "tiff"].contains(file.pathExtension.lowercased()) else { return }
        var text = HistoryStore.shared.text(for: file)
        if text == nil, let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            text = TextRecognizer.text(from: await TextRecognizer.recognize(image, scale: 1), keepLineBreaks: true)
            if let text { HistoryStore.shared.setText(text, for: file) }
        }
        guard let text else { return }
        // Nothing to find in it: counts as sent.
        if !text.isEmpty { guard (try? await GlintCloud.setText(id: id, text: text)) != nil else { return } }
        var sent = Set(UserDefaults.standard.stringArray(forKey: sentKey) ?? [])
        sent.insert(id)
        UserDefaults.standard.set(Array(sent), forKey: sentKey)
    }

    /// Sends the text of uploads (by id, with their file in the history) that went up before it was sent along.
    static func catchUp(_ files: [String: URL]) async {
        let sent = Set(UserDefaults.standard.stringArray(forKey: sentKey) ?? [])
        for (id, file) in files where !sent.contains(id) { await send(file, id: id) }
    }
}
