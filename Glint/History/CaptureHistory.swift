import AppKit
import AVFoundation
import Quartz
import SwiftUI

/// "Capture History": a blurred panel across the top of the screen with filter tabs, a "…" menu
/// (Keep History, Clear History…) and a row of past captures, newest first. Hovering (or the arrow keys) selects one;
/// clicking it restores it to Quick Access and closes the history; Return restores it and keeps the history open, so
/// several can be brought back in a row. ⌘-click marks captures; dragging one out drops the file (or all marked ones)
/// into another app. Right-click for more. Esc (unmarks, then) or a click outside closes it.
final class CaptureHistory {
    static let shared = CaptureHistory()

    private var window: HistoryWindow?
    private var model: HistoryModel?
    private var previousApp: NSRunningApplication?
    /// Glint's other windows (Settings, an editor) that were open behind other apps: activating Glint for the history
    /// would bring them all to the front (and pull them over from other Spaces). They wait hidden until it closes.
    private var parkedWindows: [NSWindow] = []

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        HistoryStore.shared.prune()
        guard let screen = NSScreen.withMouse ?? NSScreen.main else { return }
        previousApp = NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 }
        let model = HistoryModel()
        self.model = model
        let window = HistoryWindow(screen: screen, model: model)
        model.actions = HistoryActions(owner: self)
        self.window = window
        if !NSApp.isActive {
            parkedWindows = NSApp.windows.filter { $0.isVisible && $0.level == .normal && !($0 is NSPanel) && !$0.isMiniaturized }
            parkedWindows.forEach { $0.orderOut(nil) }
        }
        // SwiftUI hover (which selects items) only works while Glint is active.
        NSApp.bringToFront()
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; window.animator().alphaValue = 1 }
    }

    func close(restoreFocus: Bool = true) {
        guard let window else { return }
        self.window = nil
        model = nil
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { QLPreviewPanel.shared().orderOut(nil) }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; window.animator().alphaValue = 0 }, completionHandler: {
            window.orderOut(nil)
        })
        // Back behind the other apps' windows, where they were before.
        let parked = parkedWindows
        parkedWindows = []
        parked.forEach { $0.orderBack(nil) }
        if restoreFocus { previousApp?.activate() }
        previousApp = nil
    }

    var isVisible: Bool { window != nil }

    /// One of Glint's windows waiting hidden until the history closes.
    func isHiding(_ window: NSWindow) -> Bool { parkedWindows.contains { $0 === window } }

    /// A window opened from the history (Who Can See, Add to Collection) shows above it and the history stays open;
    /// the history takes the keyboard back when that window closes.
    func hold(_ child: NSWindow?) {
        guard let window, let child else { return }
        child.level = NSWindow.Level(rawValue: window.level.rawValue + 1)
        child.collectionBehavior.insert(.fullScreenAuxiliary)
        let observer = OneShotObserver()
        observer.token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: child, queue: .main) { [weak self] _ in
            observer.remove()
            MainActor.assumeIsolated { self?.window?.makeKey() }
        }
    }

    /// The overlay sits above alerts and would take their clicks: it steps down while one is open.
    func runAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
        let level = window?.level
        window?.level = .normal
        defer { if let level { window?.level = level } }
        return alert.runModal()
    }

}

enum HistoryFilter: CaseIterable {
    /// Studio: Studio Mode recordings (they stay editable), next to the videos.
    case all, screenshots, videos, studio, gifs
    var title: String {
        switch self {
        case .all: "All"
        case .screenshots: "Screenshots"
        case .videos: "Videos"
        case .gifs: "GIFs"
        case .studio: "Studio"
        }
    }
}

final class HistoryModel: ObservableObject {
    @Published var entries: [HistoryStore.Entry]
    @Published var filter: HistoryFilter = .all
    /// Search: captures whose text, file name or app has every word typed.
    @Published var query = "" { didSet { if query != oldValue { selected = visible.first?.fileURL } } }
    /// Bumped to put the keyboard in the search field (typing while the history is open starts a search).
    @Published var searchFocus = 0
    @Published var selected: URL?
    /// ⌘-clicked captures: dragged out (and restored with Return) together.
    @Published var marked: Set<URL> = []
    /// The thumbnail under the pointer (where a drag-out starts).
    var hovered: URL?
    /// Where the row scrolls to: set by the arrow keys only. Hovering selects without scrolling; scrolling there moved
    /// a half-visible thumbnail under the pointer, which then selected the next one, and so on to the right.
    @Published var scrollTarget: URL?
    /// Loaded thumbnails, for the drag images.
    var thumbnails: [URL: NSImage] = [:]
    /// Where each thumbnail is on screen right now (window coordinates, top left), for finding the one under the
    /// pointer. SwiftUI's own hover tracking lagged behind the scrolling row and picked a neighbor.
    var thumbFrames: [URL: CGRect] = [:]

    /// The thumbnail under `point` (window coordinates, top left) becomes the selection.
    func hover(at point: CGPoint?) {
        let url = point.flatMap { p in visible.first { thumbFrames[$0.fileURL]?.contains(p) == true }?.fileURL }
        if hovered != url { hovered = url }
        if let url, selected != url { selected = url }
    }
    var actions: HistoryActions?

    private var indexed: NSObjectProtocol?

    init() {
        entries = HistoryStore.shared.entries()
        selected = entries.first?.fileURL
        // Text read in the meantime is searchable right away.
        indexed = NotificationCenter.default.addObserver(forName: TextIndexer.didIndex, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    deinit { if let indexed { NotificationCenter.default.removeObserver(indexed) } }

    var visible: [HistoryStore.Entry] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return byKind }
        return byKind.filter { entry in
            let haystack = [entry.text ?? "", entry.fileURL.deletingPathExtension().lastPathComponent,
                            entry.sourceApp.flatMap { HistoryItem.appName(for: $0) } ?? ""].joined(separator: "\n").lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    private var byKind: [HistoryStore.Entry] {
        switch filter {
        case .all: entries
        case .screenshots: entries.filter { !$0.isVideo && !$0.isGIF }
        case .videos: entries.filter { $0.isVideo && !$0.isProject }
        case .gifs: entries.filter(\.isGIF)
        case .studio: entries.filter(\.isProject)
        }
    }

    var selectedEntry: HistoryStore.Entry? { visible.first { $0.fileURL == selected } }

    /// The marked captures in the row's order.
    var markedEntries: [HistoryStore.Entry] { visible.filter { marked.contains($0.fileURL) } }

    func toggleMark(_ url: URL) {
        if marked.contains(url) { marked.remove(url) } else { marked.insert(url) }
    }

    func setFilter(_ filter: HistoryFilter) {
        self.filter = filter
        marked = []
        selected = visible.first?.fileURL
    }

    func moveSelection(_ step: Int) {
        let list = visible
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.fileURL == selected } ?? -step
        selected = list[min(max(i + step, 0), list.count - 1)].fileURL
        scrollTarget = selected
    }

    func reload() {
        entries = HistoryStore.shared.entries()
        marked.formIntersection(entries.map(\.fileURL))
        if selectedEntry == nil { selected = visible.first?.fileURL }
    }
}

/// What the history can do with a capture.
struct HistoryActions {
    weak var owner: CaptureHistory?

    private func item(_ entry: HistoryStore.Entry) -> CaptureItem? {
        let item = CaptureItem.load(entry.fileURL, date: entry.date)
        if item == nil { NSSound.beep() }
        return item
    }

    /// ⌥: restores but keeps the history open.
    func restore(_ entry: HistoryStore.Entry, keepOpen: Bool = false) {
        guard let item = item(entry) else { return }
        if !keepOpen { owner?.close() }
        QuickAccessManager.shared.restore(item)
    }

    func editVideo(_ entry: HistoryStore.Entry) {
        owner?.close()
        VideoEditorWindowController.open(url: entry.fileURL)
    }

    func saveAs(_ entry: HistoryStore.Entry) {
        guard let item = item(entry) else { return }
        owner?.close()
        _ = FileSaver.saveWithPanel(item)
    }

    func reveal(_ entry: HistoryStore.Entry) {
        owner?.close()
        NSWorkspace.shared.activateFileViewerSelecting([entry.fileURL])
    }

    func annotate(_ entry: HistoryStore.Entry) {
        guard let item = item(entry) else { return }
        owner?.close(restoreFocus: false)
        AnnotateWindowController.open(item: item)
    }

    func pin(_ entry: HistoryStore.Entry) {
        guard let item = item(entry) else { return }
        owner?.close()
        PinManager.shared.pin(item)
    }

    func copy(_ entry: HistoryStore.Entry) {
        guard let item = item(entry) else { return }
        Clipboard.copy(item)
        owner?.close()
    }

    /// Delete: for good, after asking (the history is where removed captures wait; there's nothing after it).
    func delete(_ entry: HistoryStore.Entry, in model: HistoryModel) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(entry.fileURL.lastPathComponent)”?"
        alert.informativeText = "It's deleted for good. This can't be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard owner?.runAlert(alert) == .alertFirstButtonReturn else { return }
        let next = neighbor(of: entry, in: model)
        HistoryStore.shared.delete(entry)
        model.selected = next?.fileURL
        model.reload()
    }

    private func neighbor(of entry: HistoryStore.Entry, in model: HistoryModel) -> HistoryStore.Entry? {
        let list = model.visible
        return list.firstIndex(of: entry).flatMap { i in list.indices.contains(i + 1) ? list[i + 1] : (i > 0 ? list[i - 1] : nil) }
    }

    func quickLook() {
        let panel = QLPreviewPanel.shared()!
        if panel.isVisible { panel.orderOut(nil) } else { panel.makeKeyAndOrderFront(nil) }
    }
}

/// Full-screen, transparent window above everything; the panel sits at the top.
final class HistoryWindow: NSPanel, QLPreviewPanelDataSource, NSDraggingSource {
    private let model: HistoryModel
    private var mouseDown: (event: NSEvent, url: URL)?

    /// The panel's frame in the window's top-left coordinates: 40pt from the screen's top and sides, 240pt tall.
    static func panelRect(in size: CGSize) -> CGRect { CGRect(x: 40, y: 40, width: size.width - 80, height: 240) }

    init(screen: NSScreen, model: HistoryModel) {
        self.model = model
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above the menu bar and the Dock but below context menus (101), so right-click menus show in front.
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        animationBehavior = .none
        setFrame(screen.frame, display: false)
        acceptsMouseMovedEvents = true
        contentView = NSHostingView(rootView: HistoryOverlay(model: model, size: screen.frame.size))
    }

    override var canBecomeKey: Bool { true }

    // MARK: Hover

    /// A point in the window, in the SwiftUI view's top-left coordinates.
    private func pointerInView(_ windowPoint: NSPoint) -> CGPoint? {
        guard let view = contentView else { return nil }
        let p = view.convert(windowPoint, from: nil)
        return view.isFlipped ? p : CGPoint(x: p.x, y: view.bounds.height - p.y)
    }

    func hoverAtMouse() {
        model.hover(at: pointerInView(convertPoint(fromScreen: NSEvent.mouseLocation)))
    }

    // MARK: Drag-out

    /// A drag that starts on a thumbnail takes the file out (⌥ held: no drag, so an ⌥-click restore can't start one).
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved:
            model.hover(at: pointerInView(event.locationInWindow))
        case .scrollWheel:
            // The row moves under a still pointer: look again once it has.
            super.sendEvent(event)
            DispatchQueue.main.async { [weak self] in self?.hoverAtMouse() }
            return
        case .leftMouseDown:
            mouseDown = nil
            if !event.modifierFlags.contains(.option), let url = model.hovered { mouseDown = (event, url) }
        case .leftMouseDragged:
            if let down = mouseDown {
                let a = down.event.locationInWindow, b = event.locationInWindow
                if hypot(b.x - a.x, b.y - a.y) > 4 {
                    mouseDown = nil
                    beginFileDrag(from: down.url, with: event)
                    return
                }
            }
        case .leftMouseUp:
            mouseDown = nil
        default:
            break
        }
        super.sendEvent(event)
    }

    /// Drags `url`, or every marked capture when it's one of them. The history steps aside (fades out and lets the
    /// pointer through) so the drop lands in the app underneath; it closes after a drop and comes back if cancelled.
    private func beginFileDrag(from url: URL, with event: NSEvent) {
        guard let view = contentView else { return }
        let urls = model.marked.contains(url) ? model.markedEntries.map(\.fileURL) : [url]
        guard !urls.isEmpty else { return }
        let p = view.convert(event.locationInWindow, from: nil)
        let items = urls.enumerated().map { i, url -> NSDraggingItem in
            let pb = NSPasteboardItem()
            pb.setString(url.absoluteString, forType: .fileURL)
            // Older Cocoa and Electron apps still look for the legacy filenames type.
            if urls.count == 1 { pb.setPropertyList([url.path], forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) }
            let item = NSDraggingItem(pasteboardWriter: pb)
            let image = model.thumbnails[url] ?? NSWorkspace.shared.icon(forFile: url.path)
            let f = min(150 / max(image.size.width, 1), 106 / max(image.size.height, 1))
            let size = CGSize(width: image.size.width * f, height: image.size.height * f)
            let o = CGFloat(min(i, 4)) * 6
            item.setDraggingFrame(CGRect(x: p.x - size.width / 2 + o, y: p.y - size.height / 2 + o, width: size.width, height: size.height),
                                  contents: image)
            return item
        }
        let session = view.beginDraggingSession(with: items, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .stack
        ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; animator().alphaValue = 0 }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .generic, .link]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        ignoresMouseEvents = false
        if operation.isEmpty {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; animator().alphaValue = 1 }
            makeKeyAndOrderFront(nil)
        } else {
            // The app it was dropped on keeps the focus.
            CaptureHistory.shared.close(restoreFocus: false)
        }
    }

    override func keyDown(with event: NSEvent) {
        let entry = model.selectedEntry
        let cmd = event.modifierFlags.contains(.command)
        switch Int(event.keyCode) {
        case 53: if model.marked.isEmpty { CaptureHistory.shared.close() } else { model.marked = [] }
        case 123: model.moveSelection(-1)
        case 124: model.moveSelection(1)
        // Return restores the selection (or the marked captures) and keeps the history open (pick the next one with
        // the arrow keys).
        case 36, 76:
            let marked = model.markedEntries
            if !marked.isEmpty {
                marked.forEach { model.actions?.restore($0, keepOpen: true) }
                model.marked = []
            } else if let entry { model.actions?.restore(entry, keepOpen: true) }
        case 49: if entry != nil { model.actions?.quickLook() }
        case 51, 117: if let entry { model.actions?.delete(entry, in: model) }
        case 8 where cmd: if let entry { model.actions?.copy(entry) }
        case 14 where cmd: if let entry { model.actions?.annotate(entry) }
        case 3 where cmd: model.searchFocus += 1
        default:
            // Typing starts a search.
            if !cmd, let chars = event.characters, chars.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(.punctuationCharacters).contains($0) }) {
                model.query += chars
                model.searchFocus += 1
            } else {
                super.keyDown(with: event)
            }
        }
    }

    // MARK: Quick Look

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = self }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { model.selectedEntry == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { model.selectedEntry?.fileURL as NSURL? }
}

// MARK: - Views

private let accent = Color(.displayP3, red: 0x34 / 255.0, green: 0x78 / 255.0, blue: 0xF6 / 255.0)

struct HistoryOverlay: View {
    @ObservedObject var model: HistoryModel
    let size: CGSize

    var body: some View {
        let panel = HistoryWindow.panelRect(in: size)
        ZStack(alignment: .topLeading) {
            // A click anywhere outside the panel closes the history.
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { CaptureHistory.shared.close() }
            HistoryPanel(model: model)
                .frame(width: panel.width, height: panel.height)
                .offset(x: panel.minX, y: panel.minY)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

/// 20pt corners; tabs (22pt capsules ≥43.5pt wide, 13.5pt apart) centered 26pt from the top; items 185×130pt,
/// 70pt apart, starting 55pt from the left, 60pt from the top, with the time (or Restore) 23pt below.
struct HistoryPanel: View {
    @ObservedObject var model: HistoryModel

    var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                VisualEffect()
                Color.white.opacity(0.09)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            HStack(spacing: 13.5) {
                ForEach(HistoryFilter.allCases, id: \.self) { filter in
                    Button { model.setFilter(filter) } label: {
                        Text(filter.title)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white.opacity(model.filter == filter ? 1 : 0.85))
                            .padding(.horizontal, 10.75)
                            .frame(minWidth: 43.5)
                            .frame(height: 22)
                            .background(Capsule().fill(model.filter == filter ? accent : Color.white.opacity(0.1)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 22)
            .padding(.top, 15)
            HStack {
                HistorySearchField(model: model).padding(.leading, 20).padding(.top, 15)
                Spacer()
                MoreButton(model: model).padding(.trailing, 20).padding(.top, 15)
            }
            strip.padding(.top, 60)
        }
    }

    @ViewBuilder private var strip: some View {
        let entries = model.visible
        if entries.isEmpty {
            Text(model.entries.isEmpty ? "No captures yet" : model.query.isEmpty ? "Nothing here yet" : "No captures with “\(model.query)”")
                .font(.system(size: 15))
                .foregroundStyle(Color.white.opacity(0.45))
                .frame(maxWidth: .infinity)
                .padding(.top, 55)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 70) {
                        ForEach(entries) { entry in
                            HistoryItem(entry: entry, model: model).id(entry.fileURL)
                        }
                    }
                    .padding(.horizontal, 55)
                    .padding(.top, 4)
                }
                .padding(.top, -4)
                .onChange(of: model.scrollTarget) { _, url in
                    guard let url else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(url) }
                }
            }
        }
    }
}

/// Search: a capsule like the tabs, top left. Return opens the selected capture, Esc clears the search.
private struct HistorySearchField: View {
    @ObservedObject var model: HistoryModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.white.opacity(0.7))
            TextField("", text: $model.query, prompt: Text("Search text").foregroundStyle(Color.white.opacity(0.45)))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .focused($focused)
                .onSubmit { if let entry = model.selectedEntry { model.actions?.restore(entry, keepOpen: true) } }
                .onExitCommand { if model.query.isEmpty { CaptureHistory.shared.close() } else { model.query = "" } }
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Clear the search")
            }
        }
        .padding(.horizontal, 9)
        .frame(width: 190, height: 22)
        .background(Capsule().fill(Color.white.opacity(focused ? 0.16 : 0.1)))
        .help("Find captures by the text in them, their name or the app (⌘F)")
        .onChange(of: model.searchFocus) { _, _ in
            focused = true
            // Typed before the field had the keyboard: the cursor goes after it.
            DispatchQueue.main.async { NSApp.keyWindow?.fieldEditor(false, for: nil)?.moveToEndOfDocument(nil) }
        }
    }
}

struct HistoryItem: View {
    let entry: HistoryStore.Entry
    @ObservedObject var model: HistoryModel
    @State private var thumbnail: NSImage?
    @State private var duration: Double?

    private var isSelected: Bool { model.selected == entry.fileURL }
    private var isMarked: Bool { model.marked.contains(entry.fileURL) }
    private var cloudLink: CloudLink? { CloudShare.shared.link(for: entry.fileURL, stored: entry.cloud) }

    /// What "Add to Collection" adds: the ⌘-click marked captures that are uploaded (when this one is among them), else
    /// just this one.
    private var collectableIDs: [String] {
        let entries = model.marked.contains(entry.fileURL) ? model.markedEntries : [entry]
        return entries.compactMap { CloudShare.shared.link(for: $0.fileURL, stored: $0.cloud)?.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            thumb
                .frame(width: 185, height: 130)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    model.thumbFrames[entry.fileURL] = frame
                }
                .onDisappear { model.thumbFrames[entry.fileURL] = nil }
                .onTapGesture {
                    // ⌘-click marks (for dragging several out at once); a click restores.
                    if NSEvent.modifierFlags.contains(.command) { model.toggleMark(entry.fileURL); return }
                    model.actions?.restore(entry, keepOpen: NSEvent.modifierFlags.contains(.option))
                }
                .contextMenu { menu }
            ZStack {
                if isSelected {
                    Button {
                        model.actions?.restore(entry)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "return").font(.system(size: 11, weight: .semibold))
                            Text("Restore").font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9.5)
                        .frame(height: 22)
                        .background(Capsule().fill(accent))
                    }
                    .buttonStyle(HoverButtonStyle())
                    .offset(y: 4)
                } else {
                    Text(Self.relative(entry.date))
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.42))
                }
            }
            .frame(height: 26)
            .padding(.top, 10)
        }
        .frame(width: 185)
    }

    private var thumb: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color.white.opacity(0.06)
                }
            }
            .frame(width: 185, height: 130)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
            .overlay(
                RoundedRectangle(cornerRadius: 13.5, style: .continuous)
                    .stroke(accent, lineWidth: 3)
                    .padding(-3.5)
                    .opacity(isSelected || isMarked ? 1 : 0)
            )
            .overlay(alignment: .topLeading) {
                if isMarked {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, accent)
                        .background(Circle().fill(.white).padding(3))
                        .padding(7)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isMarked)
            .overlay(alignment: .topTrailing) {
                if let link = cloudLink {
                    // Uploaded to Glint Cloud: the top right corner turns the accent color with a cloud in it.
                    // Clicking it opens Who Can See (above the history, which stays open).
                    Button {
                        CaptureHistory.shared.hold(CloudAccessWindow.show(.upload(link.id), name: link.name ?? entry.fileURL.lastPathComponent))
                    } label: {
                        CornerTriangle()
                            .fill(accent)
                            .frame(width: 40, height: 40)
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: "cloud.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                                    .padding(.top, 6)
                                    .padding(.trailing, 5.5)
                            }
                            .contentShape(CornerTriangle())
                    }
                    .buttonStyle(HoverButtonStyle())
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 0,
                                                      topTrailingRadius: 10, style: .continuous))
                    .help("Uploaded to Glint Cloud. Click to choose who can see it.")
                }
            }
            if entry.isVideo || entry.isGIF {
                // Recordings: a camera (or GIF) badge with the length, bottom left.
                HStack(spacing: 5) {
                    if entry.isGIF {
                        Text("GIF").font(.system(size: 7.5, weight: .black)).foregroundStyle(Color(white: 0.12))
                            .frame(width: 19, height: 12).background(RoundedRectangle(cornerRadius: 3).fill(.white))
                    } else {
                        Image(systemName: "video.fill").font(.system(size: 11))
                    }
                    if let duration { Text(RecordingFooter.duration(duration)).font(.system(size: 12, weight: .semibold)) }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(Capsule().fill(Color(white: 0.28).opacity(0.7)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(8)
            }
            if let app = entry.sourceApp, let icon = Self.icon(for: app) {
                Image(nsImage: icon).resizable().frame(width: 25, height: 25).offset(x: 8.5, y: 9.5)
            }
        }
        .task(id: entry.fileURL) {
            thumbnail = await Self.thumbnail(entry.fileURL)
            model.thumbnails[entry.fileURL] = thumbnail
            if entry.isVideo || entry.isGIF { duration = await Self.duration(entry.fileURL, gif: entry.isGIF) }
        }
    }

    @ViewBuilder private var menu: some View {
        if entry.isVideo || entry.isGIF {
            Button("Open Video Editor...") { model.actions?.editVideo(entry) }.keyboardShortcut("e")
        } else {
            Button("Open Annotation Tool...") { model.actions?.annotate(entry) }.keyboardShortcut("e")
        }
        Button("Pin to the Screen") { model.actions?.pin(entry) }
        Button("Quick Look") { model.selected = entry.fileURL; model.actions?.quickLook() }.keyboardShortcut(.space, modifiers: [])
        Divider()
        Button("Copy") { model.actions?.copy(entry) }.keyboardShortcut("c")
        Button("Save As...") { model.actions?.saveAs(entry) }.keyboardShortcut("s")
        Button("Show in Finder") { model.actions?.reveal(entry) }
        Button("Restore") { model.actions?.restore(entry) }.keyboardShortcut(.return, modifiers: [])
        if GlintCloud.isAvailable {
            Divider()
            if let link = cloudLink {
                Button("Copy Link") { CloudShare.shared.copy(link) }
                Button("Open Link") { CloudShare.openOwned(.upload(link.id), fallback: link.url) }
                Button(collectableIDs.count > 1 ? "Add \(collectableIDs.count) Uploads to a Collection..." : "Add to Collection...") {
                    CaptureHistory.shared.hold(CollectionPickerWindow.show(uploadIDs: collectableIDs))
                }
                Button("Who Can See...") {
                    CaptureHistory.shared.hold(CloudAccessWindow.show(.upload(link.id), name: link.name ?? entry.fileURL.lastPathComponent))
                }
                Button("Delete Upload...") { CloudShare.shared.deleteUpload(of: entry.fileURL) }
            } else {
                Button("Upload to Glint Cloud") { CloudShare.shared.share(entry.fileURL) }
                    .disabled(CloudShare.shared.states[entry.fileURL] != nil)
            }
        }
        Divider()
        Button("Delete...") { model.actions?.delete(entry, in: model) }.keyboardShortcut(.delete, modifiers: [])
    }

    private static let formatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f
    }()

    static func relative(_ date: Date) -> String {
        Date().timeIntervalSince(date) < 60 ? "Just now" : formatter.localizedString(for: date, relativeTo: Date())
    }

    private static var icons: [String: NSImage] = [:]

    static func icon(for bundleID: String) -> NSImage? {
        if let cached = icons[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }

    /// The app's name (search finds captures by it).
    static func appName(for bundleID: String) -> String? {
        if let cached = appNames[bundleID] { return cached }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { FileManager.default.displayName(atPath: $0.path) }
            .map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 }
        appNames[bundleID] = name
        return name
    }
    private static var appNames: [String: String] = [:]

    /// A recording's length: the movie's duration, or the sum of a GIF's frame delays.
    static func duration(_ url: URL, gif: Bool) async -> Double? {
        guard gif else { return try? await AVURLAsset(url: url).load(.duration).seconds }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return (0..<CGImageSourceGetCount(source)).reduce(0.0) { sum, i in
            let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
            let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            return sum + delay
        }
    }

    static func thumbnail(_ url: URL) async -> NSImage? {
        if ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.maximumSize = CGSize(width: 520, height: 520)
            generator.appliesPreferredTrackTransform = true
            guard let cg = try? await generator.image(at: .zero).image else { return nil }
            return NSImage(cgImage: cg, size: CGSize(width: cg.width, height: cg.height))
        }
        return await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: 520,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                  ] as CFDictionary)
            else { return nil }
            return NSImage(cgImage: cg, size: CGSize(width: cg.width, height: cg.height))
        }.value
    }
}

/// The "…" button: Keep History and Clear History….
struct MoreButton: View {
    @ObservedObject var model: HistoryModel
    @AppStorage(Prefs.historyDays) private var days

    var body: some View {
        Menu {
            Section("Keep History") {
                ForEach([(-1, "Never"), (1, "1 day"), (3, "3 days"), (7, "1 week"), (30, "1 month")], id: \.0) { value, title in
                    Toggle(title, isOn: Binding(get: { days == value }, set: { if $0 { days = value; HistoryStore.shared.prune(); model.reload() } }))
                }
            }
            Divider()
            Button("Clear History...") { confirmClear() }
        } label: {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.white.opacity(0.6)).frame(width: 4, height: 4) }
            }
            .frame(width: 32, height: 22)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = "Clear Capture History?"
        alert.informativeText = "All captures in the history are deleted for good. This can't be undone."
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")
        guard CaptureHistory.shared.runAlert(alert) == .alertFirstButtonReturn else { return }
        HistoryStore.shared.clear()
        model.reload()
    }
}

/// The panel's dark blur.
struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The top right corner of a thumbnail, cut along the diagonal (the uploaded-to-Glint-Cloud mark).
private struct CornerTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

/// Holds a NotificationCenter observer so its own block can remove it (a captured `var token` warns).
final class OneShotObserver: @unchecked Sendable {
    var token: NSObjectProtocol?
    func remove() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
    }
}
