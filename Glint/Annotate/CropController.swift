import AppKit
import SwiftUI

/// Turning or mirroring the whole screenshot (the bottom bar's Rotate and Flip, the Image menu).
enum ImageTransform {
    case rotateRight, rotateLeft, flipHorizontal, flipVertical
    var turns: Bool { self == .rotateRight || self == .rotateLeft }
    var title: String {
        switch self {
        case .rotateRight, .rotateLeft: "Rotate"
        case .flipHorizontal, .flipVertical: "Flip"
        }
    }

    /// Where a point of a `size` screenshot (y-down points) goes.
    func map(_ p: CGPoint, in size: CGSize) -> CGPoint {
        switch self {
        case .rotateRight: CGPoint(x: size.height - p.y, y: p.x)
        case .rotateLeft: CGPoint(x: p.y, y: size.width - p.x)
        case .flipHorizontal: CGPoint(x: size.width - p.x, y: p.y)
        case .flipVertical: CGPoint(x: p.x, y: size.height - p.y)
        }
    }

    /// Where a rectangle goes.
    func map(_ r: CGRect, in size: CGSize) -> CGRect { CGRect(corner: map(r.origin, in: size), map(CGPoint(x: r.maxX, y: r.maxY), in: size)) }
}

/// An exact output size for a platform: the crop keeps its shape and the result is scaled to exactly this size.
struct PlatformSize: Hashable, Identifiable {
    let width: Int
    let height: Int
    let use: String
    var id: String { "\(width)x\(height)" }
    var title: String { "\(width) × \(height)" }

    static let all: [[PlatformSize]] = [
        [PlatformSize(width: 1080, height: 1080, use: "Instagram square"),
         PlatformSize(width: 1080, height: 1350, use: "Instagram portrait"),
         PlatformSize(width: 1080, height: 1920, use: "Stories, Reels, TikTok")],
        [PlatformSize(width: 1200, height: 630, use: "Link previews (Open Graph)"),
         PlatformSize(width: 1200, height: 627, use: "LinkedIn post"),
         PlatformSize(width: 1600, height: 900, use: "X post"),
         PlatformSize(width: 1280, height: 720, use: "YouTube thumbnail")],
        [PlatformSize(width: 1920, height: 1080, use: "Full HD"),
         PlatformSize(width: 1280, height: 800, use: "Mac App Store (16:10)")],
    ]
}

/// State of Crop mode (and Resize mode, which uses the whole image as its frame): crop rectangle (image points; it may lie anywhere, past the screenshot it's the
/// fill), ratio and output size.
@Observable
final class CropState {
    enum Ratio: String, CaseIterable, Identifiable {
        case freeform, customRatio, original, square, r4x3, r3x2, r16x9, r16x10, r191x1, r4x5, r3x4, r2x3, r9x16
        var id: String { rawValue }
        var title: String {
            switch self {
            case .freeform: "Freeform"
            case .customRatio: "Custom Ratio"
            case .original: "Original"
            case .square: "Square"
            case .r4x3: "4:3"
            case .r3x2: "3:2"
            case .r16x9: "16:9"
            case .r16x10: "16:10"
            case .r191x1: "1.91:1"
            case .r4x5: "4:5"
            case .r3x4: "3:4"
            case .r2x3: "2:3"
            case .r9x16: "9:16"
            }
        }
        func value(original: CGSize) -> CGFloat? {
            switch self {
            case .freeform, .customRatio: nil
            case .original: original.width / original.height
            case .square: 1
            case .r4x3: 4.0 / 3
            case .r3x2: 3.0 / 2
            case .r16x9: 16.0 / 9
            case .r16x10: 16.0 / 10
            case .r191x1: 1.91
            case .r4x5: 4.0 / 5
            case .r3x4: 3.0 / 4
            case .r2x3: 2.0 / 3
            case .r9x16: 9.0 / 16
            }
        }
    }

    /// What fills the parts of the crop outside the screenshot.
    enum Fill: Equatable {
        case transparent, auto, white, gray, black, custom(UInt32)
        var title: String {
            switch self {
            case .transparent: "Transparent"
            case .auto: "Auto"
            case .white: "White"
            case .gray: "Gray"
            case .black: "Black"
            case .custom: "Custom Color..."
            }
        }

        /// The fill color for `image`, nil = transparent.
        func color(for image: CGImage) -> CGColor? {
            switch self {
            case .transparent: nil
            case .auto: BackgroundStyle.edgeColor(of: image)
            case .white: CGColor(gray: 1, alpha: 1)
            case .gray: CGColor(gray: 0.5, alpha: 1)
            case .black: CGColor(gray: 0, alpha: 1)
            case .custom(let hex): BackgroundPalette.nsColor(hex).cgColor
            }
        }
    }

    var rect: CGRect
    /// Freeform (the default): the handles change the frame freely and the ratio fields stay blank. A typed or
    /// picked ratio locks the frame to it; a typed one that matches a preset becomes that preset, else Custom Ratio.
    var ratio: Ratio = .freeform
    /// The terms typed into the ratio fields (0 = that field is blank); the ratio of Custom Ratio.
    var typedRatio: CGSize?
    /// The custom ratio last typed: Custom brings it back after another ratio was picked.
    var lastCustomRatio: CGSize?
    var fill: Fill = .auto
    /// An exact size (Exact Size in the ratio menu): the frame is that many pixels of the screenshot as it is now,
    /// nothing is scaled. Dragging the frame to another size keeps its shape (as a custom ratio) and lets this go.
    var platform: PlatformSize?
    /// Straighten, in degrees (positive turns clockwise). The screenshot turns around its middle and shrinks just
    /// enough to fit inside its own frame again (the image keeps its size, no corner is cut off); the corners around
    /// it get the Fill.
    var straighten: Double = 0
    static let straightenRange = -45.0...45.0
    /// The frame or a handle is being dragged (the grid's "While dragging"); set by the overlay only while the
    /// mouse button is down and something moved.
    var isDragging = false

    // Resize mode.
    /// How pixels are made when the size changes.
    enum Resampling: String, CaseIterable {
        case smooth, sharp, enhance
        var title: String {
            switch self {
            case .smooth: "Smooth"
            case .sharp: "Sharp"
            case .enhance: "Enhance"
            }
        }
        var help: String {
            switch self {
            case .smooth: "Blends pixels: best for photos and for making screenshots smaller"
            case .sharp: "Keeps every pixel crisp, no blur: best for interfaces and pixel art scaled up 2× or 3×"
            case .enhance: "Enlarges with Apple's super-resolution model, which adds detail instead of blurring: best for small or blurry "
                + "screenshots and photos. Works on this Mac, takes a few seconds"
            }
        }
        /// The choices this Mac offers (Enhance needs macOS 26 and a Mac that runs the model).
        static var available: [Resampling] { SuperResolution.isAvailable ? allCases : [.smooth, .sharp] }
    }
    var resampling: Resampling = .smooth
    /// Enhance: 0…1 while the enhanced picture is being made, nil otherwise.
    var enhanceProgress: Double?
    /// Add Canvas (Crop): room added around the kept area (pixels), nothing scaled; filled with `fill`.
    var padding = Padding()
    /// Add Canvas: one value for every side.
    var padLinked = true
    /// Rotate and Flip done while cropping (each one an undo step of the document, taken back by Cancel).
    var imageEdits = 0
    /// Resize: about how big the file is now and would be (the export format), nil while it's worked out.
    var currentFileBytes: Int?
    var newFileBytes: Int?

    struct Padding: Equatable {
        var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0
        var isEmpty: Bool { top == 0 && left == 0 && bottom == 0 && right == 0 }
    }
    /// Output scale per axis relative to the crop (Image size popover).
    var outputScaleX: CGFloat = 1
    var outputScaleY: CGFloat = 1
    /// Image size: editing one side scales the other along.
    var lockOutputRatio = true
    var outputInPercent = false
    var snapToEdges = true
    /// Pixels per point of the screenshot (the fields show pixels).
    var pixelScale: CGFloat = 2
    var imageSize: CGSize

    /// Largest crop and output side in pixels (memory).
    static let maxPixels: CGFloat = 16_384
    private var maxCrop: CGFloat { Self.maxPixels / pixelScale }

    init(imageSize: CGSize) {
        self.imageSize = imageSize
        rect = CGRect(origin: .zero, size: imageSize)
        settled = Snapshot(rect: CGRect(origin: .zero, size: imageSize), ratio: .freeform, typedRatio: nil, lastCustomRatio: nil, platform: nil, straighten: 0,
                           padding: Padding(), padLinked: true, outputScaleX: 1, outputScaleY: 1, lockOutputRatio: true,
                           outputInPercent: false, resampling: .smooth, fill: .auto, imageSize: imageSize, imageEdits: 0)
    }

    // MARK: Steps (⌘Z and ⇧⌘Z while cropping or resizing)

    /// Everything Crop and Resize can change. Nothing reaches the screenshot until Crop or Resize is clicked; until
    /// then ⌘Z steps back through these.
    struct Snapshot: Equatable {
        var rect: CGRect, ratio: Ratio, typedRatio: CGSize?, lastCustomRatio: CGSize?, platform: PlatformSize?
        var straighten: Double, padding: Padding, padLinked: Bool
        var outputScaleX: CGFloat, outputScaleY: CGFloat, lockOutputRatio: Bool, outputInPercent: Bool
        var resampling: Resampling, fill: Fill, imageSize: CGSize, imageEdits: Int
    }

    var snapshot: Snapshot {
        get {
            Snapshot(rect: rect, ratio: ratio, typedRatio: typedRatio, lastCustomRatio: lastCustomRatio, platform: platform,
                     straighten: straighten, padding: padding, padLinked: padLinked, outputScaleX: outputScaleX,
                     outputScaleY: outputScaleY, lockOutputRatio: lockOutputRatio, outputInPercent: outputInPercent,
                     resampling: resampling, fill: fill, imageSize: imageSize, imageEdits: imageEdits)
        }
        set {
            rect = newValue.rect; ratio = newValue.ratio; typedRatio = newValue.typedRatio; lastCustomRatio = newValue.lastCustomRatio
            platform = newValue.platform; straighten = newValue.straighten; padding = newValue.padding; padLinked = newValue.padLinked
            outputScaleX = newValue.outputScaleX; outputScaleY = newValue.outputScaleY; lockOutputRatio = newValue.lockOutputRatio
            outputInPercent = newValue.outputInPercent; resampling = newValue.resampling; fill = newValue.fill
            imageSize = newValue.imageSize; imageEdits = newValue.imageEdits
        }
    }

    /// The state the last step ended in, and the steps before and after it.
    @ObservationIgnored private var settled: Snapshot
    @ObservationIgnored private var undoSteps: [Snapshot] = []
    @ObservationIgnored private var redoSteps: [Snapshot] = []

    var canUndo: Bool { !undoSteps.isEmpty || snapshot != settled }
    var canRedo: Bool { !redoSteps.isEmpty && snapshot == settled }

    /// Where the steps start (after the mode has set itself up).
    func startSteps() {
        settled = snapshot
        undoSteps = []
        redoSteps = []
    }

    /// What changed since the last step becomes one (a drag, a typed value, a preset, the slider coming to rest).
    func settle() {
        let now = snapshot
        guard now != settled else { return }
        undoSteps.append(settled)
        redoSteps = []
        settled = now
    }

    /// Back one step; nil when there's none.
    func undo() -> Snapshot? {
        settle()
        guard let previous = undoSteps.popLast() else { return nil }
        redoSteps.append(settled)
        snapshot = previous
        settled = previous
        return previous
    }

    func redo() -> Snapshot? {
        guard snapshot == settled, let next = redoSteps.popLast() else { return nil }
        undoSteps.append(settled)
        snapshot = next
        settled = next
        return next
    }

    /// The frame plus Add Canvas: the whole result, in screenshot points.
    var canvasRect: CGRect {
        let s = pixelScale
        return CGRect(x: rect.minX - padding.left / s, y: rect.minY - padding.top / s,
                      width: rect.width + (padding.left + padding.right) / s, height: rect.height + (padding.top + padding.bottom) / s)
    }

    /// Width / height the frame keeps, nil = freeform.
    var ratioValue: CGFloat? {
        if let p = platform { return CGFloat(p.width) / CGFloat(p.height) }
        if ratio == .customRatio, let t = typedRatio, t.width > 0, t.height > 0 { return t.width / t.height }
        return ratio.value(original: imageSize)
    }

    /// What the two ratio fields show ("" = blank).
    var ratioTerms: (String, String) {
        if let p = platform { return (String(p.width), String(p.height)) }
        if let t = typedRatio { return (Self.term(t.width), Self.term(t.height)) }
        switch ratio {
        case .freeform, .customRatio: return ("", "")
        case .original:
            let w = Int((imageSize.width * pixelScale).rounded()), h = Int((imageSize.height * pixelScale).rounded())
            let g = Self.gcd(w, h)
            return (String(w / max(g, 1)), String(h / max(g, 1)))
        case .square: return ("1", "1")
        default:
            let parts = ratio.title.split(separator: ":").map(String.init)
            return (parts.first ?? "", parts.last ?? "")
        }
    }

    private static func term(_ v: CGFloat) -> String { v <= 0 ? "" : v == v.rounded() ? String(Int(v)) : String(format: "%g", Double(v)) }
    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }

    /// Rotate or Flip turned the screenshot itself: the crop frame turns with it.
    func imageTransformed(_ transform: ImageTransform, newSize: CGSize) {
        let old = imageSize
        imageSize = newSize
        rect = transform.map(rect, in: old)
        guard transform.turns else { return }
        swap(&outputScaleX, &outputScaleY)
        // A fixed ratio turns too (16:9 → 9:16, a custom 2:5 → 5:2, 1080 × 1920 → a 1920 : 1080 frame).
        if let p = platform {
            platform = nil
            ratio = .customRatio
            typedRatio = CGSize(width: p.height, height: p.width)
        } else if let t = typedRatio { typedRatio = CGSize(width: t.height, height: t.width) }
        else if ratio != .freeform, ratio != .original, ratio != .square {
            let (a, b) = ratioTerms
            resolve(CGSize(width: CGFloat(Double(b) ?? 0), height: CGFloat(Double(a) ?? 0)))
        }
    }

    /// The screenshot turned or mirrored (pixels).
    static func transform(_ image: CGImage, _ transform: ImageTransform) -> CGImage? {
        let w = transform.turns ? image.height : image.width, h = transform.turns ? image.width : image.height
        guard let ctx = ImageProcessing.context(width: w, height: h, colorSpace: image.colorSpace) else { return nil }
        // Bottom-left origin: turning the content clockwise on screen is a -90° rotation.
        switch transform {
        case .rotateRight: ctx.translateBy(x: 0, y: CGFloat(h)); ctx.rotate(by: -.pi / 2)
        case .rotateLeft: ctx.translateBy(x: CGFloat(w), y: 0); ctx.rotate(by: .pi / 2)
        case .flipHorizontal: ctx.translateBy(x: CGFloat(w), y: 0); ctx.scaleBy(x: -1, y: 1)
        case .flipVertical: ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    /// How much a `size` image grows when turned by `degrees` so it still covers its own rectangle.
    static func straightenScale(_ degrees: Double, size: CGSize) -> CGFloat {
        let a = abs(degrees) * .pi / 180, w = size.width, h = size.height
        guard w > 0, h > 0 else { return 1 }
        return max((w * cos(a) + h * sin(a)) / w, (w * sin(a) + h * cos(a)) / h)
    }

    /// The image turned by `degrees` (clockwise on screen) around its middle and shrunk to fit inside its rectangle:
    /// same size, the uncovered corners filled with `fill` (nil = transparent).
    static func straightened(_ image: CGImage, degrees: Double, fill: CGColor?) -> CGImage? {
        guard degrees != 0 else { return image }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        guard let ctx = ImageProcessing.context(width: image.width, height: image.height, colorSpace: image.colorSpace) else { return nil }
        ctx.interpolationQuality = .high
        if let fill {
            ctx.setFillColor(fill)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        let s = 1 / straightenScale(degrees, size: CGSize(width: w, height: h))
        ctx.translateBy(x: w / 2, y: h / 2)
        ctx.rotate(by: -degrees * .pi / 180)
        ctx.scaleBy(x: s, y: s)
        ctx.draw(image, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        return ctx.makeImage()
    }

    /// Trim to Content: the part of `image` (pixels) inside its plain border (a margin of one color, or transparent),
    /// plus `margin` pixels of that border (as far as there is one), in points; nil when there is no such border.
    /// Each side is trimmed against the color of its corner. Trimming one side can reveal another's border (a strip
    /// of another color along the right edge kept the top from being plain), so it goes round until nothing changes.
    static func contentRect(of image: CGImage, scale: CGFloat, margin: Int = 0, tolerance: Int = 14) -> CGRect? {
        let w = image.width, h = image.height
        guard w > 2, h > 2, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                               space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        // Rows from the top of the image (the bitmap's first row is its top).
        func color(_ x: Int, _ y: Int) -> (Int, Int, Int, Int) {
            let i = (y * w + x) * 4
            return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]), Int(px[i + 3]))
        }
        func same(_ a: (Int, Int, Int, Int), _ b: (Int, Int, Int, Int)) -> Bool {
            if a.3 < 8 && b.3 < 8 { return true }  // both transparent
            let t = tolerance
            return abs(a.0 - b.0) <= t && abs(a.1 - b.1) <= t && abs(a.2 - b.2) <= t && abs(a.3 - b.3) <= t
        }
        func rowPlain(_ y: Int, _ ref: (Int, Int, Int, Int), _ x0: Int, _ x1: Int) -> Bool {
            var x = x0
            while x < x1 { if !same(color(x, y), ref) { return false }; x += 1 }
            return true
        }
        func columnPlain(_ x: Int, _ ref: (Int, Int, Int, Int), _ y0: Int, _ y1: Int) -> Bool {
            var y = y0
            while y < y1 { if !same(color(x, y), ref) { return false }; y += 1 }
            return true
        }
        // Later rounds only trim the screenshot's own border colors (its corners), so a solid block of content
        // (a button, a dark panel) is never taken for a border.
        let corners = [color(0, 0), color(w - 1, 0), color(0, h - 1), color(w - 1, h - 1)]
        func border(_ ref: (Int, Int, Int, Int), _ round: Int) -> Bool { round == 0 || corners.contains { same($0, ref) } }
        var top = 0, bottom = h, left = 0, right = w
        for round in 0..<32 {
            let before = (top, bottom, left, right)
            let topRef = color(left, top), bottomRef = color(left, bottom - 1)
            if border(topRef, round) { while top < bottom - 1, rowPlain(top, topRef, left, right) { top += 1 } }
            if border(bottomRef, round) { while bottom - 1 > top, rowPlain(bottom - 1, bottomRef, left, right) { bottom -= 1 } }
            let leftRef = color(left, top), rightRef = color(right - 1, top)
            if border(leftRef, round) { while left < right - 1, columnPlain(left, leftRef, top, bottom) { left += 1 } }
            if border(rightRef, round) { while right - 1 > left, columnPlain(right - 1, rightRef, top, bottom) { right -= 1 } }
            if before == (top, bottom, left, right) || right - left < 4 || bottom - top < 4 { break }
        }
        guard top > 0 || left > 0 || bottom < h || right < w, right - left >= 4, bottom - top >= 4 else { return nil }
        // Some of the border stays around the content (never past the screenshot).
        top = max(top - margin, 0); left = max(left - margin, 0)
        bottom = min(bottom + margin, h); right = min(right + margin, w)
        guard top > 0 || left > 0 || bottom < h || right < w else { return nil }
        return CGRect(x: CGFloat(left) / scale, y: CGFloat(top) / scale, width: CGFloat(right - left) / scale, height: CGFloat(bottom - top) / scale)
    }

    /// The fill color for `image`, nil = transparent.
    func fillColor(for image: CGImage) -> CGColor? { fill.color(for: image) }

    /// Final size in pixels (Image size).
    var outputPixels: CGSize {
        let w = rect.width * pixelScale * outputScaleX, h = rect.height * pixelScale * outputScaleY
        // Past the limit both sides shrink alike, so the shape stays (each side capped on its own squashed it).
        let down = min(1, Self.maxPixels / max(w, 1), Self.maxPixels / max(h, 1))
        return CGSize(width: max((w * down).rounded(), 1), height: max((h * down).rounded(), 1))
    }

    /// Picks a ratio from the menu: the frame shrinks around its center to it. Custom Ratio takes the frame's
    /// current ratio.
    func apply(_ ratio: Ratio) {
        platform = nil
        if self.ratio == .customRatio, let t = typedRatio, t.width > 0, t.height > 0 { lastCustomRatio = t }
        typedRatio = nil
        if ratio == .customRatio {
            // The one typed before, else the frame's current ratio.
            if let last = lastCustomRatio {
                typedRatio = last
            } else {
                let w = Int((rect.width * pixelScale).rounded()), h = Int((rect.height * pixelScale).rounded()), g = max(Self.gcd(w, h), 1)
                typedRatio = CGSize(width: w / g, height: h / g)
            }
        }
        self.ratio = ratio
        fitRatio(keepWidth: nil)
    }

    /// Complete terms → the preset they match, else Custom Ratio.
    private func resolve(_ t: CGSize) {
        let value = t.width / t.height
        let fixed: [Ratio] = [.square, .r4x3, .r3x2, .r16x9, .r16x10, .r191x1, .r4x5, .r3x4, .r2x3, .r9x16]
        if let preset = fixed.first(where: { abs(($0.value(original: imageSize) ?? 0) - value) < 0.0005 }) {
            ratio = preset
            typedRatio = nil
        } else {
            ratio = .customRatio
            typedRatio = t
        }
    }

    /// A term of the custom ratio was typed (`width` = the first field; nil = cleared). Once both are set the ratio
    /// applies by changing the edited axis. It stays Custom (also when it equals a preset) and is remembered.
    func setRatioTerm(_ value: CGFloat?, width: Bool) {
        var t = typedRatio ?? {
            let (a, b) = ratioTerms
            return CGSize(width: CGFloat(Double(a) ?? 0), height: CGFloat(Double(b) ?? 0))
        }()
        if width { t.width = max(value ?? 0, 0) } else { t.height = max(value ?? 0, 0) }
        platform = nil
        ratio = .customRatio
        typedRatio = t
        guard t.width > 0, t.height > 0 else { return }
        lastCustomRatio = t
        fitRatio(keepWidth: !width)
    }

    /// Picks an exact size: the frame becomes exactly that many pixels of the screenshot, around the frame's middle
    /// (moved back onto the screenshot where it fits). Nothing is scaled; a screenshot smaller than that gets fill.
    func apply(_ size: PlatformSize) {
        platform = size
        ratio = .customRatio
        typedRatio = CGSize(width: size.width, height: size.height)
        let w = CGFloat(size.width) / pixelScale, h = CGFloat(size.height) / pixelScale
        var r = CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
        func settle(_ v: CGFloat, _ length: CGFloat, _ room: CGFloat) -> CGFloat {
            length <= room ? min(max(v, 0), room - length) : (room - length) / 2
        }
        r.origin.x = settle(r.minX, w, imageSize.width)
        r.origin.y = settle(r.minY, h, imageSize.height)
        rect = r
        clamp()
    }

    /// The frame is the exact size picked (to the pixel).
    private var matchesPlatform: Bool {
        guard let p = platform else { return false }
        return Int((rect.width * pixelScale).rounded()) == p.width && Int((rect.height * pixelScale).rounded()) == p.height
    }

    /// Typed in the frame fields (pixels): the frame's position or size. With a fixed shape the other side follows.
    func setFrame(x: CGFloat? = nil, y: CGFloat? = nil, width: CGFloat? = nil, height: CGFloat? = nil) {
        var r = rect
        if let x { r.origin.x = x / pixelScale }
        if let y { r.origin.y = y / pixelScale }
        if let width, width > 0 {
            r.size.width = width / pixelScale
            if let ratio = ratioValue { r.size.height = r.width / ratio }
        }
        if let height, height > 0 {
            r.size.height = height / pixelScale
            if let ratio = ratioValue { r.size.width = r.height * ratio }
        }
        rect = r
        clamp()
    }

    /// Resize: the size as a factor of the current one, both sides alike.
    func setScale(_ factor: CGFloat) {
        guard factor > 0 else { return }
        lockOutputRatio = true
        outputScaleX = factor
        outputScaleY = factor
    }

    /// Resize › Fit within: no wider (or taller) than `limit` pixels; smaller images keep their size.
    func fit(within limit: CGFloat, width: Bool) {
        let side = (width ? rect.width : rect.height) * pixelScale
        guard limit > 0, side > 0 else { return }
        setScale(min(1, limit / side))
    }

    /// Crop: the result's size, the room from Add Canvas included.
    var croppedPixels: CGSize {
        let o = outputPixels
        return CGSize(width: o.width + padding.left + padding.right, height: o.height + padding.top + padding.bottom)
    }

    /// Resize: nothing would change.
    var resizeIsIdentity: Bool {
        outputPixels == CGSize(width: (rect.width * pixelScale).rounded(), height: (rect.height * pixelScale).rounded())
    }

    /// Resize: the whole image at the new size (smooth or sharp). Resize never adds room; that's Crop's Add Canvas.
    func renderResized(_ image: CGImage) -> CGImage? {
        let out = outputPixels
        let w = Int(out.width), h = Int(out.height)
        guard w > 0, h > 0, let ctx = ImageProcessing.context(width: w, height: h, colorSpace: image.colorSpace) else { return nil }
        // Enhance shows a smooth version until the enhanced one is ready.
        ctx.interpolationQuality = resampling == .sharp ? .none : .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// Makes the frame match `ratioValue`: changes the height (keepWidth true), the width (false), or shrinks
    /// around the center (nil).
    private func fitRatio(keepWidth: Bool?) {
        guard let r = ratioValue else { return }
        var size = rect.size
        switch keepWidth {
        case true?: size.height = size.width / r
        case false?: size.width = size.height * r
        case nil: if size.width / size.height > r { size.width = size.height * r } else { size.height = size.width / r }
        }
        let center = keepWidth == nil ? CGPoint(x: rect.midX, y: rect.midY) : nil
        rect.size = size
        if let center { rect.origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2) }
        clamp()
    }

    /// Sets the Image size field for one axis (pixels or percent); a locked ratio scales the other along.
    func setOutput(_ value: CGFloat, width: Bool) {
        let base = width ? rect.width * pixelScale : rect.height * pixelScale
        let scale = outputInPercent ? value / 100 : value / max(base, 1)
        guard scale > 0 else { return }
        let factor = scale / (width ? outputScaleX : outputScaleY)
        if lockOutputRatio { outputScaleX *= factor; outputScaleY *= factor }
        else if width { outputScaleX = scale } else { outputScaleY = scale }
    }

    func clamp() {
        rect = rect.standardized
        defer {
            // Whole pixels: on a Retina screenshot a point is two of them, so every pixel can be reached (and the lens
            // shows the frame on a pixel's edge, not in its middle).
            let s = pixelScale
            let minX = (rect.minX * s).rounded() / s, minY = (rect.minY * s).rounded() / s
            let maxX = (rect.maxX * s).rounded() / s, maxY = (rect.maxY * s).rounded() / s
            rect = CGRect(x: minX, y: minY, width: max(maxX - minX, 1 / s), height: max(maxY - minY, 1 / s))
            if platform != nil, !matchesPlatform { platform = nil }
        }
        if ratioValue != nil {
            // Keep the ratio: shrink (or grow to the minimum) both sides by the same factor.
            let down = min(1, maxCrop / rect.width, maxCrop / rect.height)
            let up = max(1, 8 / rect.width, 8 / rect.height)
            let f = down < 1 ? down : up
            rect.size = CGSize(width: rect.width * f, height: rect.height * f)
        }
        rect.size.width = min(max(rect.width, 8), maxCrop)
        rect.size.height = min(max(rect.height, 8), maxCrop)
    }

    /// Renders the crop of `image` (pixels), with Add Canvas's room around it; whatever the frame covers past the
    /// screenshot, and the added room, is the fill.
    func render(_ image: CGImage, scale: CGFloat) -> CGImage? {
        let out = outputPixels, total = croppedPixels
        let w = Int(out.width), h = Int(out.height)
        guard total.width <= Self.maxPixels, total.height <= Self.maxPixels,
              let ctx = ImageProcessing.context(width: Int(total.width), height: Int(total.height), colorSpace: image.colorSpace) else { return nil }
        ctx.interpolationQuality = .high
        if let color = fillColor(for: image) { ctx.setFillColor(color); ctx.fill(CGRect(origin: .zero, size: total)) }
        // The kept area sits inside the room (bottom-up: the bottom padding is its y), and nothing of the screenshot
        // shows in the room.
        ctx.translateBy(x: padding.left, y: padding.bottom)
        ctx.clip(to: CGRect(x: 0, y: 0, width: w, height: h))
        // Crop points → output pixels. CGContext is bottom-up; the crop rect is top-down.
        let sx = CGFloat(w) / rect.width, sy = CGFloat(h) / rect.height
        let drawn = CGRect(x: -rect.minX * sx, y: CGFloat(h) - (imageSize.height - rect.minY) * sy,
                           width: imageSize.width * sx, height: imageSize.height * sy)
        ctx.draw(image, in: drawn)
        return ctx.makeImage()
    }
}

/// Behind the scroll view while cropping: the fill (or the transparency grid) across the whole view, dimmed outside
/// the frame. It stays fixed to the screen, so scrolling and zooming only repaint one view-sized layer, and the fill
/// reaches as far as one can zoom out.
final class CropBackdropView: NSView {
    static let dim = NSColor.black.withAlphaComponent(0.55).cgColor
    let state: CropState
    weak var canvas: NSView?
    /// nil = transparent (the grid).
    var fill: CGColor? { didSet { needsDisplay = true } }

    init(state: CropState, canvas: NSView) {
        self.state = state
        self.canvas = canvas
        super.init(frame: .zero)
        wantsLayer = true
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func observe() {
        withObservationTracking { _ = state.rect; _ = state.padding } onChange: { [weak self] in
            DispatchQueue.main.async { self?.needsDisplay = true; self?.observe() }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let canvas else { return }
        if let fill {
            ctx.setFillColor(fill)
            ctx.fill(dirtyRect)
        } else {
            // The editor's grid (10pt cells on screen), anchored to this view, not to the canvas.
            Glint.BackgroundStyle.drawChecker(in: bounds, cell: 10, ctx: ctx)
        }
        let dim = CGMutablePath()
        dim.addRect(bounds)
        dim.addRect(convert(state.canvasRect, from: canvas))
        ctx.addPath(dim)
        ctx.setFillColor(Self.dim)
        ctx.fillPath(using: .evenOdd)
    }
}

/// Overlay on the canvas while cropping: dims the screenshot outside the crop, draws the frame, thirds and handles.
/// It covers the whole room around the screenshot, so the handles can be grabbed anywhere.
final class CropOverlayView: NSView {
    let state: CropState
    var magnification: () -> CGFloat = { 1 }
    /// The frame moved or was resized (`dragging`: the mouse is still down).
    var onRectChange: ((_ dragging: Bool) -> Void)?
    /// A handle is being dragged: the point it sets and the pointer, both in screenshot points; nil = it ended.
    var onHandleDrag: ((_ anchor: CGPoint, _ pointer: CGPoint) -> Void)?
    var onHandleDragEnd: (() -> Void)?
    private enum Drag { case none, move(start: CGPoint, original: CGRect), edge(Set<Character>) }
    private var drag: Drag = .none
    /// What fills Add Canvas's room (nil = transparent: the checkerboard).
    var fill: CGColor? { didSet { needsDisplay = true } }

    /// The thirds grid in the crop frame: Settings › Annotate › Crop.
    enum Grid: String, CaseIterable, Identifiable {
        case off, dragging, always
        var id: String { rawValue }
        var title: String { self == .off ? "Off" : self == .dragging ? "While dragging" : "Always" }
    }

    init(state: CropState) {
        self.state = state
        super.init(frame: .zero)
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    private func observe() {
        withObservationTracking { _ = state.rect; _ = state.isDragging; _ = state.straighten; _ = state.padding } onChange: { [weak self] in
            DispatchQueue.main.async { self?.needsDisplay = true; self?.window?.invalidateCursorRects(for: self!); self?.observe() }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let m = magnification(), r = state.rect, canvasRect = state.canvasRect
        // Outside the screenshot the backdrop dims; here only the screenshot's part outside the result.
        ctx.saveGState()
        ctx.clip(to: CGRect(origin: .zero, size: state.imageSize))
        let dim = CGMutablePath()
        dim.addRect(bounds)
        dim.addRect(canvasRect)
        ctx.addPath(dim)
        ctx.setFillColor(CropBackdropView.dim)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // Add Canvas: the room around the frame shows what fills it, over the screenshot too, with a fine outline.
        if canvasRect != r {
            ctx.saveGState()
            let ring = CGMutablePath()
            ring.addRect(canvasRect)
            ring.addRect(r)
            ctx.addPath(ring)
            ctx.clip(using: .evenOdd)
            if let fill {
                ctx.setFillColor(fill)
                ctx.fill(canvasRect)
            } else {
                Glint.BackgroundStyle.drawChecker(in: canvasRect, cell: 10 / m, ctx: ctx)
            }
            ctx.restoreGState()
            Self.strokeOnAnything(ctx, width: 1 / m, alpha: 0.6) { $0.addRect(canvasRect) }
        }

        // Lines in two tones (white over a soft dark edge), so they show on white and on black screenshots alike.
        Self.strokeOnAnything(ctx, width: 1 / m, alpha: 0.9) { $0.addRect(r) }
        // The grid: thirds (Always, or While dragging); while straightened a finer one to line things up against.
        let grid = Defaults[Prefs.cropGrid]
        let dragging = state.isDragging && NSEvent.pressedMouseButtons & 1 != 0
        let straightening = state.straighten != 0 && grid != .off
        if straightening || grid == .always || (grid == .dragging && dragging) {
            let n = straightening ? 9 : 3
            Self.strokeOnAnything(ctx, width: 1 / m, alpha: straightening ? 0.45 : 0.6) { ctx in
                for i in 1..<n {
                    let x = r.minX + r.width * CGFloat(i) / CGFloat(n), y = r.minY + r.height * CGFloat(i) / CGFloat(n)
                    ctx.move(to: CGPoint(x: x, y: r.minY)); ctx.addLine(to: CGPoint(x: x, y: r.maxY))
                    ctx.move(to: CGPoint(x: r.minX, y: y)); ctx.addLine(to: CGPoint(x: r.maxX, y: y))
                }
            }
        }

        // Corner brackets and edge bars, also with a dark edge.
        let L = 18 / m, o = 2 / m, B = 10 / m
        func handles(_ ctx: CGContext) {
            for (cx, cy, sx, sy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
                ctx.move(to: CGPoint(x: cx - o * sx, y: cy + L * sy)); ctx.addLine(to: CGPoint(x: cx - o * sx, y: cy - o * sy))
                ctx.addLine(to: CGPoint(x: cx + L * sx, y: cy - o * sy))
            }
            ctx.move(to: CGPoint(x: r.midX - B, y: r.minY - o)); ctx.addLine(to: CGPoint(x: r.midX + B, y: r.minY - o))
            ctx.move(to: CGPoint(x: r.midX - B, y: r.maxY + o)); ctx.addLine(to: CGPoint(x: r.midX + B, y: r.maxY + o))
            ctx.move(to: CGPoint(x: r.minX - o, y: r.midY - B)); ctx.addLine(to: CGPoint(x: r.minX - o, y: r.midY + B))
            ctx.move(to: CGPoint(x: r.maxX + o, y: r.midY - B)); ctx.addLine(to: CGPoint(x: r.maxX + o, y: r.midY + B))
        }
        ctx.setLineCap(.square)
        Self.strokeOnAnything(ctx, width: 4 / m, alpha: 1, edge: 1.5 / m, build: handles)
    }

    /// Strokes the path `build` adds twice: a dark line a little wider underneath, then the white one, so it reads on
    /// light and dark pixels alike (a white grid vanished on white screenshots).
    private static func strokeOnAnything(_ ctx: CGContext, width: CGFloat, alpha: CGFloat, edge: CGFloat? = nil,
                                         build: (CGContext) -> Void) {
        ctx.saveGState()
        build(ctx)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.35 * alpha).cgColor)
        ctx.setLineWidth(width + 2 * (edge ?? width))
        ctx.strokePath()
        build(ctx)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(alpha).cgColor)
        ctx.setLineWidth(width)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Which edges a point grabs: "l", "r", "t", "b" combinations; empty = inside (move).
    private func edges(at p: CGPoint) -> Set<Character>? {
        let r = state.rect, tol = 9 / magnification()
        var e = Set<Character>()
        if abs(p.x - r.minX) < tol { e.insert("l") } else if abs(p.x - r.maxX) < tol { e.insert("r") }
        if abs(p.y - r.minY) < tol { e.insert("t") } else if abs(p.y - r.maxY) < tol { e.insert("b") }
        let inX = p.x > r.minX - tol && p.x < r.maxX + tol, inY = p.y > r.minY - tol && p.y < r.maxY + tol
        guard inX && inY else { return nil }
        return e
    }

    override func resetCursorRects() {
        let r = state.rect, t = 9 / magnification()
        guard r.width.isFinite, r.height.isFinite, t.isFinite else { return }
        // AppKit throws on empty or negative cursor rects (a tiny crop frame at a low zoom makes them).
        func add(_ rect: CGRect, _ cursor: NSCursor) {
            guard rect.width > 0, rect.height > 0 else { return }
            addCursorRect(rect, cursor: cursor)
        }
        add(r.insetBy(dx: t, dy: t), .openHand)
        // Edges: two-way arrows; corners: diagonal arrows toward the middle and outward.
        let edges: [(CGRect, NSCursor.FrameResizePosition)] = [
            (CGRect(x: r.minX - t, y: r.minY + t, width: t * 2, height: r.height - t * 2), .left),
            (CGRect(x: r.maxX - t, y: r.minY + t, width: t * 2, height: r.height - t * 2), .right),
            (CGRect(x: r.minX + t, y: r.minY - t, width: r.width - t * 2, height: t * 2), .top),
            (CGRect(x: r.minX + t, y: r.maxY - t, width: r.width - t * 2, height: t * 2), .bottom),
            (CGRect(x: r.minX - t, y: r.minY - t, width: t * 2, height: t * 2), .topLeft),
            (CGRect(x: r.maxX - t, y: r.minY - t, width: t * 2, height: t * 2), .topRight),
            (CGRect(x: r.minX - t, y: r.maxY - t, width: t * 2, height: t * 2), .bottomLeft),
            (CGRect(x: r.maxX - t, y: r.maxY - t, width: t * 2, height: t * 2), .bottomRight),
        ]
        for (rect, position) in edges {
            add(rect, NSCursor.frameResize(position: position, directions: .all))
        }
    }

    override func mouseDown(with event: NSEvent) {
        // A click in the workspace ends editing in the toolbar fields, which applies what was typed (like Return).
        if let canvas = superview, window?.firstResponder !== canvas { window?.makeFirstResponder(canvas) }
        let p = pixelRounded(convert(event.locationInWindow, from: nil))
        state.isDragging = false
        guard let e = edges(at: p) else { drag = .none; return }
        drag = e.isEmpty ? .move(start: p, original: state.rect) : .edge(e)
        if e.isEmpty { NSCursor.closedHand.set() } else { reportHandle(e, pointer: p) }
    }

    override func mouseDragged(with event: NSEvent) {
        if case .none = drag { return }
        var p = convert(event.locationInWindow, from: nil)
        // Dragging past the visible area scrolls it (the room grows as the frame goes); only then, as autoscroll
        // otherwise nudged the view on every drag.
        if !visibleRect.contains(p) { autoscroll(with: event) }
        p = pixelRounded(p)
        state.isDragging = true
        let snap = state.snapToEdges && !event.modifierFlags.contains(.command)
        let size = state.imageSize, threshold = 8 / magnification()
        // Soft snapping: within the threshold of one of the screenshot's edges a frame edge sits on it; dragging on
        // pulls it free again (no hard stop).
        func nearest(_ v: CGFloat, _ limit: CGFloat) -> CGFloat? {
            guard snap else { return nil }
            let d = [0 - v, limit - v].min { abs($0) < abs($1) }!
            return abs(d) < threshold ? d : nil
        }
        var r = state.rect
        switch drag {
        case .none: return
        case .move(let start, let original):
            r = original.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
            // Either side of the frame may snap; the closer one wins.
            let dx = [nearest(r.minX, size.width), nearest(r.maxX, size.width)].compactMap { $0 }.min { abs($0) < abs($1) }
            let dy = [nearest(r.minY, size.height), nearest(r.maxY, size.height)].compactMap { $0 }.min { abs($0) < abs($1) }
            r.origin.x += dx ?? 0
            r.origin.y += dy ?? 0
        case .edge(let e):
            let x = p.x + (nearest(p.x, size.width) ?? 0), y = p.y + (nearest(p.y, size.height) ?? 0)
            if e.contains("l") { r.size.width = r.maxX - x; r.origin.x = x }
            if e.contains("r") { r.size.width = x - r.minX }
            if e.contains("t") { r.size.height = r.maxY - y; r.origin.y = y }
            if e.contains("b") { r.size.height = y - r.minY }
            r = r.standardized
            if let ratio = state.ratioValue {
                // Keep the ratio: width leads for side/corner drags, height for top/bottom only.
                if e.contains("l") || e.contains("r") { let h = r.width / ratio; if e.contains("t") { r.origin.y = r.maxY - h }; r.size.height = h }
                else { let w = r.height * ratio; r.size.width = w }
            }
        }
        state.rect = r
        state.clamp()
        onRectChange?(true)
        if case .edge(let e) = drag { reportHandle(e, pointer: p) }
    }

    /// To the screenshot's pixel grid (two per point on Retina), so the frame can sit on any pixel's edge.
    private func pixelRounded(_ p: CGPoint) -> CGPoint {
        let s = state.pixelScale
        return CGPoint(x: (p.x * s).rounded() / s, y: (p.y * s).rounded() / s)
    }

    /// A corner is the point it sets; an edge the spot on it nearest the pointer.
    private func reportHandle(_ e: Set<Character>, pointer: CGPoint) {
        let r = state.rect
        let x = e.contains("l") ? r.minX : (e.contains("r") ? r.maxX : min(max(pointer.x, r.minX), r.maxX))
        let y = e.contains("t") ? r.minY : (e.contains("b") ? r.maxY : min(max(pointer.y, r.minY), r.maxY))
        onHandleDrag?(CGPoint(x: x, y: y), pointer)
    }

    override func mouseUp(with event: NSEvent) {
        let dragged: Bool = { if case .none = drag { false } else { true } }()
        drag = .none
        state.isDragging = false
        window?.invalidateCursorRects(for: self)
        onHandleDragEnd?()
        if dragged { onRectChange?(false) }
    }
}

/// The zoom lens while a crop handle is dragged: the pixels around the point the handle sets, 8× and unsmoothed, with
/// the frame on top and the point's position in pixels.
final class CropLensView: NSView {
    static let side: CGFloat = 148
    private static let zoom: CGFloat = 8
    private static let labelFont: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium), .foregroundColor: NSColor.white]

    private let state: CropState
    /// The flattened screenshot, in pixels.
    var image: CGImage?
    var anchor: CGPoint = .zero { didSet { needsDisplay = true } }

    init(state: CropState) {
        self.state = state
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        alphaValue = 0
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.5
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 14, cornerHeight: 14, transform: nil)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let outline = CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 14, cornerHeight: 14, transform: nil)
        let zoom = Self.zoom, scale = state.pixelScale
        // The lens's top-left corner in pixels (the anchor stays in its middle).
        let origin = CGPoint(x: anchor.x * scale - bounds.width / 2 / zoom, y: anchor.y * scale - bounds.height / 2 / zoom)
        func lens(_ px: CGPoint) -> CGPoint { CGPoint(x: (px.x - origin.x) * zoom, y: (px.y - origin.y) * zoom) }

        ctx.saveGState()
        ctx.addPath(outline)
        ctx.clip()
        // Past the screenshot: what the crop would fill it with.
        if let image, let fill = state.fillColor(for: image) {
            ctx.setFillColor(fill)
            ctx.fill(bounds)
        } else {
            Glint.BackgroundStyle.drawChecker(in: bounds, cell: Self.zoom, ctx: ctx)
        }
        if let image {
            let wanted = CGRect(x: floor(origin.x), y: floor(origin.y), width: ceil(bounds.width / zoom) + 1, height: ceil(bounds.height / zoom) + 1)
            let shown = wanted.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            if !shown.isEmpty, let piece = image.cropping(to: shown) {
                let at = lens(shown.origin)
                NSImage(cgImage: piece, size: .zero).draw(in: CGRect(x: at.x, y: at.y, width: shown.width * zoom, height: shown.height * zoom),
                                                          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                                                          hints: [.interpolation: NSImageInterpolation.none.rawValue])
            }
        }
        // What the crop cuts off is dimmed, and the frame on top.
        let r = state.rect
        let a = lens(CGPoint(x: r.minX * scale, y: r.minY * scale)), b = lens(CGPoint(x: r.maxX * scale, y: r.maxY * scale))
        let frame = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        let dim = CGMutablePath()
        dim.addRect(bounds)
        dim.addRect(frame)
        ctx.addPath(dim)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(frame)
        // Where the point is.
        let text = "\(Int((anchor.x * scale).rounded())), \(Int((anchor.y * scale).rounded()))" as NSString
        let size = text.size(withAttributes: Self.labelFont)
        let pill = CGRect(x: bounds.midX - size.width / 2 - 6, y: bounds.maxY - size.height - 10, width: size.width + 12, height: size.height + 3)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil))
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.7).cgColor)
        ctx.fillPath()
        text.draw(at: CGPoint(x: pill.minX + 6, y: pill.minY + 1.5), withAttributes: Self.labelFont)
        ctx.restoreGState()

        ctx.addPath(outline)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokePath()
    }
}
