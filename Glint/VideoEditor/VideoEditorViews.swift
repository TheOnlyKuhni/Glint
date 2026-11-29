import AppKit
import AVFoundation
import SwiftUI

struct VideoEditorActions {
    var togglePlay: () -> Void
    var seek: (Double) -> Void
    var toStart: () -> Void
    var toEnd: () -> Void
    var frame: (Double) -> CGImage?
    var toggleFullScreen: () -> Void
    /// The timeline: one thumbnail per video frame, or back to the whole video.
    var everyFrame: () -> Void
    /// Moves through the video while held (-1 back, 1 forward), as ← and → do.
    var beginScrub: (Double) -> Void
    var endScrub: () -> Void
}

private typealias W = VideoEditorWindowController

/// The editor below the title bar: 49pt rail | 272pt inspector | preview over a 50pt
/// transport bar, and the 258pt timeline across the bottom.
struct VideoEditorContent: View {
    @ObservedObject var project: VideoProject
    @ObservedObject var state: VideoEditorState
    let player: AVPlayer
    let timeline: VideoTimelineView
    let actions: VideoEditorActions

    static let timelineHeight: CGFloat = 258
    /// With captions, the timeline grows by their track.
    static let captionTrackHeight: CGFloat = 34
    /// The window's smallest height: the 28pt title bar and the head bar, the rail's icons (12 + 9 × 34 + 10 gaps of
    /// 14 + the 34pt scissors + 14) and the whole timeline, so nothing under the video gets cut off.
    static let minWindowHeight: CGFloat = 28 + EditorHeadBar.height + 506 + timelineHeight

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VideoRail(state: state)
                    .frame(width: EditorSidebar.railWidth)
                Rectangle().fill(W.line).frame(width: 1)
                VideoInspector(project: project, state: state, actions: actions)
                    .frame(width: 272)
                VStack(spacing: 0) {
                    ZStack(alignment: .topTrailing) {
                        PlayerSurface(player: player, project: project)
                            .padding(EdgeInsets(top: 30, leading: 30, bottom: 30, trailing: 30))
                        Button(action: actions.toggleFullScreen) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.6)).frame(width: 24, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(HoverButtonStyle(lift: 1.12)).help("Full screen preview").padding(10)
                    }
                    .background(W.dark)
                    VideoTransport(project: project, state: state, actions: actions)
                        .frame(height: 50)
                }
            }
            HStack(spacing: 0) {
                if project.isStudio { TimelineTrackIcons(hasCamera: project.hasCamera, hasCaptions: !project.edit.captions.isEmpty) }
                TimelineHost(timeline: timeline)
            }
            .frame(height: Self.timelineHeight + (project.edit.captions.isEmpty ? 0 : Self.captionTrackHeight))
        }
        .background(W.base)
        // Enhance at work: everything waits under a blur, with the progress in the middle.
        .overlay { if let p = project.enhanceProgress { EnhanceOverlay(progress: p, cancel: project.cancelEnhance) } }
        .environment(\.colorScheme, .dark)
    }
}

/// Covers the editor while Enhance makes the enhanced video: blurred, with what's happening, a progress bar and Cancel.
private struct EnhanceOverlay: View {
    let progress: Double
    let cancel: () -> Void

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Color.black.opacity(0.35)
            VStack(spacing: 14) {
                Image(systemName: "wand.and.sparkles").font(.system(size: 30, weight: .medium)).foregroundStyle(.white)
                Text("Enhancing the video…").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                ProgressView(value: progress).frame(width: 280).tint(W.blue)
                Text("\(Int((progress * 100).rounded()))%  ·  The editor is ready again when it's done.")
                    .font(.system(size: 12.5)).foregroundStyle(Color(white: 0.75)).monospacedDigit()
                Button("Cancel", action: cancel).padding(.top, 4).help("Stop enhancing; the video stays as it was")
            }
            .padding(28)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.45)))
        }
        .contentShape(Rectangle())
        .onTapGesture {}  // takes every click: nothing underneath can be used meanwhile
    }
}

/// Enhance: more frames per second (made between the recorded ones) and a sharper picture at twice the size. Pressing
/// Enhance Video makes an enhanced copy once; the preview, timeline and export then use it.
private struct VideoEnhanceInspector: View {
    @ObservedObject var project: VideoProject
    @State private var choice = VideoEnhance()
    private static let rates = [60, 120]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            EditorPanelTitle(title: "Enhance", subtitle: VideoEditorState.Section.enhance.subtitle)
            VStack(alignment: .leading, spacing: 8) {
                EditorSubheading("Frame rate")
                let rates = Self.rates.filter { $0 > project.recordedRate }
                ChoiceButtons(titles: ["\(project.recordedRate) fps"] + rates.map { "\($0) fps" },
                              selected: choice.frameRate.flatMap { rates.firstIndex(of: $0).map { $0 + 1 } } ?? 0,
                              disabled: FrameInterpolator.isAvailable ? [] : Set(rates.indices.map { $0 + 1 }),
                              helps: ["The recording's own frames"] + rates.map { "Frames made between the recorded ones, for smoother motion (\($0) fps)" }) { i in
                    choice.frameRate = i == 0 ? nil : rates[i - 1]
                }
                if !FrameInterpolator.isAvailable {
                    Text("More frames need macOS 15.4 or later.").font(.system(size: 12)).foregroundStyle(Color(white: 0.55))
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                EditorSubheading("Resolution")
                ChoiceButtons(titles: ["Original", "2× Sharper"], selected: choice.upscale ? 1 : 0,
                              disabled: SuperResolution.isAvailable ? [] : [1],
                              helps: ["The recording's own size", "Twice the size, sharpened by an AI upscaler (Real-ESRGAN): small text and details look crisp"]) {
                    choice.upscale = $0 == 1
                }
            }
            if let applied = project.edit.enhance, !applied.isEmpty {
                InfoBox { Text("This video is enhanced: \(applied.summary).") }
            }
            if choice != (project.edit.enhance ?? VideoEnhance()) {
                if !choice.isEmpty {
                    Text(estimateText).font(.system(size: 12)).foregroundStyle(Color(white: 0.55)).fixedSize(horizontal: false, vertical: true)
                }
                Button { project.enhance(choice) } label: {
                    Text(choice.isEmpty ? "Remove Enhancement" : "Enhance Video").font(.system(size: 13.5, weight: .semibold))
                        .frame(maxWidth: .infinity).frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(choice.isEmpty ? Color(white: 0.22) : W.blue))
                        .foregroundStyle(.white)
                }
                .buttonStyle(HoverButtonStyle())
                .help(choice.isEmpty ? "Go back to the recording's own frames" : "Make the enhanced video; the editor waits until it's done")
            }
        }
        .onAppear { choice = project.edit.enhance ?? VideoEnhance() }
        .onChange(of: project.edit.enhance) { _, e in choice = e ?? VideoEnhance() }
    }

    private var estimateText: String {
        let seconds = VideoEnhancer.estimate(frames: project.recordedFrames, size: project.sourceSize, enhance: choice)
        let time = seconds < 60 ? "under a minute" : seconds < 120 ? "about a minute" : "about \(Int((seconds / 60).rounded())) minutes"
        return "Takes \(time) on this Mac. The editor waits until it's done; the result is kept, so it's made only once."
    }
}

/// The preview: the player (video + zooms) inside a layer-built canvas: backdrop, padding, rounded corners and
/// shadow are CALayers, so the Background sliders apply instantly and to the whole video, without re-rendering
/// frames. The export renders the same look into the file (`VideoFrameRenderer`).
private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    @ObservedObject var project: VideoProject
    func makeNSView(context: Context) -> PreviewCanvasView { PreviewCanvasView(player: player) }
    func updateNSView(_ view: PreviewCanvasView, context: Context) {
        view.update(background: project.background, sourceSize: project.sourceSize, baked: project.usesSplitScreen,
                    backdrop: { project.previewBackdrop() })
    }
}

final class PreviewCanvasView: NSView {
    private let backdrop = CALayer()
    private let card = CALayer()
    private let cardMask = CAShapeLayer()
    private let playerLayer = AVPlayerLayer()
    private var background = VideoBackground()
    private var sourceSize = CGSize(width: 16, height: 9)
    /// The player shows the whole canvas, background included (split screen): no layers around it.
    private var baked = false
    private var backdropImage: CGImage?

    init(player: AVPlayer) {
        super.init(frame: .zero)
        wantsLayer = true
        backdrop.contentsGravity = .resize
        backdrop.masksToBounds = true
        backdrop.cornerRadius = 10
        backdrop.cornerCurve = .continuous
        card.masksToBounds = true
        card.cornerCurve = .continuous
        playerLayer.player = player
        playerLayer.videoGravity = .resize
        card.addSublayer(playerLayer)
        layer?.addSublayer(backdrop)
        layer?.addSublayer(card)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(background: VideoBackground, sourceSize: CGSize, baked: Bool, backdrop image: () -> CGImage?) {
        // The backdrop (fill, shadow, inset, auto-balance) is one picture, drawn again when the background changes
        // (or the recording's edge color has come in).
        let picture = background.isVisible && !baked ? image() : nil
        guard background != self.background || sourceSize != self.sourceSize || baked != self.baked || picture !== backdropImage else { return }
        self.background = background
        self.sourceSize = sourceSize
        self.baked = baked
        backdropImage = picture
        backdrop.contents = picture
        layoutLayers()
    }

    override func layout() {
        super.layout()
        layoutLayers()
    }

    private func layoutLayers() {
        guard sourceSize.width > 0, bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let canvas = VideoBackdrop(video: sourceSize, background: baked ? VideoBackground() : background)
        let k = min(bounds.width / canvas.size.width, bounds.height / canvas.size.height)
        let fit = CGRect(x: (bounds.width - canvas.size.width * k) / 2, y: (bounds.height - canvas.size.height * k) / 2,
                         width: canvas.size.width * k, height: canvas.size.height * k)
        let visible = background.isVisible && !baked
        backdrop.isHidden = !visible
        backdrop.frame = fit
        // The canvas (y-up, like the layers here) scaled into the view.
        let videoRect = visible
            ? CGRect(x: fit.minX + canvas.video.minX * k, y: fit.minY + canvas.video.minY * k, width: canvas.video.width * k, height: canvas.video.height * k)
            : fit
        card.frame = videoRect
        playerLayer.frame = card.bounds
        if visible, let shape = canvas.cardShape {
            // The card's shape, moved into the video layer's own coordinates.
            var t = CGAffineTransform(translationX: -canvas.video.minX * k, y: -canvas.video.minY * k).scaledBy(x: k, y: k)
            cardMask.path = shape.copy(using: &t)
            cardMask.frame = card.bounds
            card.mask = cardMask
            card.cornerRadius = 0
        } else {
            card.mask = nil
            card.cornerRadius = 10
        }
        CATransaction.commit()
    }
}

/// Studio Mode: an icon left of each timeline track (camera, zooms, video, pointer, keyboard, captions), naming it
/// in a tooltip.
private struct TimelineTrackIcons: View {
    let hasCamera: Bool
    let hasCaptions: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(white: 0x17 / 255.0)
            ForEach(VideoTimelineView.trackRows(hasCamera: hasCamera, hasCaptions: hasCaptions)) { row in
                TrackIcon(row: row).position(x: 24.5, y: row.centerY)
            }
        }
        // As wide as the rail above plus its line (49 + 1), so both lines sit at the same x at any window size.
        .frame(width: 50)
        .overlay(alignment: .trailing) { Rectangle().fill(W.line).frame(width: 1) }
    }

    /// Not a button: just the icon, with the track's name as its tooltip.
    private struct TrackIcon: View {
        let row: VideoTimelineView.TrackRow

        var body: some View {
            Image(systemName: row.symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.5))
                .frame(width: 26, height: 18)
                .contentShape(Rectangle())
                .help(row.title)
        }
    }
}

private struct TimelineHost: NSViewRepresentable {
    let timeline: VideoTimelineView
    func makeNSView(context: Context) -> NSView { timeline.scrollView }
    func updateNSView(_ view: NSView, context: Context) {}
}

// MARK: - Rail

/// Section icons (18pt, gray); the selected one sits on a 30pt blue rounded square. The scissors at the bottom
/// toggle the cut tool.
private struct VideoRail: View {
    @ObservedObject var state: VideoEditorState

    var body: some View {
        VStack(spacing: 14) {
            ForEach(VideoEditorState.Section.allCases, id: \.self) { section in
                railButton(selected: state.section == section && state.selectedZoom == nil && state.selectedCamera == nil,
                           title: section.title, help: section.title) {
                    section.icon
                } action: {
                    state.selectedZoom = nil
                    state.selectedCamera = nil
                    state.section = section
                }
            }
            Spacer()
            railButton(selected: state.scissors, title: "Cut", help: "Cut (C): click the clip to split it, drag across it to cut that part out") {
                Image(systemName: "scissors").font(.system(size: 15, weight: .medium))
            } action: { state.scissors.toggle() }
            .padding(.bottom, 14)
        }
        .padding(.top, 12)
    }

    private func railButton(selected: Bool, title: String, help: String, @ViewBuilder icon: () -> some View, action: @escaping () -> Void) -> some View {
        VideoRailButton(selected: selected, title: title, help: help, icon: AnyView(icon()), action: action)
    }
}

/// The same button as the screenshot editor's rail: on hover a light square, a white icon that grows a little;
/// pressing shrinks it.
private struct VideoRailButton: View {
    let selected: Bool
    let title: String
    let help: String
    let icon: AnyView
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            icon
                .foregroundStyle(selected || hovering ? Color.white : Color(white: 0.55))
                .scaleEffect(hovering && !selected ? 1.12 : 1)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? W.blue : Color.white.opacity(hovering ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovering)
        .animation(.easeOut(duration: 0.15), value: selected)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(title)
    }

    private struct PressStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.9 : 1)
                .animation(.spring(response: 0.2, dampingFraction: 0.65), value: configuration.isPressed)
        }
    }
}

extension VideoEditorState.Section {
    /// What the section is for (under its headline).
    var subtitle: String {
        switch self {
        case .cursor: "How the pointer looks and moves, and how clicks show."
        case .keystrokes: "Show the keys you pressed while recording."
        case .audio: "The recording's sound and its volume."
        case .captions: "Subtitles made from what's said in the recording."
        case .camera: "The webcam picture recorded with the screen."
        case .background: "Put the video on a backdrop, with padding, shadow and round corners."
        case .filters: "Give the video a color look, or the whole frame with its background."
        case .enhance: "A sharper picture and smoother motion, made on this Mac."
        case .animation: "How zooms move, and the motion blur while they do."
        }
    }

    var title: String {
        switch self {
        case .cursor: "Cursor"
        case .keystrokes: "Keystrokes"
        case .audio: "Audio"
        case .captions: "Captions"
        case .camera: "Camera"
        case .background: "Background"
        case .filters: "Filters"
        case .enhance: "Enhance"
        case .animation: "Animation"
        }
    }

    @ViewBuilder var icon: some View {
        switch self {
        case .cursor: Image(systemName: "cursorarrow.rays").font(.system(size: 15, weight: .medium))
        case .keystrokes: Image(systemName: "keyboard.fill").font(.system(size: 14))
        case .audio: Image(systemName: "speaker.wave.2.fill").font(.system(size: 14))
        case .captions: Image(systemName: "captions.bubble.fill").font(.system(size: 15))
        case .camera: Image(systemName: "video.fill").font(.system(size: 14))
        case .background: Image(systemName: "photo.fill").font(.system(size: 15))
        case .filters: Image(systemName: "camera.filters").font(.system(size: 15))
        case .enhance: Image(systemName: "wand.and.sparkles").font(.system(size: 15))
        case .animation: MotionGlyph().frame(width: 20, height: 14)
        }
    }
}

/// The motion icon: a filled circle with two speed arcs on its left.
private struct MotionGlyph: View {
    var body: some View {
        Canvas { ctx, size in
            let r = size.height / 2
            let c = CGPoint(x: size.width - r, y: r)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: 0, width: r * 2, height: r * 2)), with: .foreground)
            for (offset, width) in [(4.0, 1.6), (7.5, 1.3)] {
                var arc = Path()
                arc.addArc(center: CGPoint(x: c.x - offset, y: c.y), radius: r * 0.9, startAngle: .degrees(140), endAngle: .degrees(220), clockwise: false)
                ctx.stroke(arc, with: .foreground, style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
        }
    }
}

// MARK: - Inspector

private struct VideoInspector: View {
    @ObservedObject var project: VideoProject
    @ObservedObject var state: VideoEditorState
    let actions: VideoEditorActions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let id = state.selectedZoom, let zoom = project.zooms.first(where: { $0.id == id }) {
                    ZoomInspector(project: project, state: state, zoom: zoom, actions: actions)
                } else if let id = state.selectedCamera, let layout = project.cameraLayouts.first(where: { $0.id == id }) {
                    CameraLayoutInspector(project: project, state: state, layout: layout)
                } else {
                    switch state.section {
                    case .cursor:
                        if project.isStudio { CursorInspector(project: project) }
                        else { studioOnly("Cursor", "Cursor settings are only available for videos recorded in Studio Mode. In this recording the cursor is part of the video.") }
                    case .keystrokes:
                        if project.isStudio { KeystrokesInspector(project: project) }
                        else { studioOnly("Keystrokes", "Keystroke settings are only available for videos recorded in Studio Mode. In this recording, shown keystrokes are part of the video.") }
                    case .camera:
                        if project.isStudio { CameraInspector(project: project) }
                        else { studioOnly("Camera", "Camera settings are only available for videos recorded in Studio Mode. In this recording the camera is part of the video.") }
                    case .audio: AudioInspector(project: project)
                    case .captions: CaptionsInspector(project: project, state: state, actions: actions)
                    case .background: VideoBackgroundInspector(project: project)
                    case .filters: VideoFilterInspector(project: project, state: state)
                    case .enhance: VideoEnhanceInspector(project: project)
                    case .animation: AnimationInspector(project: project)
                    }
                }
            }
            .padding(EditorSidebar.padding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    private func studioOnly(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            EditorPanelTitle(title: title, subtitle: state.section.subtitle)
            InfoBox { Text(text) }
        }
    }
}

struct InspectorHeader: View {
    let title: String
    var value: String?
    /// A slider's value: clicking it lets the number be typed.
    var edit: (binding: Binding<Double>, range: ClosedRange<Double>, scale: Double, decimals: Int)?
    init(_ title: String, value: String? = nil) { self.title = title; self.value = value }
    /// Header of a percentage slider: "150%", typed as 150.
    init(_ title: String, percent binding: Binding<Double>, range: ClosedRange<Double>, suffix: String = "%") {
        self.title = title
        value = "\(Int((binding.wrappedValue * 100).rounded()))\(suffix)"
        edit = (binding, range, 100, 0)
    }
    /// Any typed value: `value` is what shows (e.g. "2.5°"), typed in the binding's own units.
    init(_ title: String, value: String, editing binding: Binding<Double>, range: ClosedRange<Double>, decimals: Int) {
        self.title = title
        self.value = value
        edit = (binding, range, 1, decimals)
    }
    /// A length in seconds: "2.5 s", typed as 2.5.
    init(_ title: String, seconds binding: Binding<Double>, range: ClosedRange<Double>) {
        self.title = title
        value = String(format: "%.1f s", binding.wrappedValue)
        edit = (binding, range, 1, 1)
    }
    var body: some View {
        HStack {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62))
            Spacer()
            if let value {
                Group {
                    if let edit {
                        EditableValue(text: value, value: edit.binding, range: edit.range, scale: edit.scale, decimals: edit.decimals)
                    } else { Text(value) }
                }
                .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
            }
        }
    }
}

/// A zoom's or camera action's length: common lengths to pick, and the exact seconds (click the value to type it).
struct LengthPicker: View {
    let length: Double
    let set: (Double) -> Void
    private static let presets: [Double] = [1, 2, 5, 30, 60]
    private static func title(_ seconds: Double) -> String { seconds >= 60 ? "\(Int(seconds / 60)) min" : "\(Int(seconds)) s" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Length", seconds: Binding(get: { length }, set: set), range: 0.3...3600)
            ChoiceButtons(titles: Self.presets.map { Self.title($0) }, selected: Self.presets.firstIndex { abs($0 - length) < 0.05 } ?? -1,
                          helps: Self.presets.map { "Make it \(Self.title($0)) long (it grows to the right, then to the left; never past the next one or the end)" }) {
                set(Self.presets[$0])
            }
        }
    }
}

/// A rounded #2A2A2A box with light text.
struct InfoBox<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        // The notice: gray 14pt text in a #2A2A2A box with 16pt corners.
        HStack(spacing: 10) { content }
            .font(.system(size: 14))
            .foregroundStyle(Color(white: 0.6))
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(EdgeInsets(top: 15, leading: 15, bottom: 15, trailing: 15))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(W.box))
    }
}

/// The switch: blue when on, also while the window is inactive (the system switch turns gray then).
struct BlueSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(configuration.isOn ? W.blue : Color.white.opacity(0.15))
                .frame(width: 32, height: 18)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(Color(white: 0.92)).frame(width: 20, height: 14).padding(2)
                }
                .animation(.easeOut(duration: 0.15), value: configuration.isOn)
                .onTapGesture { configuration.isOn.toggle() }
            configuration.label
        }
    }
}

/// Two-choice segmented buttons (blue = selected), 30pt tall.
struct ChoiceButtons: View {
    let titles: [String]
    let selected: Int
    var disabled: Set<Int> = []
    var helps: [String] = []
    let pick: (Int) -> Void
    var body: some View {
        HStack(spacing: 10) {
            ForEach(titles.indices, id: \.self) { i in
                Button { pick(i) } label: {
                    Text(titles[i]).font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(disabled.contains(i) ? Color(white: 0.4) : .white)
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(i == selected ? W.blue : W.box))
                        .contentShape(Rectangle())
                }
                .buttonStyle(HoverButtonStyle())
                .disabled(disabled.contains(i))
                .help(i < helps.count ? helps[i] : "")
            }
        }
    }
}

/// The inspector slider: a 6pt track, blue up to the knob and dark gray after it, a light
/// 20×15pt rounded knob, and small dots under the track (the ends, or each snap step).
struct StepSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var ticks: Int = 5
    @Environment(\.isEnabled) private var enabled
    private let knob = CGSize(width: 20, height: 15)

    var body: some View {
        GeometryReader { geo in
            let usable = geo.size.width - knob.width
            let f = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let kx = usable * min(max(f, 0), 1)
            ZStack(alignment: .topLeading) {
                Capsule().fill(Color.white.opacity(0.1)).frame(height: 6).offset(y: (knob.height - 6) / 2)
                Capsule().fill(W.blue).frame(width: kx + knob.width / 2, height: 6).offset(y: (knob.height - 6) / 2)
                ForEach(0..<ticks, id: \.self) { i in
                    Circle().fill(Color(white: 0.4)).frame(width: 2.5, height: 2.5)
                        .offset(x: knob.width / 2 - 1.25 + usable * CGFloat(i) / CGFloat(max(ticks - 1, 1)), y: knob.height + 4)
                }
                RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(Color(white: 0.9))
                    .frame(width: knob.width, height: knob.height)
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .offset(x: kx)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let p = Double(min(max((g.location.x - knob.width / 2) / max(usable, 1), 0), 1))
                var v = range.lowerBound + p * (range.upperBound - range.lowerBound)
                if let step { v = (v / step).rounded() * step }
                value = min(max(v, range.lowerBound), range.upperBound)
            })
        }
        .frame(height: knob.height + 8)
        .opacity(enabled ? 1 : 0.5)
    }
}

/// Filters: one look for the whole video by default. With several segments, selecting one on the timeline changes
/// only that one; "Apply to All Segments" gives every segment its look again.
private struct VideoFilterInspector: View {
    @ObservedObject var project: VideoProject
    @ObservedObject var state: VideoEditorState
    @State private var sample: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            EditorPanelTitle(title: "Filters", subtitle: VideoEditorState.Section.filters.subtitle)
            if project.clips.count > 1 {
                InfoBox {
                    Text(segment == nil
                         ? "Changes apply to every segment. Select a segment on the timeline to change only that one."
                         : "Changes apply to the selected segment only.")
                }
                if let i = segment {
                    Button("Apply to All Segments") {
                        var next = project.edit
                        for j in next.clips.indices { next.clips[j].filter = next.clips[i].filter }
                        project.edit = next
                    }
                    .help("Give every segment this segment's filter")
                }
            }
            FilterControls(filter: binding, sample: sample, scopeHelps: ["Only the recording", "The recording with its background"])
        }
        .task { sample = await project.still(at: 0, maxSize: CGSize(width: 240, height: 240)) }
    }

    /// The selected segment, when there are several.
    private var segment: Int? {
        guard project.clips.count > 1, let id = state.selectedClip else { return nil }
        return project.clips.firstIndex { $0.id == id }
    }

    private var binding: Binding<ImageFilter> {
        Binding(get: {
            var filter = (segment.map { project.clips[$0].filter } ?? project.clips.first?.filter) ?? ImageFilter()
            filter.scope = project.edit.filterScope
            return filter
        }, set: { value in
            var next = project.edit
            next.filterScope = value.scope
            if let i = segment { next.clips[i].filter = value } else { for j in next.clips.indices { next.clips[j].filter = value } }
            project.edit = next
        })
    }
}

private struct AudioInspector: View {
    @ObservedObject var project: VideoProject
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EditorPanelTitle(title: "Audio", subtitle: VideoEditorState.Section.audio.subtitle)
            if project.hasAudio {
                // The switch first, then the volume in a box (0–200%, 100% in the middle).
                Toggle(isOn: $project.edit.includeAudio) { Text("Include audio").font(.system(size: 13.5)).foregroundStyle(.white) }
                    .toggleStyle(.checkbox)
                    .help("Play and export the video with its sound")
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "speaker.wave.2.fill").font(.system(size: 12)).foregroundStyle(.white)
                        Text("Volume").font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62))
                        Spacer()
                        EditableValue(text: "\(Int((project.volume * 100).rounded()))%", value: $project.edit.volume, range: 0...2, scale: 100)
                            .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    }
                    StepSlider(value: $project.edit.volume, range: 0...2, ticks: 2)
                        .help("Volume of the video's sound (100% = as recorded)")
                }
                .padding(EdgeInsets(top: 13, leading: 15, bottom: 10, trailing: 15))
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(W.box))
                .opacity(project.includeAudio ? 1 : 0.45)
                .disabled(!project.includeAudio)
            } else {
                InfoBox { Text("Audio recording was disabled for this recording.") }
            }
        }
    }
}

private struct AnimationInspector: View {
    @ObservedObject var project: VideoProject
    private static let blurNames = ["Off", "Low", "Medium", "High"]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Titled like the other sections.
            EditorPanelTitle(title: "Animation", subtitle: VideoEditorState.Section.animation.subtitle)
            InspectorHeader("Motion Blur", value: Self.blurNames[project.motionBlur])
            StepSlider(value: Binding(get: { Double(project.motionBlur) }, set: { project.motionBlur = Int($0.rounded()) }),
                       range: 0...3, step: 1, ticks: 4)
                .help("How much the picture blurs while a zoom moves")
            InspectorHeader("Zoom animations").padding(.top, 16)
            ChoiceButtons(titles: ["Smooth", "Dynamic"], selected: project.zoomAnimation == .smooth ? 0 : 1,
                          helps: ["Zooms glide in and out evenly", "Zooms start and stop quickly, with a faster middle"]) {
                project.zoomAnimation = $0 == 0 ? .smooth : .dynamic
            }
        }
    }
}

/// A selected zoom: its level, "Apply Zoom Level to All", the mode and a mini preview to place the focus.
private struct ZoomInspector: View {
    @ObservedObject var project: VideoProject
    @ObservedObject var state: VideoEditorState
    /// A snapshot; edits go back by id (the zoom may be removed while this view updates).
    let zoom: VideoZoom
    let actions: VideoEditorActions

    private func edit(_ change: (inout VideoZoom) -> Void) {
        guard let i = project.zooms.firstIndex(where: { $0.id == zoom.id }) else { return }
        change(&project.zooms[i])
    }

    /// "0:03.0 – 0:05.0"
    private var span: String {
        func stamp(_ t: Double) -> String {
            let tenths = Int((t * 10).rounded())
            return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
        }
        return "\(stamp(zoom.start)) – \(stamp(zoom.end))"
    }

    private var divider: some View { Divider().overlay(W.line).padding(.vertical, 6) }

    /// Laid out like a camera action: what it is and how long, its level, where it looks, then the shared settings.
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EditorPanelTitle(title: "Zoom", subtitle: "Where this zoom looks and how far it zooms in.")
            InspectorHeader("Time", value: span)
            LengthPicker(length: zoom.end - zoom.start) { project.setLength(zoom: zoom.id, $0) }
                .padding(.top, 8)
            divider
            let level = Binding(get: { zoom.scale }, set: { v in edit { $0.scale = v } })
            InspectorHeader("Zoom level", percent: level, range: 1...4)
            StepSlider(value: level, range: 1.0...4.0, step: 0.05, ticks: 7)
                .help("How far this zoom magnifies (100–400%)")
            Button { let s = zoom.scale; for i in project.zooms.indices { project.zooms[i].scale = s } } label: {
                Text("Apply Zoom Level to All").font(.system(size: 13.5, weight: .medium)).frame(maxWidth: .infinity).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(W.box)).contentShape(Rectangle())
            }
            .buttonStyle(HoverButtonStyle())
            .help("Give every zoom this zoom level")
            divider
            InspectorHeader("Zoom mode")
            // Following the cursor needs the pointer positions a Studio Mode recording keeps.
            ChoiceButtons(titles: ["Follow Cursor", "Manual"], selected: zoom.follow && project.isStudio ? 0 : 1,
                          disabled: project.isStudio ? [] : [0],
                          helps: [project.isStudio ? "The zoom keeps the cursor in view and pans with it" : "Follow Cursor needs a video recorded in Studio Mode",
                                  "Zoom into the spot you pick below"]) { i in edit { $0.follow = i == 0 } }
            if zoom.follow && project.isStudio {
                InfoBox { Text("The zoom follows the cursor and pans when the cursor comes close to its edge.") }
                    .padding(.top, 4)
            } else {
                ZoomFocusPicker(zoom: zoom, project: project) { center in
                    edit { $0.center = center }
                }
                .padding(.top, 4)
                .help("Drag the dot to choose where the zoom looks")
            }
            divider
            // Like a camera action's "Default Camera Settings": the settings every zoom shares.
            Button {
                state.selectedZoom = nil
                state.section = .animation
            } label: {
                Text("Animation Settings").font(.system(size: 13.5, weight: .medium)).frame(maxWidth: .infinity).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(W.box)).contentShape(Rectangle())
            }
            .buttonStyle(HoverButtonStyle())
            .help("Motion blur and zoom easing for all zooms")
        }
    }
}

/// The frame (sharp, from the video itself) with the zoomed area outlined and the rest dimmed; drag the dot (or
/// click) to move the focus. Near the middle the focus snaps onto the vertical/horizontal center line, shown in red.
private struct ZoomFocusPicker: View {
    let zoom: VideoZoom
    let project: VideoProject
    let move: (CGPoint) -> Void
    @State private var image: CGImage?
    @State private var snapX = false
    @State private var snapY = false
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let size = fitted(in: geo.size)
            let origin = CGPoint(x: (geo.size.width - size.width) / 2, y: (geo.size.height - size.height) / 2)
            let box = CGSize(width: size.width / zoom.scale, height: size.height / zoom.scale)
            // The zoomed area: centered on the focus point, kept inside the frame per axis (same as the renderer).
            let target = VideoFrameRenderer.zoomTarget(zoom)
            let bx = target.minX * size.width, by = target.minY * size.height
            ZStack(alignment: .topLeading) {
                if let image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: size.width, height: size.height)
                } else {
                    Rectangle().fill(Color.black).frame(width: size.width, height: size.height)
                }
                // Dim outside the zoomed area.
                Rectangle().fill(Color.black.opacity(0.45))
                    .mask(ZStack(alignment: .topLeading) {
                        Rectangle()
                        Rectangle().frame(width: box.width, height: box.height).offset(x: bx, y: by).blendMode(.destinationOut)
                    }.compositingGroup())
                RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white, lineWidth: 1.5)
                    .frame(width: box.width, height: box.height).offset(x: bx, y: by)
                if dragging && snapX { Rectangle().fill(Color.red).frame(width: 1, height: size.height).offset(x: size.width / 2 - 0.5) }
                if dragging && snapY { Rectangle().fill(Color.red).frame(width: size.width, height: 1).offset(y: size.height / 2 - 0.5) }
                Circle().fill(Color.white).frame(width: 16, height: 16).shadow(radius: 2)
                    .offset(x: zoom.center.x * size.width - 8, y: zoom.center.y * size.height - 8)
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .offset(x: origin.x, y: origin.y)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                dragging = true
                var p = CGPoint(x: (g.location.x - origin.x) / size.width, y: (g.location.y - origin.y) / size.height)
                p = CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1))
                // Snap within 6pt of the center lines.
                snapX = abs(p.x - 0.5) * size.width < 6
                snapY = abs(p.y - 0.5) * size.height < 6
                if snapX { p.x = 0.5 }
                if snapY { p.y = 0.5 }
                move(p)
            }.onEnded { _ in dragging = false })
        }
        .frame(height: 160)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(W.box))
        .task(id: zoom.id) { image = await project.still(at: (zoom.start + zoom.end) / 2, maxSize: CGSize(width: 900, height: 600)) }
    }

    private func fitted(in box: CGSize) -> CGSize {
        let source = project.sourceSize
        guard source.width > 0 else { return box }
        let scale = min(box.width / source.width, box.height / source.height)
        return CGSize(width: source.width * scale, height: source.height * scale)
    }
}

/// The Background section: the screenshot editor's Background controls, for the video.
private struct VideoBackgroundInspector: View {
    @ObservedObject var project: VideoProject

    var body: some View {
        let bg = project.background
        BackgroundControls(target: BackgroundTarget(style: bg.isVisible ? bg.preset : nil, change: { style in
            if let style {
                var next = VideoBackground(preset: style)
                // Picking a fill under None: some padding, so it shows.
                if !next.isVisible { next.padding = 0.3 }
                project.background = next
            } else {
                // None: no padding, inset or ratio (the fill and the other sliders are kept for next time).
                var next = project.background
                next.padding = 0
                next.inset = 0
                next.ratio = .auto
                project.background = next
            }
        }, subject: "video", allowsTransparent: false, emptyFill: bg.fill, showsPercent: true))
    }
}

// MARK: - Transport

/// ‹ or ›: a click moves a little, holding it moves faster and faster, like the arrow keys.
private struct ScrubButton: View {
    let symbol: String
    let help: String
    let direction: Double
    let actions: VideoEditorActions

    var body: some View {
        Button {} label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(Style(onPress: { pressed in
            if pressed { actions.beginScrub(direction) } else { actions.endScrub() }
        }))
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAction {
            actions.beginScrub(direction)
            actions.endScrub()
        }
    }

    private struct Style: ButtonStyle {
        let onPress: (Bool) -> Void
        func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration, onPress: onPress) }
    }

    private struct Label: View {
        let configuration: ButtonStyleConfiguration
        let onPress: (Bool) -> Void
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(hovering ? Color.white : Color(white: 0.75))
                .scaleEffect(configuration.isPressed ? 0.9 : (hovering ? 1.15 : 1))
                .animation(.easeOut(duration: 0.15), value: hovering)
                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: configuration.isPressed)
                .onHover { hovering = $0 }
                .onChange(of: configuration.isPressed) { _, pressed in onPress(pressed) }
        }
    }
}

/// "00:00 / 00:05" on the left, back / play / forward in the middle, the timeline zoom slider on the right.
private struct VideoTransport: View {
    @ObservedObject var project: VideoProject
    @ObservedObject var state: VideoEditorState
    let actions: VideoEditorActions

    var body: some View {
        ZStack {
            HStack(spacing: 5) {
                Text(Self.format(state.time)).foregroundStyle(.white)
                Text("/").foregroundStyle(Color(white: 0.55))
                Text(Self.format(project.duration)).foregroundStyle(Color(white: 0.55))
                    .help("Playhead position / length of the edited video")
                Spacer()
                // One click switches the timeline between the edited and the raw frames.
                Button { state.rawFrames.toggle() } label: {
                    Image(systemName: state.rawFrames ? "photo" : "photo.badge.checkmark").font(.system(size: 13))
                        .frame(width: 26, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(TransportIconStyle(active: false))
                .help(state.rawFrames ? "The timeline shows the recording's own frames (no zooms, cursor or camera). Click for the edited frames"
                                      : "The timeline shows the edited frames (zooms, cursor, camera). Click for the raw recording")
                .padding(.trailing, 2)
                Button(action: actions.everyFrame) {
                    Image(systemName: "film").font(.system(size: 12.5))
                        .frame(width: 26, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(TransportIconStyle(active: state.timelineZoom > 0.999))
                .help(state.timelineZoom > 0.999 ? "Show the whole video" : "Every frame: one thumbnail per video frame")
                .accessibilityLabel("Every frame")
                .padding(.trailing, 4)
                HStack(spacing: 2) {
                    ScrubButton(symbol: "chevron.left", help: "Move back through the video; hold to go faster (←)", direction: -1, actions: actions)
                    ScrubButton(symbol: "chevron.right", help: "Move forward through the video; hold to go faster (→)", direction: 1, actions: actions)
                }
                .padding(.trailing, 6)
                HStack(spacing: 0) {
                    zoomStep("minus", -1, help: "Zoom out a little")
                    Slider(value: $state.timelineZoom, in: 0...1) { state.timelineZoomEditing = $0 }.controlSize(.mini).frame(width: 100).tint(Color(white: 0.4))
                        .padding(.horizontal, 2)
                        .help("Zoom the timeline in or out (⌘+ / ⌘−)")
                    zoomStep("plus", 1, help: "Zoom in a little")
                }
            }
            .font(.system(size: 13, weight: .medium).monospacedDigit())
            HStack(spacing: 34) {
                transportButton("backward.end.fill", help: "Go to start (⌘← or Home)", action: actions.toStart)
                transportButton(state.isPlaying ? "pause.fill" : "play.fill", help: state.isPlaying ? "Pause (Space or K)" : "Play (Space)", size: 19, action: actions.togglePlay)
                transportButton("forward.end.fill", help: "Go to end (⌘→ or End)", action: actions.toEnd)
            }
        }
        .padding(.horizontal, 20)
    }

    /// The − and + beside the zoom slider: a small step each click (⌘− / ⌘+ take bigger ones). They look and react
    /// like the ‹ › buttons next to them, with the whole 22 × 24 pt square clickable.
    private func zoomStep(_ symbol: String, _ direction: Double, help: String) -> some View {
        Button {
            state.timelineZoom = min(max(state.timelineZoom + direction * 0.04, 0), 1)
        } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(StepStyle())
        .help(help)
        .accessibilityLabel(help)
    }

    private struct StepStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { StepBody(configuration: configuration) }
    }

    private struct StepBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(hovering ? Color.white : Color(white: 0.75))
                .scaleEffect(configuration.isPressed ? 0.9 : (hovering ? 1.15 : 1))
                .animation(.easeOut(duration: 0.15), value: hovering)
                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }

    private func transportButton(_ symbol: String, help: String, size: CGFloat = 15, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).foregroundStyle(.white).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        // The symbols' built-in names read "Go To End" for backward.end and vice versa.
        .buttonStyle(HoverButtonStyle(lift: 1.14)).help(help).accessibilityLabel(help)
    }

    static func format(_ t: Double) -> String {
        let s = Int(max(t, 0).rounded(.down))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

/// The transport bar's small icon buttons: on hover a light rounded square behind a white icon that grows; pressing
/// squeezes it and it springs back.
struct TransportIconStyle: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View { IconBody(configuration: configuration, active: active) }

    private struct IconBody: View {
        let configuration: ButtonStyleConfiguration
        let active: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(active || hovering ? Color.white : Color(white: 0.6))
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.2 : (hovering ? 0.12 : 0))))
                .scaleEffect(configuration.isPressed ? 0.84 : (hovering ? 1.12 : 1))
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.spring(response: 0.25, dampingFraction: 0.55), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}
