import SwiftUI

/// The Glint Cloud library as a window: every upload and collection of the account, with thumbnails, search,
/// selection, who can see, collections and deleting. The web library shows the same; this one is a click away.
enum CloudLibraryWindow {
    private static var window: NSWindow?

    static func show() {
        guard GlintCloud.isAvailable else { NSSound.beep(); return }
        NSApp.bringToFront()
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1080, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Glint Cloud Library"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = CGSize(width: 720, height: 460)
        window.contentViewController = NSHostingController(rootView: CloudLibraryView(model: CloudLibraryModel()))
        window.setContentSize(CGSize(width: 1080, height: 700))
        window.center()
        window.setFrameAutosaveName("GlintCloudLibrary")
        self.window = window
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { self.window = nil }
        }
        window.makeKeyAndOrderFront(nil)
    }
}

@Observable
final class CloudLibraryModel {
    enum Section: Hashable {
        case uploads
        case collection(String)
    }

    var section: Section? = .uploads
    var uploads: [GlintCloud.RemoteUpload] = []
    var collections: [GlintCloud.Collection] = []
    /// The upload ids of the collection on screen.
    var collectionItems: [String] = []
    var usage: GlintCloud.Usage?
    /// Captures still in the History, by the id of their upload (thumbnails, dragging out).
    var localFiles: [String: URL] = [:]
    var selection: Set<String> = []
    var search = ""
    var loading = false
    var problem: String?

    var collection: GlintCloud.Collection? {
        if case let .collection(id) = section { return collections.first { $0.id == id } }
        return nil
    }

    /// What the grid shows: all uploads or the collection's, filtered by the search.
    var visible: [GlintCloud.RemoteUpload] {
        var list = uploads
        if collection != nil {
            let byID = Dictionary(uploads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            list = collectionItems.compactMap { byID[$0] }
        }
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? list : list.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    func load() async {
        loading = true
        defer { loading = false }
        do {
            async let usage = GlintCloud.usage()
            async let uploads = GlintCloud.uploads()
            async let collections = GlintCloud.collections()
            (self.usage, self.uploads, self.collections) = try await (usage, uploads, collections)
            localFiles = Dictionary(HistoryStore.shared.entries().compactMap { entry in entry.cloud.map { ($0.id, entry.fileURL) } },
                                    uniquingKeysWith: { first, _ in first })
            selection = selection.intersection(self.uploads.map(\.id))
            if collection == nil, case .collection = section { section = .uploads }
            await loadCollectionItems()
            problem = nil
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }

    func loadCollectionItems() async {
        guard let collection else { collectionItems = []; return }
        collectionItems = (try? await GlintCloud.collectionUploadIDs(id: collection.id)) ?? []
    }

    func run(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
            } catch {
                problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
            }
            await load()
        }
    }
}

struct CloudLibraryView: View {
    @Bindable var model: CloudLibraryModel
    @State private var pendingDelete: [GlintCloud.RemoteUpload] = []
    @State private var deletingCollection: GlintCloud.Collection?
    @State private var renaming: GlintCloud.Collection?
    @State private var newName = ""

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            detail
        }
        .task { await model.load() }
        .onChange(of: CloudShare.shared.accessVersion) { Task { await model.load() } }
        .onChange(of: model.section) {
            model.selection = []
            Task { await model.loadCollectionItems() }
        }
        .alert(pendingDelete.count == 1 ? "Delete this upload?" : "Delete \(pendingDelete.count) uploads?",
               isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } })) {
            Button("Delete", role: .destructive) {
                let uploads = pendingDelete
                model.run {
                    for upload in uploads {
                        try await CloudShare.shared.delete(upload)
                        CloudThumbnails.forget(upload.id)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their links stop working for everyone. Your captures stay on this Mac.")
        }
        .alert("Delete this collection?", isPresented: Binding(get: { deletingCollection != nil }, set: { if !$0 { deletingCollection = nil } }),
               presenting: deletingCollection) { collection in
            Button("Delete", role: .destructive) { model.run { try await GlintCloud.deleteCollection(id: collection.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { collection in
            Text("The link to \(collection.name) stops working. Its files stay in your library.")
        }
        .alert("Rename Collection", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
               presenting: renaming) { collection in
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName
                model.run { try await GlintCloud.renameCollection(id: collection.id, name: name) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: $model.section) {
            Section("Library") {
                Label("All Uploads", systemImage: "photo.on.rectangle.angled")
                    .badge(model.uploads.count)
                    .tag(CloudLibraryModel.Section.uploads)
            }
            Section("Collections") {
                ForEach(model.collections) { collection in
                    Label(collection.name, systemImage: "square.stack")
                        .badge(collection.count)
                        .tag(CloudLibraryModel.Section.collection(collection.id))
                        .contextMenu { collectionMenu(collection) }
                }
                if model.collections.isEmpty {
                    Text("Select uploads, then Add to Collection.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                if let usage = model.usage {
                    ProgressView(value: Double(min(usage.used, usage.quota)), total: Double(max(usage.quota, 1)))
                        .tint(usage.used >= usage.quota ? .red : .accentColor)
                    Text("\(GlintCloud.bytes(usage.used)) of \(GlintCloud.bytes(usage.quota)) used")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Button {
                    Task { if let url = try? await GlintCloud.libraryLink() { NSWorkspace.shared.open(url) } }
                } label: {
                    Label("Open in Browser", systemImage: "safari")
                }
                .buttonStyle(.borderless)
            }
            .padding(14)
        }
    }

    @ViewBuilder private func collectionMenu(_ collection: GlintCloud.Collection) -> some View {
        Button("Copy Link") { copy(collection.url) }
        Button("Open in Browser") { CloudShare.openOwned(.collection(collection.id), fallback: collection.url) }
        Button("Who Can See…") { CloudAccessWindow.show(.collection(collection.id), name: collection.name) }
        Button("Rename…") { newName = collection.name; renaming = collection }
        Divider()
        Button("Delete Collection…", role: .destructive) { deletingCollection = collection }
    }

    // MARK: Detail

    private var detail: some View {
        VStack(spacing: 0) {
            header
            if !model.selection.isEmpty { selectionBar }
            if let problem = model.problem {
                Text(problem).foregroundStyle(.red).font(.callout).padding(.horizontal, 20).padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.visible.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 18)], spacing: 18) {
                        ForEach(model.visible) { upload in
                            UploadCard(upload: upload, localFile: model.localFiles[upload.id], selected: model.selection.contains(upload.id))
                                .onTapGesture(count: 2) { CloudShare.openOwned(.upload(upload.id), fallback: upload.url) }
                                .onTapGesture { select(upload) }
                                .contextMenu { uploadMenu(upload) }
                                .onDrag { dragItem(upload) }
                        }
                    }
                    .padding(20)
                }
                .background(Color.clear.contentShape(Rectangle()).onTapGesture { model.selection = [] })
            }
        }
        .frame(minWidth: 480)
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let collection = model.collection {
                Text(collection.name).font(.title2.weight(.semibold)).lineLimit(1)
                Button { CloudAccessWindow.show(.collection(collection.id), name: collection.name) } label: {
                    Label(collection.visibility.title, systemImage: collection.visibility.symbol)
                }
                .help("Who can see this collection")
                Button { copy(collection.url) } label: { Image(systemName: "link") }.help("Copy the collection's link")
                Menu {
                    collectionMenu(collection)
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
            } else {
                Text("All Uploads").font(.title2.weight(.semibold))
            }
            Spacer()
            if model.loading { ProgressView().controlSize(.small) }
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $model.search).textFieldStyle(.plain)
            }
            .padding(.horizontal, 8)
            .frame(width: 200, height: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
            Button { Task { await model.load() } } label: { Image(systemName: "arrow.clockwise") }
                .help("Reload")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text(model.selection.count == 1 ? "1 selected" : "\(model.selection.count) selected").font(.callout.weight(.semibold))
            Button("Add to Collection…") { CollectionPickerWindow.show(uploadIDs: Array(model.selection)) }
            if let collection = model.collection {
                Button("Remove from Collection") {
                    let ids = model.selection
                    model.run { for id in ids { try await GlintCloud.removeFromCollection(id: collection.id, uploadID: id) } }
                }
            }
            Button("Delete…", role: .destructive) { pendingDelete = model.uploads.filter { model.selection.contains($0.id) } }
            Spacer()
            Button("Clear") { model.selection = [] }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.12))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: model.collection == nil ? "cloud" : "square.stack").font(.system(size: 36)).foregroundStyle(.tertiary)
            Text(model.search.isEmpty ? (model.collection == nil ? "Nothing uploaded yet" : "This collection is empty") : "No matches")
                .font(.headline)
            Text(model.collection == nil ? "Upload with the cloud button on a Quick Access card." : "Select uploads in All Uploads and choose Add to Collection.")
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func uploadMenu(_ upload: GlintCloud.RemoteUpload) -> some View {
        let group = model.selection.contains(upload.id) ? model.uploads.filter { model.selection.contains($0.id) } : [upload]
        Button("Copy Link") { copy(upload.url) }
        Button("Open in Browser") { CloudShare.openOwned(.upload(upload.id), fallback: upload.url) }
        Button("Who Can See…") { CloudAccessWindow.show(.upload(upload.id), name: upload.name) }
        if let local = model.localFiles[upload.id] {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([local]) }
        }
        Divider()
        Button(group.count > 1 ? "Add \(group.count) to Collection…" : "Add to Collection…") {
            CollectionPickerWindow.show(uploadIDs: group.map(\.id))
        }
        if let collection = model.collection {
            Button("Remove from \(collection.name)") {
                model.run { for item in group { try await GlintCloud.removeFromCollection(id: collection.id, uploadID: item.id) } }
            }
        }
        Divider()
        Button(group.count > 1 ? "Delete \(group.count) Uploads…" : "Delete Upload…", role: .destructive) { pendingDelete = group }
    }

    /// A click selects one upload; ⌘-click adds or removes it; ⇧-click selects the range from the last one.
    private func select(_ upload: GlintCloud.RemoteUpload) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if model.selection.contains(upload.id) { model.selection.remove(upload.id) } else { model.selection.insert(upload.id) }
        } else if flags.contains(.shift), let anchor = model.visible.firstIndex(where: { model.selection.contains($0.id) }),
                  let index = model.visible.firstIndex(of: upload) {
            model.selection.formUnion(model.visible[min(anchor, index)...max(anchor, index)].map(\.id))
        } else {
            model.selection = [upload.id]
        }
    }

    /// Dragging a card out drops the capture when it's still on this Mac, else the link.
    private func dragItem(_ upload: GlintCloud.RemoteUpload) -> NSItemProvider {
        if let local = model.localFiles[upload.id], FileManager.default.fileExists(atPath: local.path),
           let provider = NSItemProvider(contentsOf: local) {
            return provider
        }
        return NSItemProvider(object: upload.url as NSURL)
    }

    private func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        Toast.show(title: "Link copied", detail: url.absoluteString)
    }
}

/// One upload in the grid: thumbnail, who can see it, name, size, views and time left.
private struct UploadCard: View {
    let upload: GlintCloud.RemoteUpload
    let localFile: URL?
    let selected: Bool
    @State private var thumbnail: NSImage?
    @State private var hovering = false

    private var daysLeft: Int { max(1, Int(ceil(upload.expiresAt.timeIntervalSinceNow / 86_400))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06))
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: upload.isVideo ? "video" : "photo").font(.system(size: 26)).foregroundStyle(.tertiary)
                }
                if upload.isVideo {
                    Image(systemName: "play.circle.fill").font(.system(size: 28)).foregroundStyle(.white.opacity(0.9))
                        .shadow(color: .black.opacity(0.4), radius: 4)
                }
            }
            .aspectRatio(4 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .topLeading) {
                Image(systemName: upload.visibility.symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.black.opacity(0.55)))
                    .padding(6)
                    .help(upload.visibility.title)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.accentColor, lineWidth: 3)
                    .padding(-3)
                    .opacity(selected ? 1 : 0)
            )
            .scaleEffect(hovering && !selected ? 1.015 : 1)
            .animation(.easeOut(duration: 0.15), value: hovering)

            VStack(alignment: .leading, spacing: 2) {
                Text(upload.name).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Text("\(GlintCloud.bytes(upload.size)) · \(upload.views == 1 ? "1 view" : "\(upload.views) views") · \(daysLeft == 1 ? "1 day" : "\(daysLeft) days") left")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .task(id: upload.id) { thumbnail = await CloudThumbnails.thumbnail(for: upload, localFile: localFile) }
    }
}
