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

    /// Copies the file's link, uploading it first if it has none yet.
    func share(_ file: URL) {
        guard GlintCloud.isAvailable, states[file] == nil else { return }
        if let link = link(for: file) {
            copy(link)
            Toast.show(title: "Link copied", detail: link.url.absoluteString, link: link.url)
            return
        }
        guard confirmFirstUpload() else { return }
        states[file] = .uploading(0)
        Task {
            do {
                let result = try await GlintCloud.upload(file) { [weak self] fraction in
                    if case .uploading = self?.states[file] { self?.states[file] = .uploading(fraction) }
                }
                let link = CloudLink(id: result.id, url: result.url, fileURL: result.fileURL, uploaded: Date(), expires: result.expiresAt)
                HistoryStore.shared.setCloudLink(link, for: file)
                changedLinks[file] = link
                copy(link)
                states[file] = .done
                Toast.show(title: "Link copied", detail: link.url.absoluteString, link: link.url)
                try? await Task.sleep(for: .seconds(1.6))
                if states[file] == .done { states[file] = nil }
            } catch {
                states[file] = nil
                glintLog("Glint Cloud upload failed: \(error)")
                showFailure(error, title: "Couldn't upload to Glint Cloud")
            }
        }
    }

    func copy(_ link: CloudLink) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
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
