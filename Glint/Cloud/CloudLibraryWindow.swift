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
    /// The uploads the server found for `search` by their text (nil until it answered).
    var textMatches: Set<String>?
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
        guard !query.isEmpty else { return list }
        let words = query.split(whereSeparator: \.isWhitespace)
        return list.filter { upload in
            textMatches?.contains(upload.id) == true || words.allSatisfy { upload.name.localizedCaseInsensitiveContains($0) }
        }
    }

    /// Asks the server which uploads have the search's words in their text (a moment after typing stops).
    func searchText() async {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { textMatches = nil; return }
        try? await Task.sleep(for: .milliseconds(300))
        // nil: no answer, or a service that can't search yet (the names still match).
        guard !Task.isCancelled, let found = try? await GlintCloud.uploads(matching: query),
              query == search.trimmingCharacters(in: .whitespaces) else { return }
        textMatches = Set(found.map(\.id))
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
            // Uploads made before their text was sent along: it's sent now, so they can be found by it.
            let live = Set(self.uploads.map(\.id)), files = localFiles
            Task { await CloudText.catchUp(files.filter { live.contains($0.key) }) }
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
    @State private var newName = ""
    /// The collection's name is being edited in place (the pencil next to it).
    @State private var editingName = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            detail
        }
        .task { await model.load() }
        .task(id: model.search) { await model.searchText() }
        .onChange(of: CloudShare.shared.accessVersion) { Task { await model.load() } }
        .onChange(of: model.section) {
            model.selection = []
            editingName = false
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
        Button("Rename") {
            model.section = .collection(collection.id)
            DispatchQueue.main.async { startEditingName(collection) }
        }
        Divider()
        Button("Delete Collection…", role: .destructive) { deletingCollection = collection }
    }

    // MARK: Detail

    private var detail: some View {
        VStack(spacing: 0) {
            header
            if let problem = model.problem {
                Text(problem).foregroundStyle(.red).font(.callout).padding(.horizontal, 20).padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.visible.isEmpty {
                emptyState
            } else {
                ScrollView {
                    // Room between the cards, so a hovered one (it grows a little) never touches its neighbors.
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 30)], spacing: 26) {
                        ForEach(model.visible) { upload in
                            UploadCard(upload: upload, localFile: model.localFiles[upload.id], selected: model.selection.contains(upload.id))
                                // One tap gesture that reads the click count: a separate double-tap gesture made every
                                // single click wait for the double-click time before it selected.
                                .onTapGesture {
                                    if let event = NSApp.currentEvent, [.leftMouseUp, .leftMouseDown].contains(event.type), event.clickCount >= 2 {
                                        CloudShare.openOwned(.upload(upload.id), fallback: upload.url)
                                    } else {
                                        select(upload)
                                    }
                                }
                                .contextMenu { uploadMenu(upload) }
                                .onDrag { dragItem(upload) }
                        }
                    }
                    .padding(24)
                }
                .background(Color.clear.contentShape(Rectangle()).onTapGesture { model.selection = [] })
            }
        }
        .frame(minWidth: 480)
        // Floats over the grid (as in the web library), so selecting doesn't push the cards down.
        .overlay(alignment: .bottom) {
            if !model.selection.isEmpty {
                selectionBar
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: model.selection.isEmpty)
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let collection = model.collection {
                if editingName {
                    TextField("Name", text: $newName)
                        .textFieldStyle(.plain)
                        .font(.title2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .frame(maxWidth: 320, minHeight: 30)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
                        .focused($nameFocused)
                        .onSubmit { saveName(collection) }
                        .onExitCommand { editingName = false }
                        .onChange(of: nameFocused) { _, focused in if !focused, editingName { saveName(collection) } }
                } else {
                    Text(collection.name).font(.title2.weight(.semibold)).lineLimit(1)
                        .frame(minHeight: 30)
                        .onTapGesture(count: 2) { startEditingName(collection) }
                    Button { startEditingName(collection) } label: { Image(systemName: "pencil") }
                        .help("Rename the collection")
                }
                Button { CloudAccessWindow.show(.collection(collection.id), name: collection.name) } label: {
                    Label(collection.visibility.title, systemImage: collection.visibility.symbol)
                }
                .help("Who can see this collection")
                Button { copy(collection.url) } label: { Image(systemName: "link") }.help("Copy the collection's link")
                Button { CloudShare.openOwned(.collection(collection.id), fallback: collection.url) } label: { Image(systemName: "safari") }
                    .help("Open the collection in the browser")
                Button { deletingCollection = collection } label: { Image(systemName: "trash") }
                    .help("Delete the collection (its files stay in your library)")
            } else {
                Text("All Uploads").font(.title2.weight(.semibold))
            }
            Spacer()
            if model.loading { ProgressView().controlSize(.small) }
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search names and text", text: $model.search).textFieldStyle(.plain)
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

    private func startEditingName(_ collection: GlintCloud.Collection) {
        newName = collection.name
        editingName = true
        DispatchQueue.main.async { nameFocused = true }
    }

    private func saveName(_ collection: GlintCloud.Collection) {
        editingName = false
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != collection.name else { return }
        model.run { try await GlintCloud.renameCollection(id: collection.id, name: name) }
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
            Divider().frame(height: 16)
            Button { model.selection = [] } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Clear the selection")
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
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
    @State private var accessHovering = false

    private var daysLeft: Int { max(1, Int(ceil(upload.expiresAt.timeIntervalSinceNow / 86_400))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The 4:3 box sets the size; the picture fills it inside (a filling image laid out on its own grew wider
            // than its column and ran into the next card).
            Color.primary.opacity(0.06)
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay {
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: upload.isVideo ? "video" : "photo").font(.system(size: 26)).foregroundStyle(.tertiary)
                    }
                }
                .overlay {
                    if upload.isVideo {
                        Image(systemName: "play.circle.fill").font(.system(size: 28)).foregroundStyle(.white.opacity(0.9))
                            .shadow(color: .black.opacity(0.4), radius: 4)
                    }
                }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            // Selected: Capture History's look, a ring around the picture with a gap and a check in the corner.
            .overlay(
                RoundedRectangle(cornerRadius: 13.5, style: .continuous)
                    .stroke(Color.accentColor, lineWidth: 3)
                    .padding(-3.5)
                    .opacity(selected ? 1 : 0)
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .background(Circle().fill(.white).padding(3))
                        .padding(7)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            // Who can see it: a click opens Who Can See (the library stays open).
            .overlay(alignment: .topLeading) {
                Button { CloudAccessWindow.show(.upload(upload.id), name: upload.name) } label: {
                    Image(systemName: upload.visibility.symbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.black.opacity(accessHovering ? 0.75 : 0.55)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { accessHovering = $0 }
                .padding(6)
                .help("\(upload.visibility.title). Click to choose who can see it.")
            }
            .scaleEffect(hovering ? 1.025 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.75), value: selected)
            .animation(.easeOut(duration: 0.15), value: hovering)

            VStack(alignment: .leading, spacing: 2) {
                // Selected names sit on the accent color, as in Finder.
                Text(upload.name).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(selected ? Color.accentColor : .clear))
                    .padding(.horizontal, -5)
                Text("\(GlintCloud.bytes(upload.size)) · \(upload.views == 1 ? "1 view" : "\(upload.views) views") · \(daysLeft == 1 ? "1 day" : "\(daysLeft) days") left")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .task(id: upload.id) { thumbnail = await CloudThumbnails.thumbnail(for: upload, localFile: localFile) }
    }
}
