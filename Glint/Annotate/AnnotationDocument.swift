import AppKit
import Observation

/// State of one Annotate window: the screenshot, its annotations and the current tool settings.
@Observable
final class AnnotationDocument {
    private(set) var baseImage: CGImage
    /// Size in points (pixels / scale).
    private(set) var imageSize: CGSize
    let scale: CGFloat
    /// Name used for Export and drag & drop.
    var fileName: String

    var annotations: [Annotation] = [] { didSet { isDirty = true; if !isInteracting { updateExpansion() } } }
    /// A drag is in progress: the canvas only grows (Automatically expand canvas) once it ends.
    @ObservationIgnored var isInteracting = false { didSet { if !isInteracting { updateExpansion() } } }
    /// Room added around the canvas so every annotation fits (Annotate setting "Automatically expand canvas").
    private(set) var expansion = BackgroundStyle.Insets()
    /// "Grow canvas": annotations past the screenshot widen the canvas; off, their outside parts are cut off.
    var expandsCanvas = Defaults[Prefs.annotateExpandCanvas] { didSet { if expandsCanvas != oldValue { updateExpansion() } } }
    var selectedID: UUID? {
        didSet {
            if selectedID != nil { placedID = nil; redactGroup = [] }
            if !keepsMarks { markedIDs = [] }
            if selectedID != oldValue { onSelectionChange?() }
        }
    }
    /// ⌘-clicked objects selected together with `selectedID` (the one whose options the sidebar shows): they move,
    /// change style and are deleted together.
    var markedIDs: Set<UUID> = []
    @ObservationIgnored private var keepsMarks = false
    /// Everything selected: the selection and the ⌘-clicked objects.
    var selectedIDs: Set<UUID> { markedIDs.union(selectedID.map { [$0] } ?? []) }

    /// ⌘-click: adds the object to the selection, or takes it out again.
    func toggleMark(_ id: UUID) {
        var all = selectedIDs
        if all.contains(id) { all.remove(id) } else { all.insert(id) }
        let primary = all.contains(id) ? id : (selectedID.flatMap { all.contains($0) ? $0 : nil } ?? all.first)
        setSelection(primary, marked: all)
    }

    /// Makes `id` the one the sidebar shows, keeping the rest of the selection (a click on one of several selected).
    func focusSelected(_ id: UUID) { setSelection(id, marked: selectedIDs) }

    private func setSelection(_ primary: UUID?, marked: Set<UUID>) {
        keepsMarks = true
        selectedID = primary
        keepsMarks = false
        markedIDs = primary.map { marked.subtracting([$0]) } ?? []
    }
    /// The object just placed while placed objects stay unselected (Settings): it shows no handles, but the toolbar's
    /// options still change it until something else is selected or drawn, the tool changes or the canvas is clicked.
    @ObservationIgnored var placedID: UUID? { didSet { if placedID != nil { redactGroup = [] } } }
    /// The redactions Auto Redact just added: until the next click on the canvas (or a selection) the Redact options
    /// change all of them, like the Counter tool's options change every counter.
    @ObservationIgnored var redactGroup: [UUID] = []
    /// The Strength the group was last given (a different slider value means the slider moved).
    @ObservationIgnored private var redactGroupAmount: CGFloat = 0
    var hasRedactGroup: Bool { !redactGroup.isEmpty && annotations.contains { redactGroup.contains($0.id) } }
    /// Lets the toolbar follow the selection (it shows the selected object's options).
    @ObservationIgnored var onSelectionChange: (() -> Void)?
    var editingTextID: UUID?
    var tool: AnnotateTool = .highlighter { didSet { if tool != oldValue { placedID = nil } } }
    var color: AnnotationColor = .red
    var thickness = AnnotationStyle.defaultThickness
    var fontSize: CGFloat = 30
    /// Backdrop from the Background tool; nil = none.
    var background: BackgroundStyle? { didSet { isDirty = true; updateExpansion() } }

    /// A background change made in the Background panel: undoable. A slider drag (changes less than 0.6 s apart) is
    /// one step, so ⌘Z goes back to how it was before the drag began.
    func changeBackground(to value: BackgroundStyle?) {
        guard value != background else { return }
        if !backgroundUndoOpen {
            backgroundUndoOpen = true
            let before = background
            undoManager.registerUndo(withTarget: self) { $0.restoreBackground(before) }
            undoManager.setActionName("Change Background")
        }
        backgroundUndoClose?.cancel()
        let close = DispatchWorkItem { [weak self] in self?.backgroundUndoOpen = false }
        backgroundUndoClose = close
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: close)
        background = value
    }

    @ObservationIgnored private var backgroundUndoOpen = false
    @ObservationIgnored private var backgroundUndoClose: DispatchWorkItem?

    private func restoreBackground(_ value: BackgroundStyle?) {
        let current = background
        undoManager.registerUndo(withTarget: self) { $0.restoreBackground(current) }
        undoManager.setActionName("Change Background")
        backgroundUndoOpen = false
        background = value
        BackgroundStyle.lastUsed = value
    }
    /// The Filters tool's color look (none by default).
    var filter = ImageFilter() { didSet { isDirty = true } }

    /// A filter change made in the Filters panel: undoable, a slider drag being one step (like the background).
    func changeFilter(to value: ImageFilter) {
        guard value != filter else { return }
        if !filterUndoOpen {
            filterUndoOpen = true
            let before = filter
            undoManager.registerUndo(withTarget: self) { $0.restoreFilter(before) }
            undoManager.setActionName("Change Filter")
        }
        filterUndoClose?.cancel()
        let close = DispatchWorkItem { [weak self] in self?.filterUndoOpen = false }
        filterUndoClose = close
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: close)
        filter = value
    }

    @ObservationIgnored private var filterUndoOpen = false
    @ObservationIgnored private var filterUndoClose: DispatchWorkItem?

    private func restoreFilter(_ value: ImageFilter) {
        let current = filter
        undoManager.registerUndo(withTarget: self) { $0.restoreFilter(current) }
        undoManager.setActionName("Change Filter")
        filterUndoOpen = false
        filter = value
    }

    var isBackgroundPanelOpen = false
    /// Window capture (raw window with its own shadow): only Padding is adjustable in the Background tool.
    var isWindowCapture = false

    var layout: BackgroundStyle.Layout {
        displayBackground?.layout(for: imageSize) ?? BackgroundStyle.Layout(canvasSize: imageSize, imageOrigin: .zero)
    }

    /// The background as drawn and exported: the Background tool's, plus the automatic canvas expansion
    /// (transparent where there is no background).
    var displayBackground: BackgroundStyle? {
        guard !expansion.isZero else { return background }
        var bg = background ?? BackgroundStyle(fill: .transparent)
        bg.expansion = expansion
        return bg
    }

    /// Margin kept around annotations that reach past the canvas.
    private static let expansionMargin: CGFloat = 20

    private func updateExpansion() {
        var next = BackgroundStyle.Insets()
        if expandsCanvas, !isCropping {
            let base = background?.layout(for: imageSize) ?? BackgroundStyle.Layout(canvasSize: imageSize, imageOrigin: .zero)
            let canvas = CGRect(origin: CGPoint(x: -base.imageOrigin.x, y: -base.imageOrigin.y), size: base.canvasSize)
            // The furthest overshoot on any side, added on every side: the screenshot stays centered.
            var reach: CGFloat = 0
            for a in annotations {
                let r = bounds(of: a)
                guard r.width.isFinite, r.height.isFinite else { continue }
                reach = max(reach, canvas.minX - r.minX, canvas.minY - r.minY, r.maxX - canvas.maxX, r.maxY - canvas.maxY)
            }
            if reach > 0 {
                let e = (reach + Self.expansionMargin).rounded(.up)
                next = BackgroundStyle.Insets(top: e, left: e, bottom: e, right: e)
            }
        }
        if next != expansion { expansion = next }
    }

    /// How much of the document an annotation covers (points), including its stroke.
    func bounds(of a: Annotation) -> CGRect {
        switch a.kind {
        case .text(let s):
            return CGRect(origin: a.start, size: AnnotationRenderer.styledTextSize(s, size: a.fontSize, style: TextStyle(variant: a.variant)))
        case .counter(let n):
            let c = counter.resolved(for: a)
            let d = c.diameter
            let w = max(d, AnnotationRenderer.counterLabelWidth(c.style.label(c.start + n - 1), diameter: d))
            return CGRect(x: a.start.x - w / 2, y: a.start.y - d / 2, width: w, height: d)
        case .draw, .highlighter:
            let xs = a.points.map(\.x), ys = a.points.map(\.y)
            let pad = a.kind == .highlighter ? AnnotationRenderer.highlighterWidth(of: a) / 2 : a.lineWidth / 2
            return CGRect(x: (xs.min() ?? 0) - pad, y: (ys.min() ?? 0) - pad,
                          width: (xs.max() ?? 0) - (xs.min() ?? 0) + pad * 2, height: (ys.max() ?? 0) - (ys.min() ?? 0) + pad * 2)
        case .line, .arrow:
            var r = a.rect
            if let c = a.control { r = r.union(CGRect(origin: c, size: .zero)) }
            return r.insetBy(dx: -a.lineWidth * 2, dy: -a.lineWidth * 2)
        case .magnifier:
            let border = AnnotationRenderer.magnifierBorder(a) / 2
            return a.rect.union(a.bubbleRect).insetBy(dx: -border, dy: -border)
        default:
            return a.rect.insetBy(dx: -a.lineWidth / 2, dy: -a.lineWidth / 2)
        }
    }
    private(set) var isDirty = false

    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private(set) lazy var effects = RedactEffects(base: baseImage, scale: scale)
    /// Crop mode is active (the toolbar and canvas switch to crop controls).
    var isCropping = false { didSet { updateExpansion() } }
    /// Resize mode is open (the tools rest; Export and Done wait for Resize or Cancel).
    var isResizing = false

    // Per-tool options (toolbar menus).
    var redactMode: RedactMode = .pixelate
    var redactAmount: CGFloat = 0.5
    var redactTextOnly = false
    var spotlightShape: SpotlightShape = .rounded
    /// Spotlight: brightness inside it (125% brightens it a little) and of everything else.
    var spotlightBrightness: CGFloat = 1.25
    var spotlightRest: CGFloat = 0.5
    /// Spotlight: annotations outside it keep their look (off: they dim with everything else), a soft edge (0…1)
    /// and a border in the color.
    var spotlightKeepsAnnotations = false
    var spotlightSoftness: CGFloat = 0.3
    var spotlightBorder = false
    /// Magnifier: callout or in place, shape, zoom, what links a callout to its area, smooth scaling, and whether
    /// annotations under the area are enlarged too.
    var magnifierStyle: MagnifierStyle = .callout
    var magnifierShape: MagnifierShape = .circle
    var magnifierZoom: CGFloat = 2
    var magnifierLink: MagnifierLink = .line
    var magnifierSmooth = false
    var magnifierIncludesAnnotations = true
    /// Hand-drawn look: the tools it's on for (remembered between editors) and how rough it is.
    var handDrawnTools: Set<AnnotateTool> = Set(UserDefaults.standard.string(forKey: "annotate.handDrawnTools")?
        .split(separator: ",").compactMap { AnnotateTool(rawValue: String($0)) } ?? []) {
        didSet { UserDefaults.standard.set(handDrawnTools.map(\.rawValue).sorted().joined(separator: ","), forKey: "annotate.handDrawnTools") }
    }
    var roughness: HandDrawn.Roughness = HandDrawn.Roughness(rawValue: UserDefaults.standard.integer(forKey: "annotate.roughness")) ?? .medium {
        didSet { UserDefaults.standard.set(roughness.rawValue, forKey: "annotate.roughness") }
    }
    var arrowStyle: ArrowStyle = .standard
    var textStyle: TextStyle = .standard
    /// Shared by every counter; changing the size resizes all of them.
    var counter = CounterSettings() { didSet { isDirty = true; updateExpansion() } }
    /// Images added with Add screenshot, by `Annotation.Kind.image` key (kept when an object is deleted, for undo).
    @ObservationIgnored var images: [String: CGImage] = [:]

    /// The Emoji tool: what a click places, and how big (points).
    var emoji = "👍"
    var emojiSize: CGFloat = 64
    /// The `images` keys of placed emoji (⇧ lines a new one up with the previous one).
    @ObservationIgnored private(set) var emojiKeys: Set<String> = []

    /// Places an image object without an undo step of its own (the canvas makes one for the whole click and drag).
    func stampImage(_ image: CGImage, size: CGSize, center: CGPoint) -> Annotation {
        let key = UUID().uuidString
        images[key] = image
        emojiKeys.insert(key)
        let origin = CGPoint(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded())
        let a = Annotation(kind: .image(key), start: origin, end: CGPoint(x: origin.x + size.width, y: origin.y + size.height),
                           color: color, thickness: thickness)
        annotations.append(a)
        return a
    }

    /// Adds an image as a movable object, `size` in points, centered on `center`, and selects it.
    func addImage(_ image: CGImage, size: CGSize, center: CGPoint) {
        let key = UUID().uuidString
        images[key] = image
        checkpoint("Add Screenshot")
        let origin = CGPoint(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded())
        let a = Annotation(kind: .image(key), start: origin, end: CGPoint(x: origin.x + size.width, y: origin.y + size.height),
                           color: color, thickness: thickness)
        annotations.append(a)
        selectedID = a.id
    }

    /// "Lock canvas" off (bottom bar): a drawing tool started on an object grabs it instead of drawing.
    var canvasUnlocked = !Defaults[Prefs.annotateLockCanvas]
    /// Outside Annotate mode the tools rest: the canvas works like the Select tool.
    var toolsResting = false
    /// Text line boxes found in the screenshot (for the highlighter and Redact's Text only), filled in shortly after
    /// opening. Observed: Text only redactions draw again once they're known.
    private(set) var textLines: [CGRect] = [] { didSet { effects.textLines = textLines } }
    /// The words found, line by line in reading order (selecting and copying text with the Select tool).
    private(set) var textWordLines: [[TextRecognizer.Word]] = []

    /// Web and mail links in the screenshot's text and QR codes (the bottom bar's Links list).
    private(set) var links: [URL] = []

    /// The text recognition running (or done) for the current image; Auto Redact waits for it.
    @ObservationIgnored private var textTask: Task<Void, Never>?

    func detectText() {
        let image = baseImage, scale = scale
        textTask = Task {
            // The capture's stored text when there is one; otherwise the accurate recognizer (links need every
            // character right), and the result is kept with the capture for next time.
            let file = textFile, size = imageSize
            let stored = file.flatMap { HistoryStore.shared.ocrLines(for: $0, size: size) }
            async let codes = TextRecognizer.barcodes(image)
            let lines: [TextRecognizer.Line]
            if let stored { lines = stored } else {
                lines = await TextRecognizer.recognize(image, scale: scale)
                if let file { HistoryStore.shared.setOCR(lines, size: size, for: file) }
            }
            let payloads = await codes
            guard image === baseImage else { return }  // cropped meanwhile: that image's own detection follows
            textLines = lines.map(\.rect)
            textWordLines = lines.sorted { abs($0.rect.midY - $1.rect.midY) > min($0.rect.height, $1.rect.height) / 2 ? $0.rect.midY < $1.rect.midY : $0.rect.minX < $1.rect.minX }
                .map(\.words).filter { !$0.isEmpty }
            links = TextCapture.links(in: lines, codes: payloads)
        }
    }

    /// Auto Redact: Redact objects (in the Redact tool's current mode) over everything of `kinds` found in the text
    /// and, for faces, the image, as one undo step. Places already covered by a redaction are left alone. Returns how
    /// many were added.
    func autoRedact(_ kinds: Set<SensitiveKind>) async -> Int {
        await textTask?.value
        let lines = textWordLines, image = baseImage, scale = scale
        var boxes = await Task.detached(priority: .userInitiated) {
            SensitiveText.boxes(in: lines, kinds: kinds) + (kinds.contains(.face) ? SensitiveText.faces(in: image, scale: scale) : [])
        }.value
        guard image === baseImage else { return 0 }
        let bounds = CGRect(origin: .zero, size: imageSize)
        let covered = annotations.filter { $0.kind == .redact }.map(\.rect)
        boxes = boxes.map { $0.intersection(bounds) }.filter { box in
            !box.isEmpty && !covered.contains { $0.insetBy(dx: -1, dy: -1).contains(box) }
        }
        guard !boxes.isEmpty else { return 0 }
        checkpoint("Auto Redact")
        let added = boxes.map { box in
            var a = Annotation(kind: .redact, start: CGPoint(x: box.minX, y: box.minY), end: CGPoint(x: box.maxX, y: box.maxY),
                               color: color, thickness: thickness)
            a.variant = redactMode.rawValue
            a.amount = redactMode.fittingAmount(textHeight: box.height - 2)
            return a
        }
        annotations += added
        selectedID = nil
        placedID = nil
        redactGroup = added.map(\.id)
        redactGroupAmount = redactAmount
        return boxes.count
    }

    /// The Redact options for every redaction Auto Redact just added: a new mode gives each the strength that suits
    /// its text; moving the Strength slider gives all of them its value.
    private func applyStyleToRedactGroup() {
        let amountMoved = redactAmount != redactGroupAmount
        redactGroupAmount = redactAmount
        checkpoint("Change Style")
        var list = annotations
        for i in list.indices where redactGroup.contains(list[i].id) {
            let r = list[i].rect
            if list[i].variant != redactMode.rawValue {
                list[i].variant = redactMode.rawValue
                list[i].amount = redactMode.fittingAmount(textHeight: r.height - 2)
            } else if amountMoved {
                list[i].amount = redactAmount
            }
            list[i].redactTextOnly = redactTextOnly ? true : nil
        }
        annotations = list
    }

    /// The text line under a point, if any (a little vertical slack for imprecise clicks).
    func textLine(at p: CGPoint) -> CGRect? {
        textLines.filter { $0.insetBy(dx: -4, dy: -3).contains(p) }.min { $0.height < $1.height }
    }

    /// `textFile`: the history capture this image is, whose stored text recognition is used (and filled in when
    /// it's missing) instead of reading the text again.
    init(image: CGImage, scale: CGFloat, fileName: String, textFile: URL? = nil) {
        baseImage = image
        self.scale = max(scale, 1)
        imageSize = CGSize(width: CGFloat(image.width) / self.scale, height: CGFloat(image.height) / self.scale)
        self.fileName = fileName
        self.textFile = textFile
        detectText()
    }

    /// The history file the (unedited) screenshot is; forgotten once the image changes (a crop, a resize).
    @ObservationIgnored private var textFile: URL?

    var selected: Annotation? {
        get { annotations.first { $0.id == selectedID } }
        set {
            guard let newValue, let i = annotations.firstIndex(where: { $0.id == newValue.id }) else { return }
            annotations[i] = newValue
        }
    }

    /// What the toolbar's options change: the selection, else the object just placed.
    var styleTarget: Annotation? {
        if let selected { return selected }
        guard let placedID else { return nil }
        return annotations.first { $0.id == placedID }
    }

    var nextCounter: Int {
        let numbers = annotations.compactMap { a -> Int? in if case .counter(let n) = a.kind { n } else { nil } }
        return (numbers.max() ?? 0) + 1
    }

    // MARK: Undo

    /// Records the current annotations so the next change can be undone.
    func checkpoint(_ name: String) {
        let previous = annotations
        undoManager.registerUndo(withTarget: self) { doc in doc.restore(previous, name: name) }
        undoManager.setActionName(name)
    }

    private func restore(_ state: [Annotation], name: String) {
        let current = annotations
        undoManager.registerUndo(withTarget: self) { doc in doc.restore(current, name: name) }
        undoManager.setActionName(name)
        annotations = state
        if let id = selectedID, !state.contains(where: { $0.id == id }) { selectedID = nil }
    }

    func deleteSelected() {
        let ids = selectedIDs
        guard !ids.isEmpty else { return }
        checkpoint("Delete")
        annotations.removeAll { ids.contains($0.id) }
        selectedID = nil
    }

    func duplicateSelected() {
        guard var copy = selected?.duplicated() else { return }
        checkpoint("Duplicate")
        copy.offset(by: CGVector(dx: 16, dy: 16))
        if case .counter = copy.kind { copy.kind = .counter(nextCounter) }
        annotations.append(copy)
        selectedID = copy.id
    }

    /// Loads the selected object's style into the toolbar settings (so its options show its values).
    func adoptStyleOfSelection() {
        guard let a = selected else { return }
        let tool = AnnotateTool(drawing: a.kind)
        if tool.usesColor || a.spotBorder == true { color = a.color }
        // A counter's size is shared by all counters, not stored per object.
        if tool.usesThickness, tool != .counter { thickness = a.thickness }
        switch a.kind {
        case .redact:
            redactMode = RedactMode(rawValue: a.variant) ?? redactMode
            redactAmount = a.amount
            redactTextOnly = a.redactTextOnly ?? false
        case .spotlight:
            spotlightShape = SpotlightShape(rawValue: a.variant) ?? spotlightShape
            spotlightBrightness = a.spotInside
            spotlightRest = a.spotRest
            spotlightKeepsAnnotations = a.spotKeeps
            spotlightSoftness = a.spotSoft
            spotlightBorder = a.spotBorder ?? false
        case .magnifier:
            magnifierStyle = a.magnifierStyle
            magnifierShape = a.magnifierShape
            magnifierZoom = a.magnification
            magnifierLink = a.magnifierLink
            magnifierSmooth = a.magSmooth ?? false
            magnifierIncludesAnnotations = a.magIncludes ?? true
        case .arrow: arrowStyle = ArrowStyle(rawValue: a.variant) ?? arrowStyle
        case .text: textStyle = TextStyle(variant: a.variant); fontSize = a.fontSize
        default: break
        }
        if HandDrawn.tools.contains(tool) {
            if let level = a.sketch.flatMap(HandDrawn.Roughness.init(rawValue:)) {
                handDrawnTools.insert(tool)
                roughness = level
            } else {
                handDrawnTools.remove(tool)
            }
        }
    }

    /// New objects of `tool` get the hand-drawn look when it's on for that tool.
    func applySketch(to a: inout Annotation, tool: AnnotateTool) {
        guard HandDrawn.tools.contains(tool) else { return }
        if handDrawnTools.contains(tool) {
            a.sketch = roughness.rawValue
            if a.sketchSeed == nil { a.sketchSeed = HandDrawn.newSeed() }
        } else {
            a.sketch = nil
        }
    }

    /// ⌘R: a new random sketch for the selected hand-drawn shape.
    func newSketch() {
        guard var a = selected, a.sketch != nil else { return }
        checkpoint("New Sketch")
        a.sketchSeed = HandDrawn.newSeed()
        selected = a
    }

    /// Applies the toolbar's color/thickness/size to the selected object (or the one just placed).
    func applyStyleToSelection() {
        if styleTarget == nil, hasRedactGroup { applyStyleToRedactGroup(); return }
        guard let target = styleTarget else { return }
        checkpoint("Change Style")
        // The ⌘-clicked objects change with the selection.
        let ids = markedIDs.union([target.id])
        var list = annotations
        for i in list.indices where ids.contains(list[i].id) { list[i] = styled(list[i]) }
        annotations = list
    }

    /// `a` with the toolbar's color, size and the options of its kind.
    private func styled(_ a: Annotation) -> Annotation {
        var a = a
        a.color = color
        a.thickness = thickness
        a.fontSize = fontSize
        switch a.kind {
        case .redact: a.variant = redactMode.rawValue; a.amount = redactAmount; a.redactTextOnly = redactTextOnly ? true : nil
        case .spotlight:
            a.variant = spotlightShape.rawValue
            a.spotBrightness = spotlightBrightness
            a.restBrightness = spotlightRest
            a.spotKeepsAnnotations = spotlightKeepsAnnotations
            a.spotSoftness = spotlightSoftness
            a.spotBorder = spotlightBorder
        case .magnifier:
            let wasInPlace = a.magnifierStyle == .inPlace
            applyMagnifierOptions(to: &a)
            // Back from In Place: the callout's own bubble comes back where it was (a new place if it never had one).
            if wasInPlace, magnifierStyle == .callout, a.magCenter == nil { placeBubble(&a) }
        case .arrow: a.variant = arrowStyle.rawValue
        case .text: a.variant = textStyle.rawValue
        default: break
        }
        applySketch(to: &a, tool: AnnotateTool(drawing: a.kind))
        return a
    }

    // MARK: Magnifiers

    func applyMagnifierOptions(to a: inout Annotation) {
        a.variant = magnifierShape.rawValue
        a.magStyle = magnifierStyle.rawValue
        a.magLink = magnifierLink.rawValue
        a.magSmooth = magnifierSmooth
        a.magIncludes = magnifierIncludesAnnotations
        // The zoom keeps the bubble's center: the bubble grows or shrinks around it.
        a.magZoom = MagnifierZoom.clamp(magnifierZoom)
    }

    /// Puts a callout's bubble next to its area, on the side with the most free room inside the canvas (12 pt from
    /// the area), so it stays on the canvas when it fits.
    func placeBubble(_ a: inout Annotation) {
        let base = background?.layout(for: imageSize) ?? BackgroundStyle.Layout(canvasSize: imageSize, imageOrigin: .zero)
        let canvas = CGRect(origin: CGPoint(x: -base.imageOrigin.x, y: -base.imageOrigin.y), size: base.canvasSize)
        let r = a.rect, z = a.magnification
        let w = r.width * z, h = r.height * z, gap: CGFloat = 12 + AnnotationRenderer.magnifierBorder(a)
        let candidates = [
            (CGPoint(x: r.maxX + gap + w / 2, y: r.midY), canvas.maxX - r.maxX - gap - w),  // right
            (CGPoint(x: r.minX - gap - w / 2, y: r.midY), r.minX - gap - w - canvas.minX),  // left
            (CGPoint(x: r.midX, y: r.maxY + gap + h / 2), canvas.maxY - r.maxY - gap - h),  // below
            (CGPoint(x: r.midX, y: r.minY - gap - h / 2), r.minY - gap - h - canvas.minY),  // above
        ]
        guard var center = candidates.max(by: { $0.1 < $1.1 })?.0 else { return }
        // Slide it along the side into the canvas where there's room.
        if w < canvas.width { center.x = min(max(center.x, canvas.minX + w / 2), canvas.maxX - w / 2) }
        if h < canvas.height { center.y = min(max(center.y, canvas.minY + h / 2), canvas.maxY - h / 2) }
        a.magCenter = center
    }

    // MARK: Counters

    private var selectedCounter: Annotation? {
        guard let a = selected, case .counter = a.kind else { return nil }
        return a
    }

    /// The counter options the toolbar shows: the selected counter's own values, otherwise the shared ones.
    var shownCounter: CounterSettings { selectedCounter.map { counter.resolved(for: $0) } ?? counter }

    /// Changes counter options: only the selected counter's when one is selected, otherwise every counter's
    /// (the changed option replaces their own values).
    func changeCounter(_ change: (inout CounterSettings) -> Void) {
        if var a = selectedCounter {
            var s = counter.resolved(for: a)
            change(&s)
            checkpoint("Change Style")
            a.counterStyle = s.style.rawValue
            a.counterSize = s.size
            selected = a
            return
        }
        let before = counter
        change(&counter)
        let styleChanged = counter.style != before.style, sizeChanged = counter.size != before.size
        guard styleChanged || sizeChanged,
              annotations.contains(where: { a in if case .counter = a.kind { (styleChanged && a.counterStyle != nil) || (sizeChanged && a.counterSize != nil) } else { false } })
        else { return }
        checkpoint("Change Style")
        for i in annotations.indices {
            guard case .counter = annotations[i].kind else { continue }
            if styleChanged { annotations[i].counterStyle = nil }
            if sizeChanged { annotations[i].counterSize = nil }
        }
    }

    /// Gives every counter the toolbar color (counter tool with nothing selected).
    func recolorCounters() {
        guard annotations.contains(where: { a in if case .counter = a.kind { a.color != color } else { false } }) else { return }
        checkpoint("Change Style")
        for i in annotations.indices {
            if case .counter = annotations[i].kind { annotations[i].color = color }
        }
    }

    func markSaved() { isDirty = false }

    /// Restores a re-editable save (`ImageEdit`).
    func restore(_ edit: ImageEdit) {
        annotations = edit.annotations
        background = edit.background
        filter = edit.filter ?? ImageFilter()
        counter = edit.counter
        isWindowCapture = edit.isWindowCapture
        markSaved()
    }

    // MARK: Crop and Resize

    /// Replaces the screenshot with `image` (annotations already flattened into it), undoable.
    func replaceImage(_ image: CGImage, name: String) {
        let previous = (baseImage, imageSize, annotations, realBackground, isFlipped)
        undoManager.registerUndo(withTarget: self) { doc in doc.restoreImage(previous, name: name) }
        undoManager.setActionName(name)
        setImage(image)
        annotations = []
        selectedID = nil
    }

    private func restoreImage(_ state: (CGImage, CGSize, [Annotation], BackgroundStyle?, Bool), name: String) {
        let current = (baseImage, imageSize, annotations, realBackground, isFlipped)
        undoManager.registerUndo(withTarget: self) { doc in doc.restoreImage(current, name: name) }
        undoManager.setActionName(name)
        setImage(state.0)
        isFlipped = state.4
        annotations = state.2
        if isCropping { backgroundBeforeCrop = state.3 } else { background = state.3 }
        selectedID = nil
    }

    /// Turns or mirrors the screenshot; the annotations go along and stay editable. Undoable.
    func transform(_ t: ImageTransform) {
        guard let image = CropState.transform(baseImage, t) else { return }
        let old = imageSize
        let previous = (baseImage, imageSize, annotations, realBackground, isFlipped)
        undoManager.registerUndo(withTarget: self) { doc in doc.restoreImage(previous, name: t.title) }
        if t == .flipHorizontal { isFlipped.toggle() }
        undoManager.setActionName(t.title)
        let moved = annotations.map { transformed($0, t, in: old) }
        setImage(image)
        annotations = moved
    }

    /// Where an annotation goes when the screenshot (`size`) turns or is mirrored. Shapes and lines follow exactly;
    /// text, counters and added images keep their upright look and move with their center.
    private func transformed(_ a: Annotation, _ t: ImageTransform, in size: CGSize) -> Annotation {
        func f(_ p: CGPoint) -> CGPoint { t.map(p, in: size) }
        var b = a
        switch a.kind {
        case .text, .counter, .image:
            let box = bounds(of: a)
            let c = f(CGPoint(x: box.midX, y: box.midY))
            b.offset(by: CGVector(dx: c.x - box.midX, dy: c.y - box.midY))
        case .line, .arrow:
            b.start = f(a.start); b.end = f(a.end); b.control = a.control.map(f)
        case .draw, .highlighter:
            b.points = a.points.map(f); b.start = f(a.start); b.end = f(a.end)
        default:
            let r = CGRect(corner: f(a.start), f(a.end))
            b.start = CGPoint(x: r.minX, y: r.minY); b.end = CGPoint(x: r.maxX, y: r.maxY)
        }
        return b
    }

    /// The screenshot is mirrored left–right (Flip in Crop & Resize shows it; rotating keeps it).
    var isFlipped = false

    /// While cropping, `background` is the crop's transparent room; the user's background waits here.
    var backgroundBeforeCrop: BackgroundStyle?
    /// The ratio of the last applied crop (Crop & Resize starts with it again; nil = Freeform).
    var cropRatio: (ratio: CropState.Ratio, typed: CGSize?)?
    private var realBackground: BackgroundStyle? { isCropping ? backgroundBeforeCrop : background }

    private func setImage(_ image: CGImage, detectsText: Bool = true) {
        textFile = nil
        baseImage = image
        imageSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        effects = RedactEffects(base: image, scale: scale)
        textLines = []
        textWordLines = []
        isDirty = true
        if detectsText { detectText() }
    }

    /// Resize's live preview: the screenshot as it would be (annotations flattened into it), shown at its new size
    /// until Resize keeps it or Cancel brings the original back. Not an undo step; nil = the original.
    func showPreview(_ image: CGImage?) {
        if let image {
            if beforePreview == nil { beforePreview = (baseImage, annotations, isDirty) }
            setImage(image, detectsText: false)
            annotations = []
            selectedID = nil
        } else if let before = beforePreview {
            beforePreview = nil
            setImage(before.image, detectsText: true)
            annotations = before.annotations
            isDirty = before.dirty
        }
    }

    /// Keeps the preview as one undo step.
    func keepPreview(name: String) {
        guard beforePreview != nil else { return }
        let result = baseImage
        showPreview(nil)
        replaceImage(result, name: name)
    }

    var isShowingPreview: Bool { beforePreview != nil }
    private var beforePreview: (image: CGImage, annotations: [Annotation], dirty: Bool)?

    /// The screenshot with annotations (no background), at full resolution.
    func flattened() -> CGImage? {
        filtered { base in
            AnnotationRenderer.export(base: base, imageSize: imageSize, effects: effects, annotations: annotations, counter: counter,
                                      images: images)
        }
    }

    // MARK: Output

    func renderedImage() -> CGImage? {
        filtered { base in
            AnnotationRenderer.export(base: base, imageSize: imageSize, effects: effects, annotations: annotations,
                                      background: displayBackground, counter: counter, images: images)
        }
    }

    /// An export with the filter: on the screenshot before the annotations go on, or on the finished image.
    private func filtered(_ render: (CGImage) -> CGImage?) -> CGImage? {
        guard !filter.isIdentity else { return render(baseImage) }
        if filter.scope == .content { return render(filter.apply(baseImage)) }
        return render(baseImage).map { filter.apply($0) }
    }
}
