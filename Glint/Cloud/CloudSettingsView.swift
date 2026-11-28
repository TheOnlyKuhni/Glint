import QuickLookThumbnailing
import SwiftUI

/// Settings › Cloud: what Glint Cloud is, how links are copied, this Mac's storage (and asking for more), its uploads,
/// and deleting them.
struct CloudSettingsView: View {
    @State private var usage: GlintCloud.Usage?
    @State private var loadError: String?
    @State private var loading = false
    @State private var confirmingDelete = false
    @State private var deleting = false
    @State private var requestingSpace = false
    @State private var uploads: [GlintCloud.RemoteUpload] = []
    @State private var account: GlintCloud.Account?
    @State private var collections: [GlintCloud.Collection] = []
    /// Captures in the history by the id of their upload, for thumbnails.
    @State private var localFiles: [String: URL] = [:]
    @State private var pendingDelete: GlintCloud.RemoteUpload?
    @AppStorage(Prefs.cloudCopyFormat) private var copyFormat
    @AppStorage(Prefs.cloudDefaultVisibility) private var defaultVisibility

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("Glint Cloud").font(.system(size: 13, weight: .semibold))
                        BetaBadge()
                    }
                    Text("Upload a capture and get a link you can paste anywhere: with the cloud button on a Quick Access card, Glint Cloud in any Share menu, \"Upload Last Capture\" in the menu bar, or automatically after each capture (Settings › General).")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }

            Section("Library") {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button("Open in Browser") {
                            Task { if let url = try? await GlintCloud.libraryLink() { NSWorkspace.shared.open(url) } }
                        }
                        Button("Open Library…") { CloudLibraryWindow.show() }
                    }
                } label: {
                    Text("Your uploads and collections")
                    Text("Browse, search, rename and share them, and choose who can see each one.")
                }
            }

            Section("Sharing") {
                Picker(selection: $defaultVisibility) {
                    ForEach([CloudVisibility.everyone, .onlyMe, .password]) { option in
                        Label(option.title, systemImage: option.symbol).tag(option)
                    }
                } label: {
                    Text("New uploads can be seen by")
                    Text("Change it for one upload with its button in the list below, or the cloud badge in Capture History.")
                }
                if defaultVisibility == .password { DefaultPasswordRow() }
                Picker(selection: $copyFormat) {
                    ForEach(CloudCopyFormat.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("After uploading, copy")
                    if copyFormat == .markdown { Text("Images paste as ![name](file link), videos as [name](page link).") }
                }
            }

            Section("Storage") {
                storage
                if let usage {
                    LabeledContent("Uploads are kept for", value: usage.keepDays == 1 ? "1 day" : "\(usage.keepDays) days")
                    LabeledContent("Largest upload", value: usage.uploads == 0 ? "None" : GlintCloud.bytes(usage.largestUpload))
                    LabeledContent("File size limit", value: GlintCloud.bytes(usage.maxFileSize))
                    LabeledContent {
                        Button("Request More Space…") { requestingSpace = true }
                            .disabled(Self.askedRecently(usage))
                    } label: {
                        Text("Need more space?")
                        if let asked = usage.spaceRequestedAt, Self.askedRecently(usage) {
                            Text("You asked \(asked.formatted(.relative(presentation: .named))). Your limit goes up here once it's granted.")
                        } else {
                            Text("Ask for a bigger limit for this Mac.")
                        }
                    }
                }
            }

            if !uploads.isEmpty {
                Section("Uploads") {
                    ForEach(uploads) { upload in
                        UploadRow(upload: upload, localFile: localFiles[upload.id]) { pendingDelete = upload }
                    }
                }
            }

            if usage != nil { CloudCollectionsSection(collections: collections) { Task { await refresh() } } }

            CloudAccountSections(account: account) { Task { await refresh() } }

            Section {
                LabeledContent {
                    Button("Delete All Uploads…", role: .destructive) { confirmingDelete = true }
                        .disabled(deleting || (usage?.uploads ?? 0) == 0)
                } label: {
                    Text("Delete all uploads")
                    Text("Every link you shared stops working. Your captures stay on this Mac.")
                }
                if let terms = GlintCloud.serverURL?.appending(path: "terms") {
                    LabeledContent("Terms of the beta") { Link("Open", destination: terms) }
                }
            }
        }
        .formStyle(.grouped)
        .task { await refresh() }
        .onChange(of: CloudShare.shared.accessVersion) { Task { await refresh() } }
        .sheet(isPresented: $requestingSpace) {
            RequestSpaceSheet { Task { await refresh() } }
        }
        .alert("Delete all uploads?", isPresented: $confirmingDelete) {
            Button("Delete All", role: .destructive) { Task { await deleteAll() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All \(usage?.uploads ?? 0) links stop working for everyone who has them. This can't be undone.")
        }
        .alert("Delete this upload?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
               presenting: pendingDelete) { upload in
            Button("Delete", role: .destructive) { Task { await delete(upload) } }
            Button("Cancel", role: .cancel) {}
        } message: { upload in
            Text("The link to \(upload.name) stops working for everyone who has it. The capture stays on your Mac.")
        }
    }

    @ViewBuilder private var storage: some View {
        if let usage {
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(min(usage.used, usage.quota)), total: Double(max(usage.quota, 1)))
                    .tint(usage.used >= usage.quota ? .red : .accentColor)
                HStack {
                    Text("\(GlintCloud.bytes(usage.used)) of \(GlintCloud.bytes(usage.quota)) used")
                    Spacer()
                    Text(usage.uploads == 1 ? "1 upload" : "\(usage.uploads) uploads").foregroundStyle(.secondary)
                }
                if usage.used >= usage.quota {
                    Text("Storage is full. Delete uploads or wait until older ones expire.").font(.callout).foregroundStyle(.red)
                }
            }
            .padding(.vertical, 2)
        } else if let loadError {
            HStack {
                Text(loadError).foregroundStyle(.secondary)
                Spacer()
                Button("Try Again") { Task { await refresh() } }
            }
        } else if loading {
            ProgressView().controlSize(.small)
        } else {
            Text("Nothing uploaded yet. During the beta, storage per Mac is limited and uploads are deleted after 30 days.")
                .foregroundStyle(.secondary)
        }
    }

    /// One request a day (the service refuses more).
    private static func askedRecently(_ usage: GlintCloud.Usage) -> Bool {
        usage.spaceRequestedAt.map { Date().timeIntervalSince($0) < 86_400 } ?? false
    }

    private func refresh() async {
        guard GlintCloud.isAvailable else { return }
        loading = true
        defer { loading = false }
        do {
            usage = try await GlintCloud.usage()
            uploads = try await GlintCloud.uploads()
            account = try await GlintCloud.account()
            collections = try await GlintCloud.collections()
            localFiles = Dictionary(HistoryStore.shared.entries().compactMap { entry in entry.cloud.map { ($0.id, entry.fileURL) } },
                                    uniquingKeysWith: { first, _ in first })
            loadError = nil
        } catch {
            loadError = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }

    private func delete(_ upload: GlintCloud.RemoteUpload) async {
        do {
            try await CloudShare.shared.delete(upload)
        } catch {
            loadError = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
        await refresh()
    }

    private func deleteAll() async {
        deleting = true
        defer { deleting = false }
        do {
            try await CloudShare.shared.deleteAll()
        } catch {
            loadError = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
        await refresh()
    }
}

/// The password for "New uploads can be seen by: People with a password", kept in the Keychain.
private struct DefaultPasswordRow: View {
    @State private var password = ""
    @State private var isSet = GlintCloud.defaultPassword != nil
    @State private var saved = false

    var body: some View {
        LabeledContent {
            HStack {
                SecureField(isSet ? "New password" : "Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                    .onSubmit(save)
                Button(saved ? "Saved" : "Save", action: save).disabled(password.count < 4)
            }
        } label: {
            Text("Password for new uploads")
            if isSet {
                Text("Set. Tell it to the people you share with. Uploads keep the password they were made with.")
            } else {
                Text("Not set yet: until it is, new uploads are only visible to you. At least 4 characters.")
                    .foregroundStyle(.orange)
            }
        }
        .onChange(of: password) { saved = false }
    }

    private func save() {
        guard password.count >= 4 else { return }
        GlintCloud.defaultPassword = password
        password = ""
        isSet = true
        saved = true
    }
}

/// One upload in Settings › Cloud: thumbnail (from the capture, while it's in the history), name, size, views, expiry,
/// and Copy / Open / Delete.
private struct UploadRow: View {
    let upload: GlintCloud.RemoteUpload
    let localFile: URL?
    let onDelete: () -> Void
    @State private var thumbnail: NSImage?

    private var isVideo: Bool { ["mp4", "mov", "m4v"].contains(upload.fileURL.pathExtension.lowercased()) }

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.08))
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: isVideo ? "video.fill" : "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: 48, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(upload.name).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 0) {
                    Text("\(GlintCloud.bytes(upload.size)) · \(upload.views == 1 ? "1 view" : "\(upload.views) views") · expires ")
                    Text(upload.expiresAt, format: .relative(presentation: .named))
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                let text = CloudShare.shared.copy(url: upload.url, fileURL: upload.fileURL, name: upload.name)
                Toast.show(title: "Copied", detail: text)
            } label: { Image(systemName: "doc.on.doc") }
                .help("Copy the link")
            Button { CloudAccessWindow.show(.upload(upload.id), name: upload.name) } label: { Image(systemName: upload.visibility.symbol) }
                .help("Who can see it: \(upload.visibility.title)")
            Button {
                if upload.visibility == .everyone { NSWorkspace.shared.open(upload.url) } else { CloudShare.openOwned(.upload(upload.id), fallback: upload.url) }
            } label: { Image(systemName: "safari") }
                .help("Open the share page")
            Button(action: onDelete) { Image(systemName: "trash") }
                .help("Delete this upload")
        }
        .buttonStyle(.borderless)
        .task(id: localFile) { thumbnail = await Self.thumbnail(localFile) }
    }

    private static func thumbnail(_ file: URL?) async -> NSImage? {
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return nil }
        let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: 96, height: 64), scale: 2,
                                                   representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
}

/// "Request More Space": an optional note, then the request goes to the Glint Cloud owner.
private struct RequestSpaceSheet: View {
    let onSent: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Request More Space").font(.headline)
            Text("Tell us what you use Glint Cloud for, if you like. Requests are read by a person; if yours is granted, the bigger limit shows in Settings › Cloud.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("What do you share with Glint Cloud? (optional)", text: $message, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.roundedBorder)
            if let error {
                Text(error).foregroundStyle(.red).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(sending ? "Sending…" : "Send Request") { Task { await send() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(sending)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func send() async {
        sending = true
        defer { sending = false }
        do {
            try await GlintCloud.requestSpace(message: message.trimmingCharacters(in: .whitespacesAndNewlines))
            onSent()
            dismiss()
        } catch {
            self.error = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud. Please try again."
        }
    }
}

/// The small "Beta" capsule next to Glint Cloud's name.
struct BetaBadge: View {
    var body: some View {
        Text("BETA")
            .font(.system(size: 9, weight: .bold))
            .tracking(0.4)
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(height: 15)
            .background(Capsule().fill(Color(hex: 0x3A8FE3)))
    }
}
