import SwiftUI

/// "Add to Collection…" (Capture History): uploaded captures go into an existing collection or a new one, in a small
/// window of its own (so it also works from the History overlay).
enum CollectionPickerWindow {
    private static var window: NSWindow?

    @discardableResult static func show(uploadIDs: [String]) -> NSWindow {
        window?.close()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 380), styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = uploadIDs.count == 1 ? "Add to Collection" : "Add \(uploadIDs.count) Uploads to a Collection"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CollectionPicker(uploadIDs: uploadIDs) { window.close() })
        window.center()
        self.window = window
        NSApp.bringToFront()
        window.makeKeyAndOrderFront(nil)
        return window
    }
}

private struct CollectionPicker: View {
    let uploadIDs: [String]
    let close: () -> Void

    @State private var collections: [GlintCloud.Collection]?
    /// nil = a new collection.
    @State private var chosen: String?
    @State private var name = ""
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A collection shares several uploads with one link. Who can see it is set for the collection.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let collections {
                List(selection: $chosen) {
                    Label("New Collection", systemImage: "plus.rectangle.on.rectangle").tag(String?.none)
                    ForEach(collections) { collection in
                        HStack {
                            Label(collection.name, systemImage: "square.stack")
                            Spacer()
                            Text(collection.count == 1 ? "1 file" : "\(collection.count) files").foregroundStyle(.secondary)
                        }
                        .tag(Optional(collection.id))
                    }
                }
                .listStyle(.bordered)
                .frame(minHeight: 160)
                if chosen == nil {
                    TextField("Name, like “Login bug”", text: $name).textFieldStyle(.roundedBorder)
                }
            } else if problem == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 160)
            }
            if let problem { Text(problem).foregroundStyle(.red).font(.callout).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button(working ? "Adding…" : (chosen == nil ? "Create Collection" : "Add")) { Task { await add() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || collections == nil)
            }
        }
        .padding(20)
        .frame(width: 400)
        .task { await load() }
    }

    private func load() async {
        do {
            collections = try await GlintCloud.collections()
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }

    /// Adds, copies the collection's link and says so.
    private func add() async {
        working = true
        defer { working = false }
        do {
            let collection = if let chosen {
                try await GlintCloud.addToCollection(id: chosen, uploadIDs: uploadIDs)
            } else {
                try await GlintCloud.createCollection(name: name, uploadIDs: uploadIDs)
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(collection.url.absoluteString, forType: .string)
            Toast.show(title: "Added to \(collection.name) · link copied", detail: collection.url.absoluteString, link: collection.url)
            CloudShare.shared.accessChanged()
            close()
        } catch {
            problem = (error as? GlintCloud.Failure)?.message ?? "Couldn't reach Glint Cloud."
        }
    }
}

/// Settings › Cloud › Collections: each with who can see it, Copy Link, Open and Delete.
struct CloudCollectionsSection: View {
    let collections: [GlintCloud.Collection]
    let onChange: () -> Void
    @State private var pendingDelete: GlintCloud.Collection?

    var body: some View {
        Section("Collections") {
            if collections.isEmpty {
                Text("Share several uploads with one link: select them in Capture History (⌘-click) and choose Add to Collection, or in the web library.")
                    .foregroundStyle(.secondary)
            }
            ForEach(collections) { collection in
                HStack(spacing: 10) {
                    Image(systemName: "square.stack").foregroundStyle(.secondary).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(collection.name).lineLimit(1)
                        Text("\(collection.count == 1 ? "1 file" : "\(collection.count) files") · \(collection.views == 1 ? "1 view" : "\(collection.views) views")")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(collection.url.absoluteString, forType: .string)
                        Toast.show(title: "Link copied", detail: collection.url.absoluteString)
                    } label: { Image(systemName: "doc.on.doc") }
                        .help("Copy the link")
                    Button { CloudAccessWindow.show(.collection(collection.id), name: collection.name) } label: {
                        Image(systemName: collection.visibility.symbol)
                    }
                    .help("Who can see it: \(collection.visibility.title)")
                    Button { CloudShare.openOwned(.collection(collection.id), fallback: collection.url) } label: { Image(systemName: "safari") }
                        .help("Open the collection")
                    Button { pendingDelete = collection } label: { Image(systemName: "trash") }
                        .help("Delete this collection (its files stay)")
                }
                .buttonStyle(.borderless)
            }
        }
        .alert("Delete this collection?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
               presenting: pendingDelete) { collection in
            Button("Delete", role: .destructive) {
                Task {
                    try? await GlintCloud.deleteCollection(id: collection.id)
                    onChange()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { collection in
            Text("The link to \(collection.name) stops working. Its files stay in your library.")
        }
    }
}
