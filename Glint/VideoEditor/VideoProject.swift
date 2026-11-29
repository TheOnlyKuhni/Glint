import AppKit
import AVFoundation
import CoreImage

/// A piece of the source video that stays in (source seconds). Trimming and the scissors edit these.
struct VideoClip: Equatable, Identifiable, Codable {
    var id = UUID()
    var start: Double
    var end: Double
    /// The Filters section's look for this segment (nil = none). Splitting a segment gives both parts its filter.
    var filter: ImageFilter?
    nonisolated var duration: Double { end - start }
}

/// A zoom on the output timeline (seconds): it eases in, holds `scale` around `center` (0…1, top-left origin) and
/// eases out again before `end`. `follow` (Studio Mode recordings): it looks where the cursor is instead.
nonisolated struct VideoZoom: Equatable, Identifiable, Codable {
    var id = UUID()
    var start: Double
    var end: Double
    var scale: Double = 1.5
    var center = CGPoint(x: 0.5, y: 0.5)
    var follow = false
}

nonisolated extension VideoZoom {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: c.value(.id, or: UUID()), start: try c.decode(Double.self, forKey: .start), end: try c.decode(Double.self, forKey: .end),
                  scale: c.value(.scale, or: 1.5), center: c.value(.center, or: CGPoint(x: 0.5, y: 0.5)), follow: c.value(.follow, or: false))
    }
}

/// A camera action (Studio Mode): a stretch of the output timeline (seconds) where the camera goes full size, is
/// resized (its own size, shape and corner) or hidden. Outside camera actions the Camera section's settings (the
/// defaults) apply; the camera blends into an action and back out of it. Clicking the camera while recording makes
/// full-size ones.
nonisolated struct CameraLayout: Equatable, Identifiable, Codable {
    enum Kind: String, Codable, CaseIterable {
        case full, bubble, split, hidden
        var title: String {
            switch self {
            case .full: "Full Size"
            case .bubble: "Resize"
            case .split: "Split"
            case .hidden: "Hidden"
            }
        }
        /// For the inspector's four buttons ("Full Size" doesn't fit there).
        var shortTitle: String { self == .full ? "Full" : title }
    }

    var id = UUID()
    var start: Double
    var end: Double
    var kind: Kind = .full
    /// The resized camera's look (`kind == .bubble`), like the Camera section's.
    var size: Double = 1
    var shape = 0
    var position: OverlayCorner = .bottomRight
    /// Split screen's side, size and how the screen fits (`kind == .split`).
    var split = CameraSplit()

    static let shapeTitles = ["Circle", "Square", "Rectangle", "Vertical"]
    var title: String { kind.title }
}

nonisolated extension CameraLayout {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = CameraLayout(start: 0, end: 0)
        self.init(id: c.value(.id, or: UUID()), start: try c.decode(Double.self, forKey: .start), end: try c.decode(Double.self, forKey: .end),
                  kind: c.value(.kind, or: d.kind), size: c.value(.size, or: d.size), shape: c.value(.shape, or: d.shape),
                  position: c.value(.position, or: d.position), split: c.value(.split, or: d.split))
    }
}

/// The Background section: the screenshot editor's Background tool around the video, with the same settings and
/// look (`VideoBackdrop` draws it with the screenshot editor's code, scaled to the video).
nonisolated struct VideoBackground: Equatable, Codable {
    var fill: BackgroundStyle.Fill = .gradient(0)
    /// The screenshot editor's slider values (0…1); see `BackgroundStyle`.
    var padding: Double = 0
    var shadow: Double = 0
    var corners: Double = 0
    var ratio: BackgroundStyle.Ratio = .auto
    var inset: Double = 0
    var autoBalance = false
    /// 0.5…1.5 (nil = 1), and none, light, medium or strong blur of an image backdrop (nil = none).
    var brightness: Double?
    var blur: Int?
    /// 0…8, row-major 3×3; 4 is centered.
    var alignment = 4

    var isVisible: Bool { padding > 0 || ratio != .auto || inset > 0 }
}

nonisolated extension VideoBackground {
    /// Saves from before inset, auto-balance, brightness, blur and alignment take their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = VideoBackground()
        self.init(fill: c.value(.fill, or: d.fill), padding: c.value(.padding, or: d.padding), shadow: c.value(.shadow, or: d.shadow),
                  corners: c.value(.corners, or: d.corners), ratio: c.value(.ratio, or: d.ratio), inset: c.value(.inset, or: d.inset),
                  autoBalance: c.value(.autoBalance, or: d.autoBalance), brightness: c.value(.brightness, or: nil),
                  blur: c.value(.blur, or: nil), alignment: c.value(.alignment, or: d.alignment))
    }
}

/// Background presets are shared with the screenshot editor; every setting carries over.
extension VideoBackground {
    init(preset: BackgroundStyle) {
        self.init(fill: preset.fill, padding: Double(preset.padding), shadow: Double(preset.shadow), corners: Double(preset.corners),
                  ratio: preset.ratio, inset: Double(preset.inset), autoBalance: preset.autoBalance,
                  brightness: preset.brightness.map(Double.init), blur: preset.blur, alignment: preset.alignment)
    }

    var preset: BackgroundStyle {
        var style = BackgroundStyle(fill: fill)
        style.padding = CGFloat(padding)
        style.shadow = CGFloat(shadow)
        style.corners = CGFloat(corners)
        style.ratio = ratio
        style.inset = CGFloat(inset)
        style.autoBalance = autoBalance
        style.brightness = brightness.map { CGFloat($0) }
        style.blur = blur
        style.alignment = alignment
        return style
    }
}

/// Where the video and its backdrop go: the screenshot editor's layout for a screenshot whose shorter side is
/// `referenceShortSide` points (so padding, inset and corners look the same on any video), scaled to fit the video's
/// own pixel size (Auto) or that size widened to the ratio.
struct VideoBackdrop {
    static let referenceShortSide: CGFloat = 1200
    /// The output size (even pixels), and the video's place in it (y-up pixels).
    let size: CGSize
    let video: CGRect
    /// Pixels per layout point, the layout's screenshot size and where it sits (y-down points).
    let unit: CGFloat
    let imageSize: CGSize
    let imageOrigin: CGPoint
    let style: BackgroundStyle?

    init(video: CGSize, background: VideoBackground) {
        guard background.isVisible, video.width > 0, video.height > 0 else {
            size = video; self.video = CGRect(origin: .zero, size: video); unit = 1; imageSize = video; imageOrigin = .zero; style = nil
            return
        }
        let style = background.preset
        let k = min(video.width, video.height) / Self.referenceShortSide
        let image = CGSize(width: video.width / k, height: video.height / k)
        let layout = style.layout(for: image)
        var target = video
        if let r = style.ratio.value {
            if target.width / target.height < r { target.width = target.height * r } else { target.height = target.width / r }
        }
        let u = min(target.width / layout.canvasSize.width, target.height / layout.canvasSize.height)
        // Even pixel sizes keep H.264 happy.
        let size = CGSize(width: max((layout.canvasSize.width * u / 2).rounded() * 2, 2), height: max((layout.canvasSize.height * u / 2).rounded() * 2, 2))
        let w = image.width * u, h = image.height * u
        self.size = size
        self.video = CGRect(x: layout.imageOrigin.x * u, y: size.height - layout.imageOrigin.y * u - h, width: w, height: h)
        unit = u
        imageSize = image
        imageOrigin = layout.imageOrigin
        self.style = style
    }

    /// Layout points (y-down, the screenshot's top-left at 0,0) → output pixels (y-up), times `scale`.
    func transform(scale: CGFloat = 1) -> CGAffineTransform {
        CGAffineTransform(translationX: 0, y: size.height * scale).scaledBy(x: unit * scale, y: -unit * scale)
            .translatedBy(x: imageOrigin.x, y: imageOrigin.y)
    }

    /// The backdrop with everything the screenshot editor draws around the screenshot (fill, brightness, blur,
    /// shadow, auto-balance, inset), at `scale` times the output size. `frame` gives the edge color.
    func drawBackdrop(frame: CGImage?, scale: CGFloat = 1) -> CGImage? {
        guard let style else { return nil }
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.concatenate(transform(scale: scale))
        let base = frame ?? Self.gray
        style.drawBackdrop(imageSize: imageSize, baseImage: base, ctx: ctx, deviceScale: unit * scale)
        return ctx.makeImage()
    }

    /// The card's outer shape (output pixels, y-up), which clips the video like the screenshot editor's.
    var cardShape: CGPath? {
        guard let style else { return nil }
        let ins = style.insetPoints
        let path = BackgroundStyle.cornerPath(CGRect(origin: .zero, size: imageSize).insetBy(dx: -ins, dy: -ins), radii: style.cornerRadii(imageSize: imageSize))
        var t = transform()
        return path.copy(using: &t)
    }

    /// The largest corner radius in output pixels (split screen's cards use it).
    var cornerRadius: CGFloat { (style?.cornerRadii(imageSize: imageSize).max() ?? 0) * unit }

    private static let gray: CGImage = {
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        return ctx.makeImage()!
    }()
}

enum ZoomAnimation: String, Codable { case smooth, dynamic }

/// Every setting of an edit in one value. Undo/redo snapshot this whole value, so any setting added here later is
/// undoable automatically, and a change touching several things at once ("Apply to All") is one step.
struct VideoEdit: Equatable, Codable {
    var clips: [VideoClip] = []
    var zooms: [VideoZoom] = []
    var background = VideoBackground()
    var zoomAnimation: ZoomAnimation = .smooth
    /// Off, Low, Medium, High.
    var motionBlur = 2
    /// 0…2 (100% in the middle of the slider).
    var volume: Double = 1
    /// "Include audio": off plays and exports the video silent.
    var includeAudio = true
    /// Studio Mode recordings: how the cursor, keystrokes and camera are drawn.
    var cursor = CursorSettings()
    var keystrokes = KeystrokeSettings()
    var camera = CameraSettings()
    var cameraLayouts: [CameraLayout] = []
    /// Studio Mode: actions removed on the timeline (`StudioEvent.id`); their click effects and keystrokes don't show.
    var removedEvents: [String] = []
    /// Captions (source time), how they look, and whether they show.
    var captions: [Caption] = []
    var captionStyle = CaptionStyle()
    var showCaptions = true
    /// What the segments' filters cover: the video, or the whole frame with the background.
    var filterScope: ImageFilter.Scope = .content
    /// Enhance: the video's frames come from an enhanced copy (sharper, more frames per second).
    var enhance: VideoEnhance?
}

extension VideoEdit {
    /// Settings saved by older versions miss the newer fields: those take their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = VideoEdit()
        self.init(clips: c.value(.clips, or: d.clips), zooms: c.value(.zooms, or: d.zooms), background: c.value(.background, or: d.background),
                  zoomAnimation: c.value(.zoomAnimation, or: d.zoomAnimation), motionBlur: c.value(.motionBlur, or: d.motionBlur),
                  volume: c.value(.volume, or: d.volume), includeAudio: c.value(.includeAudio, or: d.includeAudio),
                  cursor: c.value(.cursor, or: d.cursor), keystrokes: c.value(.keystrokes, or: d.keystrokes), camera: c.value(.camera, or: d.camera),
                  cameraLayouts: c.value(.cameraLayouts, or: d.cameraLayouts), removedEvents: c.value(.removedEvents, or: d.removedEvents),
                  captions: c.value(.captions, or: d.captions), captionStyle: c.value(.captionStyle, or: d.captionStyle),
                  showCaptions: c.value(.showCaptions, or: d.showCaptions), filterScope: c.value(.filterScope, or: d.filterScope),
                  enhance: try? c.decodeIfPresent(VideoEnhance.self, forKey: .enhance))
    }
}

/// One editing session: the source movie and every edit, from which the preview and the export are built.
final class VideoProject: ObservableObject {
    let url: URL
    let asset: AVURLAsset
    private(set) var sourceDuration: Double = 0
    private(set) var sourceSize: CGSize = .zero
    private(set) var frameRate: Double = 30
    /// Frames per second on average (fewer than `frameRate` where the screen stood still).
    private(set) var averageFrameRate: Double = 30
    private(set) var hasAudio = false
    /// Enhance: the enhanced copy the frames come from (the sound stays the recording's), its frame rate, and the
    /// recording's own rate.
    private(set) var enhancedAsset: AVURLAsset?
    private var recordedFrameRate: (peak: Double, average: Double) = (30, 30)
    /// 0…1 while Enhance makes the enhanced copy (the editor waits), nil otherwise.
    @Published var enhanceProgress: Double?
    private var enhanceTask: Task<Void, Never>?

    @Published var edit = VideoEdit() {
        didSet {
            if edit.enhance != oldValue.enhance { syncEnhancement() }
            if edit != oldValue { changed() }
        }
    }

    /// The frames' source and rate follow the edit's Enhance (also on undo): its copy when it exists.
    private func syncEnhancement() {
        if let e = edit.enhance, !e.isEmpty {
            let file = VideoEnhancer.file(for: url, enhance: e)
            if FileManager.default.fileExists(atPath: file.path) {
                if enhancedAsset?.url != file { enhancedAsset = AVURLAsset(url: file) }
                if let rate = e.frameRate, Double(rate) > recordedFrameRate.peak {
                    frameRate = Double(rate); averageFrameRate = Double(rate)
                } else {
                    (frameRate, averageFrameRate) = recordedFrameRate
                }
                return
            }
        }
        enhancedAsset = nil
        (frameRate, averageFrameRate) = recordedFrameRate
    }

    /// Enhance: makes the enhanced copy (unless it's there from before), then the edit uses it (one undo step). The
    /// editor waits meanwhile (`enhanceProgress`); `cancel` stops it.
    func enhance(_ e: VideoEnhance) {
        guard enhanceTask == nil else { return }
        guard !e.isEmpty else { edit.enhance = nil; return }
        let file = VideoEnhancer.file(for: url, enhance: e)
        if FileManager.default.fileExists(atPath: file.path) { edit.enhance = e; return }
        enhanceProgress = 0
        let asset = self.asset, rate = recordedRate
        enhanceTask = Task { [weak self] in
            do {
                try await VideoEnhancer.run(asset: asset, enhance: e, sourceRate: rate, to: file) { p in
                    Task { @MainActor in if self?.enhanceProgress != nil { self?.enhanceProgress = p } }
                }
                guard let self else { return }
                self.enhanceTask = nil
                self.enhanceProgress = nil
                self.edit.enhance = e
            } catch {
                guard let self else { return }
                if !(error is CancellationError) { glintLog("enhance video failed: \(error)"); NSSound.beep() }
                self.enhanceTask = nil
                self.enhanceProgress = nil
            }
        }
    }

    func cancelEnhance() { enhanceTask?.cancel() }

    /// The recording's own frame rate (what Enhance starts from), and about how many frames it has.
    var recordedRate: Int {
        Int(min(recordedFrameRate.average > 65 ? recordedFrameRate.peak : min(recordedFrameRate.peak, 60), 120).rounded())
    }
    var recordedFrames: Double { sourceDuration * min(recordedFrameRate.average, Double(recordedRate)) }

    var isEnhancing: Bool { enhanceProgress != nil }
    /// A Studio Mode recording's pointer, keys and camera (nil for ordinary recordings).
    private(set) var studio: StudioRecording?
    /// Split screen's "Auto color" bars, found once per video (`autoBarsColorIfNeeded`).
    private var autoBarsColor: CGColor?
    private var findingAutoBarsColor = false
    /// Part of the preview's look: it redraws once the auto color is known.
    var knowsAutoBarsColor: Bool { autoBarsColor != nil }
    private(set) var cursorImages: [CGImage?] = []
    private(set) var cameraAsset: AVURLAsset?
    var isStudio: Bool { studio != nil }
    var hasCamera: Bool { cameraAsset != nil }
    /// The bars' auto color when some split screen uses it. Found in the background the first time: the Background
    /// tool's inset color (most common color of the outer pixel ring) of four frames, the one most of them have, so
    /// it's one steady color for the whole video. The preview redraws once it's known.
    private func autoBarsColorIfNeeded() -> CGColor? {
        let wanted = (edit.camera.splitScreen && edit.camera.split.barsAuto) || edit.cameraLayouts.contains { $0.kind == .split && $0.split.barsAuto }
        guard wanted, autoBarsColor == nil, !findingAutoBarsColor, sourceDuration > 0 else { return autoBarsColor }
        findingAutoBarsColor = true
        let asset = self.asset, duration = sourceDuration
        Task { [weak self] in
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 800, height: 800)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
            var colors: [CGColor] = []
            for f in [0.0, 0.25, 0.5, 0.75] {
                let time = CMTime(seconds: min(duration * f, max(duration - 0.05, 0)), preferredTimescale: 600)
                if let image = try? await generator.image(at: time).image { colors.append(BackgroundStyle.edgeColor(of: image)) }
            }
            guard let self else { return }
            // The color most frames share (coarse buckets, like the inset's vote); the first one on a tie.
            func key(_ c: CGColor) -> Int {
                let p = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? [1, 1, 1]
                return p.prefix(3).reduce(0) { $0 << 4 | Int(($1 * 255).rounded()) >> 4 }
            }
            let best = colors.max { a, b in
                colors.filter { key($0) == key(a) }.count < colors.filter { key($0) == key(b) }.count
            }
            self.autoBarsColor = best ?? NSColor.black.cgColor
            self.findingAutoBarsColor = false
            self.revision += 1
        }
        return nil
    }

    /// Split screen somewhere in the video: then the editor's preview is the whole canvas as rendered (the camera
    /// and the screen share the frame), not the video with layers around it.
    var usesSplitScreen: Bool {
        isStudio && hasCamera && edit.camera.show && (edit.camera.splitScreen || edit.cameraLayouts.contains { $0.kind == .split })
    }
    var clips: [VideoClip] { get { edit.clips } set { edit.clips = newValue } }
    var zooms: [VideoZoom] { get { edit.zooms } set { edit.zooms = newValue } }
    var cameraLayouts: [CameraLayout] { get { edit.cameraLayouts } set { edit.cameraLayouts = newValue } }
    var background: VideoBackground { get { edit.background } set { edit.background = newValue } }
    var zoomAnimation: ZoomAnimation { get { edit.zoomAnimation } set { edit.zoomAnimation = newValue } }
    var motionBlur: Int { get { edit.motionBlur } set { edit.motionBlur = newValue } }
    var volume: Double { get { edit.volume } set { edit.volume = newValue } }
    var includeAudio: Bool { get { edit.includeAudio } set { edit.includeAudio = newValue } }

    // Undo: snapshots of `edit`. Changes within 0.4 s (a slider drag, several fields at once) become one step.
    private var undoStack: [VideoEdit] = []
    private var redoStack: [VideoEdit] = []
    private var committed = VideoEdit()
    private var commitWork: DispatchWorkItem?
    private var restoring = false
    var canUndo: Bool { !undoStack.isEmpty || edit != committed }
    var canRedo: Bool { !redoStack.isEmpty }
    @Published private(set) var isEdited = false
    /// Bumped on every edit; the editor rebuilds the preview from it.
    @Published private(set) var revision = 0
    private var loaded = false

    init(url: URL) {
        self.url = url
        asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    }

    /// A sharp still of the edited timeline at `t` (for the zoom position picker).
    func still(at t: Double, maxSize: CGSize) async -> CGImage? {
        guard let source = locate(t)?.source else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maxSize
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        return try? await generator.image(at: CMTime(seconds: source, preferredTimescale: 600)).image
    }

    /// Loads a Studio Mode recording's data from its folder (pictures of the cursors, the camera movie).
    func attachStudio(_ studio: StudioRecording, folder: URL) {
        self.studio = studio
        cursorImages = studio.cursors.map { cursor in
            guard let source = CGImageSourceCreateWithURL(folder.appendingPathComponent(cursor.file) as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        if let camera = studio.camera, FileManager.default.fileExists(atPath: folder.appendingPathComponent(camera).path) {
            cameraAsset = AVURLAsset(url: folder.appendingPathComponent(camera), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        }
    }

    /// A Studio Mode recording opened for the first time: automatic zooms, and the cursor, keystroke and camera
    /// settings the recorder had.
    func applyStudioDefaults() {
        guard let studio else { return }
        var next = edit
        next.zooms = Defaults[Prefs.studioAutoZoom] ? StudioZooms.make(studio, duration: sourceDuration) : []
        next.cursor.ripple = studio.highlightedClicks
        next.keystrokes.show = studio.showedKeystrokes && !studio.keys.isEmpty
        next.keystrokes.filter = KeystrokeFilter.setting
        next.keystrokes.excluded = ExcludedKey.setting
        next.camera.shape = min(max(studio.cameraShape, 0), 3)
        next.camera.size = [0.65, 1, 1.3, 1.95][min(max(studio.cameraSize, 0), 3)]
        next.camera.flip = studio.cameraFlipped
        next.cameraLayouts = StudioCameraLayouts.make(studio, duration: sourceDuration, camera: next.camera)
        restoreSaved(next)
    }

    /// A saved edit reopened: its settings come back (undo starts from here).
    func restoreSaved(_ saved: VideoEdit) {
        edit = saved
        committed = saved
        isEdited = false
    }

    /// The edits are safely exported (or the user chose to drop them).
    func markExported() { isEdited = false }

    private func changed() {
        guard loaded else { return }
        isEdited = true
        revision += 1
        guard !restoring else { return }
        commitWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.commit() }
        commitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func commit() {
        commitWork?.cancel()
        commitWork = nil
        guard edit != committed else { return }
        undoStack.append(committed)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
        committed = edit
    }

    func undo() {
        commit()
        guard let previous = undoStack.popLast() else { NSSound.beep(); return }
        redoStack.append(edit)
        restore(previous)
    }

    func redo() {
        commit()
        guard let next = redoStack.popLast() else { NSSound.beep(); return }
        undoStack.append(edit)
        restore(next)
    }

    private func restore(_ state: VideoEdit) {
        restoring = true
        edit = state
        committed = state
        restoring = false
    }

    func load() async throws {
        let duration = try await asset.load(.duration).seconds
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
        let (natural, transform, rate, minFrame) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .minFrameDuration)
        let size = natural.applying(transform)
        sourceSize = CGSize(width: abs(size.width), height: abs(size.height))
        // Screen recordings have a variable frame rate (a tiny nominal rate): use the shortest frame interval.
        let fastest = minFrame.isValid && minFrame.seconds > 0 ? 1 / minFrame.seconds : 0
        frameRate = min(max(Double(rate), fastest, 10), 120)
        averageFrameRate = Double(rate)
        recordedFrameRate = (frameRate, averageFrameRate)
        hasAudio = !(try await asset.loadTracks(withMediaType: .audio)).isEmpty
        sourceDuration = duration
        clips = [VideoClip(start: 0, end: duration)]
        committed = edit
        loaded = true
        syncEnhancement()
    }

    /// The edited length (the clips one after another).
    var duration: Double { clips.reduce(0) { $0 + $1.duration } }

    /// Where each clip starts on the output timeline.
    var clipStarts: [Double] {
        var t = 0.0
        return clips.map { clip in defer { t += clip.duration }; return t }
    }

    /// The cut markers: removed stretches ("✂ 0.8s": before the first clip, between clips, after the last) and plain
    /// splits between two clips that still touch (length 0, just the scissors).
    var cuts: [(at: Double, length: Double)] {
        guard let first = clips.first, let last = clips.last else { return [] }
        var result: [(Double, Double)] = []
        if first.start > 0.05 { result.append((0, first.start)) }
        let starts = clipStarts
        for i in 1..<max(clips.count, 1) {
            let gap = clips[i].start - clips[i - 1].end
            result.append((starts[i], gap > 0.05 ? gap : 0))
        }
        if sourceDuration - last.end > 0.05 { result.append((duration, sourceDuration - last.end)) }
        return result
    }

    /// Where a moment of the recording ends up on the edited timeline; nil if it was cut out.
    func outputTime(source t: Double) -> Double? {
        let starts = clipStarts
        for (i, clip) in clips.enumerated() where t >= clip.start - 0.0001 && t <= clip.end + 0.0001 {
            return starts[i] + min(max(t - clip.start, 0), clip.duration)
        }
        return nil
    }

    /// The clip under an output time and the matching source time.
    func locate(_ t: Double) -> (index: Int, source: Double)? {
        let starts = clipStarts
        for (i, clip) in clips.enumerated() where t <= starts[i] + clip.duration || i == clips.count - 1 {
            return (i, clip.start + min(max(t - starts[i], 0), clip.duration))
        }
        return nil
    }

    // MARK: Edits

    /// The scissors: splits the clip under `t` in two.
    func split(at t: Double) {
        guard let (i, source) = locate(t), source - clips[i].start > 0.1, clips[i].end - source > 0.1 else { return }
        let clip = clips[i]
        clips.replaceSubrange(i...i, with: [VideoClip(start: clip.start, end: source, filter: clip.filter),
                                              VideoClip(start: source, end: clip.end, filter: clip.filter)])
    }

    /// The scissors dragged over a stretch: cuts output time `a…b` out in one step (at least 0.1 s stays). Zooms and
    /// camera actions after the cut move left with the video; ones inside it shrink or go.
    func removeRange(_ a: Double, _ b: Double) {
        let a = max(min(a, b), 0), b = min(max(a, b), duration)
        guard b - a > 0.05, duration - (b - a) > 0.1 else { return }
        var kept: [VideoClip] = []
        for (clip, start) in zip(clips, clipStarts) {
            let end = start + clip.duration
            if start < a { kept.append(VideoClip(id: clip.id, start: clip.start, end: clip.start + min(end, a) - start, filter: clip.filter)) }
            if end > b {
                let piece = VideoClip(start: clip.start + max(start, b) - start, end: clip.end, filter: clip.filter)
                kept.append(start < a ? piece : VideoClip(id: clip.id, start: piece.start, end: piece.end, filter: clip.filter))
            }
        }
        let length = b - a
        func shift(_ t: Double) -> Double { t <= a ? t : t >= b ? t - length : a }
        var next = edit
        next.clips = kept.filter { $0.duration > 0.01 }
        next.zooms = zooms.compactMap { z in
            var z = z
            z.start = shift(z.start)
            z.end = shift(z.end)
            return z.end - z.start >= 0.3 ? z : nil
        }
        next.cameraLayouts = cameraLayouts.compactMap { l in
            var l = l
            l.start = shift(l.start)
            l.end = shift(l.end)
            return l.end - l.start >= 0.3 ? l : nil
        }
        edit = next
    }

    func deleteClip(_ id: UUID) {
        guard clips.count > 1, let i = clips.firstIndex(where: { $0.id == id }) else { return }
        clips.remove(at: i)
        clampToDuration()
    }

    /// Removes a cut marker: puts the removed stretch back, or joins the two clips of a split.
    func restoreCut(at t: Double) {
        let starts = clipStarts
        if t < 0.01, var first = clips.first { first.start = 0; clips[0] = first }
        else if abs(t - duration) < 0.01, var last = clips.last { last.end = sourceDuration; clips[clips.count - 1] = last }
        else if let i = starts.firstIndex(where: { abs($0 - t) < 0.01 }), i > 0 {
            let merged = VideoClip(start: clips[i - 1].start, end: clips[i].end, filter: clips[i - 1].filter)
            clips.replaceSubrange((i - 1)...i, with: [merged])
        }
        clampToDuration()
    }

    /// Replaces the zooms with automatic ones made with the current settings (Studio Mode; one undo step). Zooms
    /// are on the output timeline, so cut-out parts don't get any and the rest move with the cuts.
    func redoAutomaticZooms() {
        guard let studio else { return }
        var result: [VideoZoom] = []
        for zoom in StudioZooms.make(studio, duration: sourceDuration) {
            // Clamp each to the clip it starts in, mapped to the edited timeline.
            guard let a = outputTime(source: zoom.start) ?? outputTime(source: zoom.end) else { continue }
            let b = outputTime(source: zoom.end) ?? min(a + (zoom.end - zoom.start), duration)
            guard b - a >= 0.3 else { continue }
            if let last = result.last, a < last.end { result[result.count - 1].end = max(last.end, b); continue }
            result.append(VideoZoom(start: a, end: b, scale: zoom.scale, follow: zoom.follow))
        }
        zooms = result
    }

    /// Makes a zoom `length` seconds long (see `lengthened`).
    func setLength(zoom id: UUID, _ length: Double) {
        guard let i = zooms.firstIndex(where: { $0.id == id }) else { return }
        let (a, b) = lengthened(zooms[i].start, zooms[i].end, to: length, others: zooms.filter { $0.id != id }.map { ($0.start, $0.end) })
        var zoom = zooms[i]
        zoom.start = a
        zoom.end = b
        zooms[i] = zoom
    }

    /// Makes a camera action `length` seconds long (see `lengthened`).
    func setLength(cameraAction id: UUID, _ length: Double) {
        guard let i = cameraLayouts.firstIndex(where: { $0.id == id }) else { return }
        let (a, b) = lengthened(cameraLayouts[i].start, cameraLayouts[i].end, to: length,
                                others: cameraLayouts.filter { $0.id != id }.map { ($0.start, $0.end) })
        var layout = cameraLayouts[i]
        layout.start = a
        layout.end = b
        cameraLayouts[i] = layout
    }

    /// A stretch made `length` long: it grows (or shrinks) at its end; when the next stretch or the video's end is in
    /// the way, it grows to the left too. At least 0.3 s, at most the free gap it sits in.
    private func lengthened(_ start: Double, _ end: Double, to length: Double, others: [(Double, Double)]) -> (Double, Double) {
        var lo = 0.0, hi = duration
        for (s, e) in others {
            if e <= start + 0.0001 { lo = max(lo, e) }
            if s >= end - 0.0001 { hi = min(hi, s) }
        }
        let length = min(max(length, 0.3), hi - lo)
        let a = max(min(start, hi - length), lo)
        return (a, a + length)
    }

    /// Keeps zooms and camera actions inside the (possibly shorter) timeline.
    func clampToDuration() {
        let d = duration
        zooms = zooms.compactMap { z in
            var z = z
            z.end = min(z.end, d)
            return z.end - z.start >= 0.3 ? z : nil
        }
        cameraLayouts = cameraLayouts.compactMap { l in
            var l = l
            l.end = min(l.end, d)
            return l.end - l.start >= 0.3 ? l : nil
        }
    }

    // MARK: Rendering

    /// The output frame size: the video, or the background canvas around it.
    var renderSize: CGSize { VideoBackdrop(video: sourceSize, background: background).size }

    /// A snapshot for the frame renderer (the background picture is drawn here, on the main thread).
    /// `includeBackground: false` is the editor preview: just the video with its zooms (the editor draws the
    /// background, padding, corners and shadow around it as layers, so those settings change instantly).
    func renderSettings(outputScale: CGFloat = 1, includeBackground: Bool = true, includeCaptions: Bool = true) -> VideoRenderSettings {
        let background = includeBackground ? self.background : VideoBackground()
        let canvas = VideoBackdrop(video: sourceSize, background: background)
        var backdrop: CGImage?, plain: CGImage?
        if background.isVisible {
            backdrop = canvas.drawBackdrop(frame: insetFrame())
            plain = Self.drawBackdrop(background.fill, size: canvas.size)
        }
        return VideoRenderSettings(sourceSize: sourceSize, canvasSize: canvas.size, card: canvas.video, backdrop: backdrop,
                                   plainBackdrop: plain, cardShape: canvas.cardShape,
                                   shadow: background.isVisible ? background.shadow : 0,
                                   cornerRadius: canvas.cornerRadius,
                                   zooms: zooms, animation: zoomAnimation, motionBlur: Double(motionBlur) / 3, outputScale: outputScale,
                                   overlay: makeOverlay(), captions: includeCaptions ? makeCaptions() : nil,
                                   autoBarsColor: autoBarsColorIfNeeded(), filters: filterSpans, filterScope: edit.filterScope)
    }

    /// The segments' filters on the output timeline (only segments that have one).
    private var filterSpans: [FilterSpan] {
        zip(clips, clipStarts).compactMap { clip, start in
            guard let filter = clip.filter, !filter.isIdentity else { return nil }
            return FilterSpan(start: start, end: start + clip.duration, filter: filter)
        }
    }

    /// The captions on the output timeline: each word at its output time; words in cut parts are left out.
    var outputCaptions: [[CaptionWord]] {
        edit.captions.compactMap { caption in
            let words = caption.words.compactMap { w -> CaptionWord? in
                guard let start = outputTime(source: w.start) else { return nil }
                let end = outputTime(source: w.end).map { max($0, start) } ?? start + (w.end - w.start)
                return CaptionWord(text: w.text, start: start, end: end)
            }
            return words.isEmpty ? nil : words
        }
    }

    private func makeCaptions() -> CaptionRenderer? {
        guard edit.showCaptions, !edit.captions.isEmpty else { return nil }
        let keys = isStudio && edit.keystrokes.show && !edit.keystrokes.position.isTop ? Double(edit.keystrokes.size) : nil
        return CaptionRenderer(timeline: CaptionTimeline(captions: outputCaptions, style: edit.captionStyle), keysAtBottom: keys)
    }

    // MARK: Studio Mode

    private var pathCache: (key: String, path: CursorPath)?

    /// The cursor's smoothed path over the source (cached until the movement or hiding settings change).
    private func cursorPath() -> CursorPath? {
        guard let studio else { return nil }
        let c = edit.cursor
        let key = "\(c.movement)|\(c.hideWhenIdle)|\(c.hideWhenTyping)"
        if let pathCache, pathCache.key == key { return pathCache.path }
        let path = CursorPath.make(studio, mouse: studio.mouse.sorted { $0.t < $1.t }, duration: sourceDuration, settings: c)
        pathCache = (key, path)
        return path
    }

    private func makeOverlay() -> StudioOverlay? {
        guard let studio, let path = cursorPath() else { return nil }
        var follow: [UUID: FollowPath] = [:]
        for zoom in zooms where zoom.follow { follow[zoom.id] = followPath(zoom, cursor: path) }
        return StudioOverlay(studio: studio, cursorImages: cursorImages, path: path, edit: edit, follow: follow)
    }

    /// Where a follow-cursor zoom looks: it keeps the cursor inside the zoomed view, panning only once the cursor
    /// comes within 20% of the view's edge, and glides there smoothly.
    private func followPath(_ zoom: VideoZoom, cursor: CursorPath) -> FollowPath {
        let view = 1 / max(zoom.scale, 1)
        let half = view / 2, margin = view * 0.2
        let steps = max(Int((zoom.end - zoom.start) * 60) + 2, 2)
        func cursorAt(_ t: Double) -> CGPoint {
            let source = locate(t)?.source ?? t
            return cursor.at(source)?.point ?? CGPoint(x: 0.5, y: 0.5)
        }
        func clamp(_ v: Double) -> Double { min(max(v, half), 1 - half) }
        let first = cursorAt(zoom.start)
        var cx = clamp(first.x), cy = clamp(first.y)
        var centers: [CGPoint] = []
        centers.reserveCapacity(steps)
        let follow = 1 - exp(-6.0 / 60)
        for i in 0..<steps {
            let p = cursorAt(zoom.start + Double(i) / 60)
            let reach = half - margin
            var tx = cx, ty = cy
            if p.x > cx + reach { tx = p.x - reach } else if p.x < cx - reach { tx = p.x + reach }
            if p.y > cy + reach { ty = p.y - reach } else if p.y < cy - reach { ty = p.y + reach }
            cx = clamp(cx + (tx - cx) * follow)
            cy = clamp(cy + (ty - cy) * follow)
            centers.append(CGPoint(x: cx, y: cy))
        }
        return FollowPath(start: zoom.start, centers: centers)
    }

    /// The backdrop for the editor preview: the whole canvas around the video (shadow, inset, auto-balance included)
    /// about 1200 pixels wide, cached per background.
    func previewBackdrop() -> CGImage? {
        let frame = insetFrame()
        if let cached = backdropCache, cached.background == background, cached.frame === frame { return cached.image }
        let canvas = VideoBackdrop(video: sourceSize, background: background)
        let image = canvas.drawBackdrop(frame: frame, scale: min(1200 / max(canvas.size.width, 1), 1))
        backdropCache = (background, frame, image)
        return image
    }
    private var backdropCache: (background: VideoBackground, frame: CGImage?, image: CGImage?)?

    /// The frame the inset's color comes from: with the filter on the video ("Capture"), filtered like the first
    /// segment, so the inset takes the look too (cached per filter).
    private func insetFrame() -> CGImage? {
        guard let frame = edgeFrameIfNeeded() else { return nil }
        guard edit.filterScope == .content, let filter = clips.first?.filter, !filter.isIdentity else { return frame }
        if let cached = insetFrameCache, cached.frame === frame, cached.filter == filter { return cached.image }
        let image = filter.apply(frame)
        insetFrameCache = (frame, filter, image)
        return image
    }
    private var insetFrameCache: (frame: CGImage, filter: ImageFilter, image: CGImage)?

    /// A frame of the recording for the inset's and auto-balance's edge color (loaded once, when first needed).
    private var edgeFrame: CGImage?
    private var loadingEdgeFrame = false
    private func edgeFrameIfNeeded() -> CGImage? {
        guard background.inset > 0 || background.autoBalance else { return edgeFrame }
        guard edgeFrame == nil, !loadingEdgeFrame, sourceDuration > 0 else { return edgeFrame }
        loadingEdgeFrame = true
        Task { [weak self] in
            guard let self else { return }
            let frame = await self.still(at: min(0.5, self.duration / 2), maxSize: CGSize(width: 800, height: 800))
            self.edgeFrame = frame
            self.loadingEdgeFrame = false
            if frame != nil { self.revision += 1 }
        }
        return nil
    }

    static func drawBackdrop(_ fill: BackgroundStyle.Fill, size: CGSize) -> CGImage? {
        let w = Int(size.width.rounded()), h = Int(size.height.rounded())
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        // Gradients are designed y-down.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        switch fill {
        case .gradient(let index): BackgroundPalette.drawGradient(index, in: rect, ctx: ctx)
        case .color(let hex): ctx.setFillColor(BackgroundPalette.nsColor(hex).cgColor); ctx.fill(rect)
        case .transparent: ctx.clear(rect)
        default:
            if let image = BackgroundImages.shared.image(for: fill) {
                // Aspect fill (the context is flipped, so draw the image flipped back).
                let scale = max(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
                let iw = CGFloat(image.width) * scale, ih = CGFloat(image.height) * scale
                ctx.saveGState()
                ctx.translateBy(x: 0, y: rect.height)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(image, in: CGRect(x: (rect.width - iw) / 2, y: (rect.height - ih) / 2, width: iw, height: ih))
                ctx.restoreGState()
            } else {
                ctx.setFillColor(NSColor.darkGray.cgColor)
                ctx.fill(rect)
            }
        }
        return ctx.makeImage()
    }

    /// The edit as a composition (clips back to back) plus the volume.
    func makeComposition() async throws -> (AVMutableComposition, AVMutableAudioMix?) {
        let composition = AVMutableComposition()
        // The picture from the enhanced copy when there is one; the sound always from the recording.
        let videoTracks = try await (enhancedAsset ?? asset).loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let source = videoTracks.first,
              let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        video.preferredTransform = try await source.load(.preferredTransform)
        let audio = audioTracks.compactMap { _ in composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) }
        var at = CMTime.zero
        var starts: [CMTime] = []
        for clip in clips {
            let range = CMTimeRange(start: CMTime(seconds: clip.start, preferredTimescale: 600),
                                    end: CMTime(seconds: clip.end, preferredTimescale: 600))
            try video.insertTimeRange(range, of: source, at: at)
            for (track, sourceAudio) in zip(audio, audioTracks) { try? track.insertTimeRange(range, of: sourceAudio, at: at) }
            starts.append(at)
            at = at + range.duration
        }
        // Studio Mode: the camera as a second video track, lined up with the same clips.
        if let cameraAsset, let cameraSource = try await cameraAsset.loadTracks(withMediaType: .video).first,
           let camera = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let length = try await cameraAsset.load(.duration).seconds
            let offset = studio?.cameraOffset ?? 0
            for (clip, start) in zip(clips, starts) {
                let a = max(clip.start, offset), b = min(clip.end, offset + length)
                guard b - a > 0.02 else { continue }
                // The camera starts a moment after the screen: its first frame stands in until then, so the camera
                // shows from the first frame on (the paused editor opens there).
                if a > clip.start, a - offset < 0.001 {
                    let first = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 30))
                    if (try? camera.insertTimeRange(first, of: cameraSource, at: start)) != nil {
                        camera.scaleTimeRange(CMTimeRange(start: start, duration: first.duration),
                                              toDuration: CMTime(seconds: a - clip.start, preferredTimescale: 600))
                    }
                }
                let range = CMTimeRange(start: CMTime(seconds: a - offset, preferredTimescale: 600), end: CMTime(seconds: b - offset, preferredTimescale: 600))
                try? camera.insertTimeRange(range, of: cameraSource, at: start + CMTime(seconds: a - clip.start, preferredTimescale: 600))
            }
        }
        return (composition, audio.isEmpty ? nil : audioMix(for: audio))
    }

    /// The volume as an audio mix (Include audio off = silent).
    func audioMix(for tracks: [AVAssetTrack]) -> AVMutableAudioMix {
        let mix = AVMutableAudioMix()
        mix.inputParameters = tracks.map { track in
            let params = AVMutableAudioMixInputParameters(track: track)
            params.setVolume(includeAudio ? Float(volume) : 0, at: .zero)
            return params
        }
        return mix
    }
}

/// Everything the frame renderer needs, readable from AVFoundation's rendering threads.
struct VideoRenderSettings: @unchecked Sendable {
    var sourceSize: CGSize
    var canvasSize: CGSize
    /// Where the video sits on the canvas (y-up, like Core Image).
    var card: CGRect
    var backdrop: CGImage?
    /// Just the fill (split screen's bars), and the card's shape that clips the video (y-up pixels).
    var plainBackdrop: CGImage?
    nonisolated(unsafe) var cardShape: CGPath?
    var shadow: Double
    var cornerRadius: CGFloat
    var zooms: [VideoZoom]
    var animation: ZoomAnimation
    /// 0…1.
    var motionBlur: Double
    /// Export at a lower resolution than the canvas.
    var outputScale: CGFloat
    /// Studio Mode: cursor, clicks, keystrokes, camera and the follow-cursor zoom paths.
    var overlay: StudioOverlay?
    /// Captions (drawn on the video, above the overlays).
    var captions: CaptionRenderer?
    /// Split screen's "Auto color" bars: the color found most along the recording's edges (nil until known).
    var autoBarsColor: CGColor?
    /// The segments' filters (output time) and what they cover.
    var filters: [FilterSpan] = []
    var filterScope: ImageFilter.Scope = .content
}

/// A segment's filter on the output timeline (seconds).
nonisolated struct FilterSpan: Sendable {
    var start: Double
    var end: Double
    var filter: ImageFilter
}

/// Draws one output frame: zoom into the video, then place it on the background (corners, shadow).
nonisolated final class VideoFrameRenderer: @unchecked Sendable {
    private let lock = NSLock()
    private var settings: VideoRenderSettings
    /// The static layers, made once per settings: backdrop + shadow, and the corner mask.
    private var base: CIImage?
    private var mask: CIImage?
    /// The plain background (split screen's bars when the screen is shrunk), nil without a background.
    private var backdropImage: CIImage?

    init(_ settings: VideoRenderSettings) { self.settings = settings }

    func update(_ settings: VideoRenderSettings) {
        lock.lock()
        self.settings = settings
        base = nil
        mask = nil
        backdropImage = nil
        splitLayers = [:]
        lock.unlock()
    }

    /// Smooth: nearly straight, with short eased ends (constant speed in the middle, max slope 1.33).
    static func softLinear(_ p: Double) -> Double {
        let a = 0.25
        if p < a { return p * p / (2 * a * (1 - a)) }
        if p > 1 - a { return 1 - (1 - p) * (1 - p) / (2 * a * (1 - a)) }
        return (p - a / 2) / (1 - a)
    }

    /// What a zoom shows (unit rect, top-left origin): a rectangle 1/scale in size centered on the
    /// focus point, pushed back inside the frame per axis when the point is near an edge (x and y independently).
    static func zoomTarget(_ z: VideoZoom, at t: Double = 0, follow: [UUID: FollowPath] = [:]) -> CGRect {
        let size = 1 / max(z.scale, 1)
        let center = z.follow ? follow[z.id]?.center(at: t) ?? z.center : z.center
        return CGRect(x: min(max(center.x - size / 2, 0), 1 - size), y: min(max(center.y - size / 2, 0), 1 - size),
                      width: size, height: size)
    }

    /// Between two views: the size changes geometrically (an even zoom speed) and the position follows the size
    /// change, so the rectangle heads straight for its target without sliding; same-size moves just pan.
    static func blend(_ a: CGRect, _ b: CGRect, _ p: Double) -> CGRect {
        let size = a.width * pow(b.width / a.width, CGFloat(p))
        let q = abs(a.width - b.width) > 0.0001 ? (a.width - size) / (a.width - b.width) : CGFloat(p)
        return CGRect(x: a.minX + (b.minX - a.minX) * q, y: a.minY + (b.minY - a.minY) * q, width: size, height: size)
    }

    /// The visible part of the video at `t` (unit rect, top-left origin) and how fast it's changing.
    /// ~0.55 s ramps at the start and end of a zoom block (Smooth: nearly linear; Dynamic: a
    /// quicker steep ease-in-out). Zooms that touch (e.g. after "Split") glide from one view to the next instead of
    /// zooming out and back in.
    static func zoomRect(at t: Double, zooms: [VideoZoom], animation: ZoomAnimation,
                         follow: [UUID: FollowPath] = [:]) -> (rect: CGRect, velocity: Double) {
        let sorted = zooms.sorted { $0.start < $1.start }
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        func ease(_ p: Double) -> Double {
            let p = min(max(p, 0), 1)
            // Smooth: a gentle ease-in-out; Dynamic: steeper.
            return animation == .smooth ? (1 - cos(.pi * p)) / 2 : (p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2)
        }
        func rect(_ t: Double) -> CGRect {
            guard let i = sorted.firstIndex(where: { t >= $0.start && t < $0.end }) else { return full }
            let z = sorted[i]
            let ramp = min(animation == .smooth ? 0.55 : 0.32, (z.end - z.start) / 2)
            let touchesPrevious = i > 0 && abs(sorted[i - 1].end - z.start) < 0.05
            let next = i + 1 < sorted.count && abs(sorted[i + 1].start - z.end) < 0.05 ? sorted[i + 1] : nil
            let target = zoomTarget(z, at: t, follow: follow)
            if let next, t > z.end - ramp { return blend(target, zoomTarget(next, at: t, follow: follow), ease((t - (z.end - ramp)) / ramp)) }
            if !touchesPrevious, t < z.start + ramp { return blend(full, target, ease((t - z.start) / ramp)) }
            if next == nil, t > z.end - ramp { return blend(full, target, ease((z.end - t) / ramp)) }
            return target
        }
        let now = rect(t), next = rect(t + 1.0 / 60)
        return (now, Double(abs(next.width - now.width) + abs(next.minX - now.minX) + abs(next.minY - now.minY)) * 60)
    }

    func render(_ frame: CIImage, camera: CIImage? = nil, time: Double) -> CIImage {
        lock.lock()
        let s = settings
        if base == nil { makeLayers(s) }
        let base = self.base, mask = self.mask, backdropImage = self.backdropImage
        lock.unlock()
        // An enhanced (larger) frame takes the recording's size in the layout; Core Image joins this scale with the
        // later ones, so a bigger export keeps its extra detail.
        var sized = frame
        if s.sourceSize.width > 0, abs(frame.extent.width - s.sourceSize.width) > 1 {
            let k = s.sourceSize.width / frame.extent.width
            sized = frame.transformed(by: CGAffineTransform(translationX: -frame.extent.minX, y: -frame.extent.minY))
                .transformed(by: CGAffineTransform(scaleX: k, y: k))
        }

        // Filters: the segment's look, on the video itself (here) or on the finished frame (at the end).
        let filter = s.filters.last { time >= $0.start - 0.0001 && time < $0.end + 0.0001 }?.filter
        let source = filter != nil && s.filterScope == .content ? filter!.apply(sized) : sized
        // Zoom: crop around the center and scale back up to the video's size.
        var video = source.transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
        let w = s.sourceSize.width, h = s.sourceSize.height
        let follow = s.overlay?.follow ?? [:]
        let zoom = Self.zoomRect(at: time, zooms: s.zooms, animation: s.animation, follow: follow)
        func zoomed(_ rect: CGRect) -> CIImage {
            guard rect.width < 0.999 else { return video }
            let scale = 1 / rect.width
            // Core Image is y-up: flip the top-left based rectangle.
            let crop = CGRect(x: rect.minX * w, y: (1 - rect.maxY) * h, width: rect.width * w, height: rect.height * h)
            return video.clampedToExtent().cropped(to: crop)
                .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY).concatenating(CGAffineTransform(scaleX: scale, y: scale)))
                .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        }
        if s.motionBlur > 0, zoom.velocity > 0.01 {
            // A camera-style motion blur, very subtle: the frame is the average of the zoom at several
            // moments within the shutter (Low/Medium/High = ⅓, ⅔, a full 1/120 s), i.e. frame interpolation.
            let shutter = s.motionBlur / 120
            let samples = 3
            // A running average: the k-th sample is mixed in with weight 1/(k+1) (a plain cross-dissolve), so the
            // brightness stays exactly the same.
            var average: CIImage?
            for k in 0..<samples {
                let dt = (Double(k) / Double(samples - 1) - 0.5) * shutter
                let layer = zoomed(Self.zoomRect(at: time + dt, zooms: s.zooms, animation: s.animation, follow: follow).rect)
                average = average.map {
                    $0.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: layer, kCIInputTimeKey: 1.0 / Double(k + 1)])
                } ?? layer
            }
            video = (average ?? zoomed(zoom.rect)).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        } else {
            video = zoomed(zoom.rect)
        }

        // The screen with its cursor, keystrokes and captions; the camera bubble only outside split screen.
        let frameRect = CGRect(x: 0, y: 0, width: w, height: h)
        let zoomedVideo = video
        func decorated(withCamera: Bool) -> CIImage {
            var v = zoomedVideo
            if let overlay = s.overlay {
                v = overlay.draw(on: v, size: frameRect.size, zoom: zoom.rect, time: time, camera: withCamera ? camera : nil).cropped(to: frameRect)
            }
            if let captions = s.captions { v = captions.draw(on: v, size: frameRect.size, time: time).cropped(to: frameRect) }
            return v
        }
        let split = camera == nil ? nil : s.overlay?.split(at: time)
        let amount = split?.amount ?? 0

        var output = CIImage.empty()
        if amount < 0.999 {
            video = decorated(withCamera: true)
            output = video
            if let base, let mask {
                let k = s.card.width / max(s.sourceSize.width, 1)
                let placed = video.transformed(by: CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: s.card.minX, y: s.card.minY)))
                output = placed.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: mask])
            }
        }
        if let split, amount > 0.001, let camera, let overlay = s.overlay {
            let frame = splitFrame(screen: decorated(withCamera: false), camera: camera, split: split.split, overlay: overlay,
                                   settings: s, zoom: zoom.rect, time: time, backdrop: backdropImage)
            output = amount >= 0.999 ? frame
                : output.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: frame, kCIInputTimeKey: Double(amount)])
        }
        if let filter, s.filterScope == .everything { output = filter.apply(output) }
        if abs(s.outputScale - 1) > 0.001 { output = output.transformed(by: CGAffineTransform(scaleX: s.outputScale, y: s.outputScale)) }
        let size = CGSize(width: (s.canvasSize.width * s.outputScale / 2).rounded() * 2, height: (s.canvasSize.height * s.outputScale / 2).rounded() * 2)
        return output.cropped(to: CGRect(origin: .zero, size: size))
    }

    // MARK: Split screen

    /// Where the camera and the screen go on the canvas (y-up pixels). Together they're one card: with a background,
    /// `padding` goes around it (the frame keeps its size; the card gets smaller).
    static func splitRects(_ split: CameraSplit, canvas: CGSize, source: CGSize, padding p: CGFloat = 0) -> (camera: CGRect, screen: CGRect) {
        let region = CGRect(origin: .zero, size: canvas).insetBy(dx: p, dy: p)
        let vertical = split.side.isVertical
        let total = vertical ? region.height : region.width
        let aspect = source.width / max(source.height, 1)
        var share: CGFloat = switch split.size {
        case .half: total / 2
        case .third: total / 3
        case .quarter: total / 4
        // The screen part gets the recording's own shape; the camera what's left.
        case .fit: vertical ? total - region.width / aspect : total - region.height * aspect
        }
        share = min(max(share, total * 0.15), total * 0.85).rounded()
        let rest = total - share
        switch split.side {
        case .top:
            return (CGRect(x: region.minX, y: region.maxY - share, width: region.width, height: share),
                    CGRect(x: region.minX, y: region.minY, width: region.width, height: rest))
        case .bottom:
            return (CGRect(x: region.minX, y: region.minY, width: region.width, height: share),
                    CGRect(x: region.minX, y: region.maxY - rest, width: region.width, height: rest))
        case .left:
            return (CGRect(x: region.minX, y: region.minY, width: share, height: region.height),
                    CGRect(x: region.maxX - rest, y: region.minY, width: rest, height: region.height))
        case .right:
            return (CGRect(x: region.maxX - share, y: region.minY, width: share, height: region.height),
                    CGRect(x: region.minX, y: region.minY, width: rest, height: region.height))
        }
    }

    /// Split screen's static layers for one layout: the background with the card's shadow, and the card's rounded
    /// mask (nil without a background: the card then fills the frame edge to edge).
    private struct SplitLayers { var base: CIImage; var mask: CIImage? }
    private var splitLayers: [String: SplitLayers] = [:]

    private func layers(for split: CameraSplit, _ s: VideoRenderSettings, backdrop: CIImage?) -> (SplitLayers, camera: CGRect, screen: CGRect) {
        let canvas = CGRect(origin: .zero, size: s.canvasSize)
        // The background's padding, as around the plain video (the card's distance from the nearer edge).
        let padding = backdrop == nil ? 0 : min(s.card.minX, s.card.minY)
        let (cameraRect, screenRect) = Self.splitRects(split, canvas: s.canvasSize, source: s.sourceSize, padding: padding)
        let key = "\(split.side)-\(split.size)"
        lock.lock()
        let cached = splitLayers[key]
        lock.unlock()
        if let cached { return (cached, cameraRect, screenRect) }
        var made = SplitLayers(base: CIImage(color: .black).cropped(to: canvas))
        if let backdrop {
            // The camera and the screen as one card, with the plain video's corner rounding (relative to the card's
            // shorter side) and shadow.
            let card = cameraRect.union(screenRect)
            let radius = s.cornerRadius / max(min(s.card.width, s.card.height), 1) * min(card.width, card.height)
            let path = CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil)
            var base = backdrop
            let k = min(card.width, card.height) / BackgroundShadow.measuredShortSide
            for l in BackgroundShadow.layers(s.shadow) {
                guard let shadow = Self.shape(path, size: s.canvasSize, color: CGColor(gray: 0, alpha: l.opacity)) else { continue }
                base = shadow.clampedToExtent().applyingGaussianBlur(sigma: l.sigma * k)
                    .transformed(by: CGAffineTransform(translationX: 0, y: -l.offset * k)).cropped(to: canvas).composited(over: base)
            }
            made = SplitLayers(base: base, mask: Self.shape(path, size: s.canvasSize, color: CGColor(gray: 1, alpha: 1)))
        }
        lock.lock()
        splitLayers[key] = made
        lock.unlock()
        return (made, cameraRect, screenRect)
    }

    /// The whole canvas in split screen: the camera fills its part; the screen (with its overlays) fills the other,
    /// cropped around the cursor, or shrunk to show all of it with bars (a color, or the screen blurred).
    private func splitFrame(screen: CIImage, camera: CIImage, split: CameraSplit, overlay: StudioOverlay, settings s: VideoRenderSettings,
                            zoom: CGRect, time: Double, backdrop: CIImage?) -> CIImage {
        let canvas = CGRect(origin: .zero, size: s.canvasSize)
        let (layers, cameraRect, screenRect) = layers(for: split, s, backdrop: backdrop)
        let w = s.sourceSize.width, h = s.sourceSize.height
        var part: CIImage
        switch split.screen {
        case .crop:
            let k = max(screenRect.width / w, screenRect.height / h)
            // The visible window (source pixels, y-up) centered on the cursor as the zoomed frame shows it.
            let vw = screenRect.width / k, vh = screenRect.height / k
            var cx = w / 2, cy = h / 2
            if let p = overlay.splitFocus(at: time) {
                cx = (p.x - zoom.minX) / max(zoom.width, 0.01) * w
                cy = h - (p.y - zoom.minY) / max(zoom.height, 0.01) * h
            }
            cx = min(max(cx, vw / 2), w - vw / 2)
            cy = min(max(cy, vh / 2), h - vh / 2)
            part = screen.transformed(by: CGAffineTransform(translationX: -(cx - vw / 2), y: -(cy - vh / 2))
                .concatenating(CGAffineTransform(scaleX: k, y: k))
                .concatenating(CGAffineTransform(translationX: screenRect.minX, y: screenRect.minY)))
                .cropped(to: screenRect)
        case .shrink:
            let k = min(screenRect.width / w, screenRect.height / h)
            let x = screenRect.minX + (screenRect.width - w * k) / 2, y = screenRect.minY + (screenRect.height - h * k) / 2
            let bars: CIImage
            if split.barsBlurred {
                // The screen itself, filling the part and blurred.
                let f = max(screenRect.width / w, screenRect.height / h)
                bars = screen.transformed(by: CGAffineTransform(scaleX: f, y: f)
                    .concatenating(CGAffineTransform(translationX: screenRect.midX - w * f / 2, y: screenRect.midY - h * f / 2)))
                    .clampedToExtent().applyingGaussianBlur(sigma: Double(min(screenRect.width, screenRect.height)) * 0.04)
            } else if split.barsAuto {
                bars = CIImage(color: CIColor(cgColor: s.autoBarsColor ?? NSColor.black.cgColor))
            } else {
                bars = CIImage(color: CIColor(color: BackgroundPalette.nsColor(split.barsColor)) ?? .black)
            }
            part = screen.transformed(by: CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: x, y: y)))
                .cropped(to: screenRect).composited(over: bars.cropped(to: screenRect))
        }
        let card = overlay.cameraPicture(camera, filling: cameraRect).composited(over: part)
        let output = layers.mask.map {
            card.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: layers.base, kCIInputMaskImageKey: $0])
        } ?? card.composited(over: layers.base)
        return output.cropped(to: canvas)
    }

    private func makeLayers(_ s: VideoRenderSettings) {
        guard let backdrop = s.backdrop else { base = nil; mask = nil; backdropImage = nil; return }
        let canvas = CGRect(origin: .zero, size: s.canvasSize)
        backdropImage = CIImage(cgImage: s.plainBackdrop ?? backdrop).cropped(to: canvas)
        // The backdrop already has the shadow, auto-balance and inset (drawn like the screenshot editor's).
        base = CIImage(cgImage: backdrop).cropped(to: canvas)
        // The video shows inside its own rectangle, clipped by the card's shape.
        let shape = CGMutablePath()
        shape.addPath(s.cardShape ?? CGPath(rect: s.card, transform: nil))
        mask = Self.shape(shape, size: s.canvasSize, color: CGColor(gray: 1, alpha: 1), clip: s.card)
    }

    private static func shape(_ path: CGPath, size: CGSize, color: CGColor, clip: CGRect? = nil) -> CIImage? {
        let w = Int(size.width), h = Int(size.height)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if let clip { ctx.clip(to: clip) }
        ctx.setFillColor(color)
        ctx.addPath(path)
        ctx.fillPath()
        return ctx.makeImage().map { CIImage(cgImage: $0) }
    }

    /// The preview/export composition: every frame goes through `render` (`GlintVideoCompositor`), with the camera
    /// track of a Studio Mode recording when there is one.
    static func videoComposition(for asset: AVAsset, renderer: VideoFrameRenderer, renderSize: CGSize, frameRate: Double) async throws -> AVMutableVideoComposition {
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let screen = tracks.first else { throw CocoaError(.fileReadCorruptFile) }
        let duration = try await asset.load(.duration)
        let composition = AVMutableVideoComposition()
        composition.customVideoCompositorClass = GlintVideoCompositor.self
        composition.instructions = [GlintCompositionInstruction(timeRange: CMTimeRange(start: .zero, duration: duration), renderer: renderer,
                                                                screenTrack: screen.trackID, cameraTrack: tracks.count > 1 ? tracks[1].trackID : nil)]
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(min(max(frameRate, 1), 120).rounded()))
        return composition
    }
}
