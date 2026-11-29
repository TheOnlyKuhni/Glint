import AppKit
import SwiftUI

private typealias W = VideoEditorWindowController

/// What the screenshot editor's left side shows: the mode rail picks one, the sidebar holds its settings. The
/// drawing tools stay in the toolbar in every mode except Crop and Resize (they rest meanwhile).
enum AnnotateMode: CaseIterable {
    case annotate, background, filter, add, crop, resize

    var title: String {
        switch self {
        case .annotate: "Annotate"
        case .background: "Background"
        case .filter: "Filters"
        case .add: "Add Image"
        case .crop: "Crop"
        case .resize: "Resize"
        }
    }

    var symbol: String {
        switch self {
        case .annotate: "pencil.tip.crop.circle"
        case .background: "photo.artframe"
        case .filter: "camera.filters"
        case .add: "photo.badge.plus"
        case .crop: "crop"
        case .resize: "arrow.up.left.and.arrow.down.right"
        }
    }

    var help: String {
        switch self {
        case .annotate: "Annotate: color, size and style of the tool or the selected object"
        case .background: "Background (B): put the screenshot on a backdrop"
        case .filter: "Filters: a color look for the screenshot or the whole image"
        case .add: "Add Image: a screenshot or an image file on top"
        case .crop: "Crop (K): keep part of the screenshot, trim its border, straighten it or add canvas around it"
        case .resize: "Resize: make the whole screenshot bigger or smaller"
        }
    }
}

@Observable
final class AnnotateEditorModel {
    var mode: AnnotateMode = .annotate
}

// MARK: - Mode rail

/// The column of mode buttons on the far left: 18pt symbols, the selected one on a blue rounded square. Hovering a
/// button lifts it: a soft plate fades in and the symbol grows a little.
struct AnnotateModeRail: View {
    let model: AnnotateEditorModel
    let select: (AnnotateMode) -> Void

    var body: some View {
        VStack(spacing: 14) {
            ForEach(AnnotateMode.allCases, id: \.self) { mode in
                RailButton(symbol: mode.symbol, title: mode.title, help: mode.help, selected: model.mode == mode) { select(mode) }
            }
            Spacer()
        }
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(W.base)
    }
}

private struct RailButton: View {
    let symbol: String
    let title: String
    let help: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(selected || hovering ? Color.white : Color(white: 0.55))
                .scaleEffect(hovering && !selected ? 1.12 : 1)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? W.blue : Color.white.opacity(hovering ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(RailPressStyle())
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovering)
        .animation(.easeOut(duration: 0.15), value: selected)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(title)
    }
}

/// Pressing shrinks the button a little.
private struct RailPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

// MARK: - Sidebar

/// What the sidebar's controls do (the editor applies them, so undo, the selection and the canvas stay in step).
struct AnnotateSidebarActions {
    var setColor: (AnnotationColor) -> Void
    var customColor: () -> Void
    var setThickness: (Int) -> Void
    var setFontSize: (CGFloat) -> Void
    var setArrowStyle: (ArrowStyle) -> Void
    var setTextStyle: (TextStyle) -> Void
    var setRedactMode: (RedactMode) -> Void
    var setRedactTextOnly: (Bool) -> Void
    var setSpotlightShape: (SpotlightShape) -> Void
    var setCounterStyle: (CounterStyle) -> Void
    var setCounterStart: (Int) -> Void
    var setCounterSize: (CGFloat) -> Void
    var setAmount: (CGFloat) -> Void
    var setSpotlightBrightness: (CGFloat) -> Void
    var setSpotlightRest: (CGFloat) -> Void
    var setSpotlightKeepsAnnotations: (Bool) -> Void
    var setSpotlightSoftness: (CGFloat) -> Void
    var setSpotlightBorder: (Bool) -> Void
    var setHandDrawn: ((AnnotationDocument) -> Void) -> Void
    var setMagnifier: ((AnnotationDocument) -> Void) -> Void
    var setEmoji: (String) -> Void
    var setEmojiSize: (CGFloat) -> Void
    var takeScreenshot: () -> Void
    var chooseImage: () -> Void
    var setCropRatio: (CropState.Ratio) -> Void
    var setCropFill: (CropState.Fill) -> Void
    var customCropFill: () -> Void
    var setPlatformSize: (PlatformSize) -> Void
    /// Typed frame values in pixels (nil = unchanged): x, y, width, height.
    var setCropFrame: (CGFloat?, CGFloat?, CGFloat?, CGFloat?) -> Void
    var trimToContent: () -> Void
    var setStraighten: (Double) -> Void
    var cancelCrop: () -> Void
    var applyCrop: () -> Void
    var cancelResize: () -> Void
    var applyResize: () -> Void
}

struct AnnotateSidebar: View {
    let model: AnnotateEditorModel
    let doc: AnnotationDocument
    /// Crop's state while cropping, Resize's while resizing.
    let crop: () -> CropState?
    let resize: () -> CropState?
    let actions: AnnotateSidebarActions

    var body: some View {
        Group {
            switch model.mode {
            case .annotate: scrolling { AnnotateOptionsPanel(doc: doc, actions: actions) }
            case .background: BackgroundPanel(doc: doc)
            case .filter: scrolling { FilterPanel(doc: doc) }
            case .add: scrolling { AddImagePanel(actions: actions) }
            case .crop:
                if let state = crop() { CropPanel(state: state, doc: doc, imageFill: { $0.color(for: doc.baseImage) }, actions: actions) }
            case .resize:
                if let state = resize() { ResizePanel(state: state, imageFill: { $0.color(for: doc.baseImage) }, actions: actions) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(W.base)
        .environment(\.colorScheme, .dark)
    }

    private func scrolling(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            content()
                .padding(EditorSidebar.padding)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }
}

/// Filters: presets and adjustments for the screenshot, or for everything (background and annotations too).
private struct FilterPanel: View {
    let doc: AnnotationDocument
    @State private var sample: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelTitle(title: "Filters", subtitle: "Give the screenshot a color look, or the whole image with its background.")
            FilterControls(filter: Binding(get: { doc.filter }, set: { doc.changeFilter(to: $0) }), sample: sample,
                           scopeHelps: ["Only the screenshot", "The screenshot, its background and the annotations"])
        }
        .task(id: ObjectIdentifier(doc.baseImage)) { sample = FilterControls.sample(of: doc.baseImage) }
    }
}

/// The sidebar's title: the mode or tool in white, a short line of what it does under it (shared with the video editor).
private typealias PanelTitle = EditorPanelTitle

/// A square-ish choice in the sidebar's look: dark box, blue when selected, lighter while hovered.
private struct TileButton<Label: View>: View {
    let selected: Bool
    var height: CGFloat = 34
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: height)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? W.blue : (hovering ? Color(white: 0.21) : W.box)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// A sidebar section: a hairline above it, the header (gray title, value on the right), then its controls.
struct SidebarSection<Content: View>: View {
    let title: String?
    var value: String?
    /// The panel's first section: right under the panel's title, with no hairline.
    var first = false
    let content: Content

    init(_ title: String?, value: String? = nil, first: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.value = value
        self.first = first
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { InspectorHeader(title, value: value).padding(.top, 6) }
            content
        }
        .sectionBreak(line: !first)
    }
}

extension View {
    /// Starts a new group in a sidebar: a hairline above it, with even room on both sides.
    /// `line: false` for the first group under a panel's title: it follows the title directly.
    func sectionBreak(line: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if line { Rectangle().fill(W.line).frame(height: 1).padding(.top, 14).padding(.bottom, 8) } else { Color.clear.frame(height: 6) }
            self
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A drop-down in the sidebar's look: a dark box with the current choice and up/down chevrons, hover lightens it.
struct SidebarMenu<Content: View>: View {
    let title: String
    let help: String
    @ViewBuilder let content: () -> Content
    @State private var hovering = false

    var body: some View {
        Menu(content: content) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Color(white: 0.55))
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hovering ? Color(white: 0.21) : W.box))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// The bottom of Crop and Resize: the result's size (if any) over Cancel and the blue apply button.
private struct SidebarFooter: View {
    let result: String?
    let resultTitle: String
    let resultHelp: String
    let cancelHelp: String
    let cancel: () -> Void
    let applyTitle: String
    let applyHelp: String
    let apply: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            if let result {
                HStack {
                    Text(resultTitle).font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62))
                    Spacer()
                    Text(result).font(.system(size: 12.5, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                }
                .padding(.horizontal, 8)
                .help(resultHelp)
            }
            HStack(spacing: 8) {
                TileButton(selected: false, height: 32, help: cancelHelp, action: cancel) {
                    Text("Cancel").font(.system(size: 13.5, weight: .medium))
                }
                TileButton(selected: true, height: 32, help: applyHelp, action: apply) {
                    Text(applyTitle).font(.system(size: 13.5, weight: .semibold))
                }
            }
        }
        .padding(14)
        .overlay(alignment: .top) { Rectangle().fill(W.line).frame(height: 1) }
    }
}

// MARK: Annotate

/// Annotate mode: the options of the tool picked in the toolbar, or of the selected object.
struct AnnotateOptionsPanel: View {
    let doc: AnnotationDocument
    let actions: AnnotateSidebarActions

    private var tool: AnnotateTool { doc.selected.map { AnnotateTool(drawing: $0.kind) } ?? doc.tool }

    var body: some View {
        // One group per kind of setting, each under a hairline: color, size, style (with what belongs to it), extras.
        VStack(alignment: .leading, spacing: 0) {
            if let selected = doc.selected, case .image = selected.kind {
                PanelTitle(title: "Selected Image", subtitle: "Drag it to move it, drag its corners to resize it. ⌫ removes it.")
            } else {
                PanelTitle(title: doc.selected != nil ? "Selected \(tool.title)" : tool.title,
                           subtitle: doc.selected != nil ? "Changes apply to the selected object." : tool.modifierHint)
            }
            if tool == .select, doc.selected == nil {
                InfoBox { Text("Pick a tool in the toolbar to draw, or click an object to change its color, size and style.") }
                    .padding(.top, 8)
            }
            if autoRedacts { AutoRedactSection(doc: doc).sectionBreak(line: false) }
            if hasColor { colorSection.sectionBreak(line: !autoRedacts) }
            if tool == .text { fontSizeSection.sectionBreak() }
            if hasThickness { thicknessSection.sectionBreak() }
            if hasStyle {
                VStack(alignment: .leading, spacing: 10) {
                    styleSection
                    if tool == .redact { redactTextOnlySection; if doc.redactMode.hasStrength { amountSection } }
                }
                .sectionBreak(line: hasColor || autoRedacts)
            }
            if tool == .spotlight { spotlightSection.sectionBreak() }
            if tool == .magnifier { magnifierSection.sectionBreak() }
            if HandDrawn.tools.contains(tool) { handDrawnSection.sectionBreak() }
            if tool == .counter { counterSection.sectionBreak() }
            if tool == .emoji { emojiSection.sectionBreak(line: false) }
        }
    }

    private var hasColor: Bool { tool.usesColor }
    /// Redact without a selection starts with Auto Redact.
    private var autoRedacts: Bool { tool == .redact && doc.selected == nil }
    private var hasStyle: Bool { [.arrow, .text, .redact, .spotlight, .counter].contains(tool) }

    private static let emojis = ["👍", "👎", "👀", "✅", "❌", "⚠️", "❗️", "❓", "💡", "🔥", "⭐️", "❤️",
                                 "😀", "😂", "😍", "🤔", "😮", "😢", "😡", "🎉", "🙏", "👏", "💯", "🚀",
                                 "👉", "👈", "👆", "👇", "✋", "🤝", "🐛", "🔒", "🔑", "📌", "🔍", "💬"]

    /// The emoji a click places: a grid of common ones, or any other typed or picked in the field; and its size.
    private var emojiSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Emoji").padding(.top, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
                ForEach(Self.emojis, id: \.self) { emoji in
                    TileButton(selected: doc.emoji == emoji, height: 34, help: emoji) { actions.setEmoji(emoji) } label: {
                        Text(emoji).font(.system(size: 20))
                    }
                }
            }
            EmojiField(current: doc.emoji, commit: actions.setEmoji)
            let size = Binding(get: { Double(doc.emojiSize) }, set: { actions.setEmojiSize(CGFloat($0)) })
            InspectorHeader("Size", value: "\(Int(doc.emojiSize)) pt").padding(.top, 6)
            StepSlider(value: size, range: 24...240, step: 4, ticks: 5).help("How big new emoji are (drag a placed one's corners to resize it)")
        }
    }
    private var hasThickness: Bool { [.rectangle, .ellipse, .line, .arrow, .counter, .draw, .highlighter].contains(tool) }

    private static let colorNameMap: [UInt32: String] = [
        0x000000: "Black", 0xE5484A: "Red", 0xF09235: "Orange", 0xFAE24C: "Yellow", 0x70D363: "Green",
        0x66CCC1: "Teal", 0x3478F6: "Blue", 0x8254F6: "Purple", 0xEA456D: "Pink", 0xFFFFFF: "White",
    ]

    private var colorSection: some View {
        let name = Self.colorNameMap[doc.color.hex] ?? "Custom"
        return VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Color", value: name).padding(.top, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                ForEach(AnnotationColor.palette, id: \.hex) { color in
                    ColorDot(color: Color(nsColor: color.nsColor), selected: doc.color == color, help: Self.colorNameMap[color.hex] ?? "") {
                        actions.setColor(color)
                    }
                }
                let custom = !AnnotationColor.palette.contains(doc.color)
                Button(action: actions.customColor) {
                    Image(nsImage: SwatchImage.colorWheel(diameter: 26)).resizable().frame(width: 30, height: 30)
                        .overlay(Circle().strokeBorder(custom ? Color.white : .clear, lineWidth: 2).padding(-3))
                }
                .buttonStyle(.plain)
                .help("Custom color…")
            }
        }
    }

    private var fontSizeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Font size", value: "\(Int(doc.fontSize)) pt").padding(.top, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(AnnotationStyle.fontSizes, id: \.self) { size in
                    TileButton(selected: doc.fontSize == size, height: 28, help: "\(Int(size)) pt") { actions.setFontSize(size) } label: {
                        Text("\(Int(size))").font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                    }
                }
            }
        }
    }

    private var thicknessSection: some View {
        // Counters share one size; the thickness steps pick it.
        let step = tool == .counter ? doc.shownCounter.thicknessStep : doc.thickness
        let widths = AnnotationStyle.thicknesses
        return VStack(alignment: .leading, spacing: 10) {
            InspectorHeader(tool == .counter ? "Size" : "Thickness", value: tool == .counter ? nil : "\(Int(widths[min(step, widths.count - 1)])) pt")
                .padding(.top, 6)
            HStack(spacing: 6) {
                ForEach(widths.indices, id: \.self) { i in
                    TileButton(selected: i == step, height: 32, help: "\(Int(widths[i])) pt") { actions.setThickness(i) } label: {
                        Capsule().fill(Color.white).frame(width: 18, height: max(1.5, widths[i] / 2.2)).rotationEffect(.degrees(-35))
                    }
                }
            }
        }
    }

    /// Text style samples show the current color, so the styles read as they will look; black and white (which
    /// would vanish on the tiles or in the white card) show as red.
    private var sampleColor: AnnotationColor {
        doc.color.isDark || doc.color.hex == 0xFFFFFF ? AnnotationColor(hex: 0xE5484A) : doc.color
    }

    @ViewBuilder private var styleSection: some View {
        switch tool {
        case .arrow:
            VStack(alignment: .leading, spacing: 10) {
                InspectorHeader("Style", value: doc.arrowStyle.title).padding(.top, 6)
                HStack(spacing: 6) {
                    ForEach(ArrowStyle.allCases, id: \.self) { style in
                        TileButton(selected: doc.arrowStyle == style, height: 40, help: style.title) { actions.setArrowStyle(style) } label: {
                            Image(nsImage: OptionGlyph.arrowPreview(style)).renderingMode(.template)
                        }
                    }
                }
            }
        case .text:
            VStack(alignment: .leading, spacing: 10) {
                InspectorHeader("Style", value: doc.textStyle.title).padding(.top, 6)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(TextStyle.allCases, id: \.self) { style in
                        TileButton(selected: doc.textStyle == style, height: 36, help: style.title) { actions.setTextStyle(style) } label: {
                            Image(nsImage: SwatchImage.textStyleSample(style, color: sampleColor))
                        }
                    }
                }
            }
        case .redact:
            VStack(alignment: .leading, spacing: 10) {
                InspectorHeader("Mode").padding(.top, 6)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(RedactMode.allCases, id: \.self) { mode in
                        TileButton(selected: doc.redactMode == mode, height: 34, help: mode.title) { actions.setRedactMode(mode) } label: {
                            HStack(spacing: 6) {
                                Image(nsImage: OptionGlyph.redact(mode)).renderingMode(.template)
                                Text(mode.title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }
                    }
                }
            }
        case .spotlight:
            VStack(alignment: .leading, spacing: 10) {
                InspectorHeader("Shape").padding(.top, 6)
                HStack(spacing: 6) {
                    ForEach(SpotlightShape.allCases, id: \.self) { shape in
                        TileButton(selected: doc.spotlightShape == shape, height: 36, help: shape.title) { actions.setSpotlightShape(shape) } label: {
                            Image(nsImage: OptionGlyph.spotlight(shape)).renderingMode(.template)
                        }
                    }
                }
            }
        case .counter:
            VStack(alignment: .leading, spacing: 10) {
                InspectorHeader("Numbering").padding(.top, 6)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(CounterStyle.allCases, id: \.self) { style in
                        TileButton(selected: doc.shownCounter.style == style, height: 30, help: style.title) { actions.setCounterStyle(style) } label: {
                            Text(style.title).font(.system(size: 12, weight: .medium))
                        }
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    private var redactTextOnlySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Cover").padding(.top, 6)
            Toggle(isOn: Binding(get: { doc.redactTextOnly }, set: actions.setRedactTextOnly)) {
                Text("Text only").font(.system(size: 13.5)).foregroundStyle(.white)
            }
            .toggleStyle(.checkbox)
            .help("Covers only the text found inside the box; the rest stays visible. With no text found, the whole box is covered.")
        }
    }

    private var amountSection: some View {
        let binding = Binding(get: { Double(doc.redactAmount) }, set: { actions.setAmount(CGFloat($0)) })
        return VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Strength", percent: binding, range: 0...1).padding(.top, 6)
            StepSlider(value: binding, range: 0...1, ticks: 5).help("How strongly the area is obscured")
        }
    }

    /// Brightness inside the spotlight (125% by default) and of everything else; 100% leaves it as it is.
    private var spotlightSection: some View {
        let inside = Binding(get: { Double(doc.spotlightBrightness) }, set: { actions.setSpotlightBrightness(CGFloat($0)) })
        let rest = Binding(get: { Double(doc.spotlightRest) }, set: { actions.setSpotlightRest(CGFloat($0)) })
        return VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Spotlight brightness", percent: inside, range: 0.5...2).padding(.top, 6)
            StepSlider(value: inside, range: 0.5...2, step: 0.05, ticks: 7).help("Brighten or darken the spotlighted area (100% = unchanged)")
            InspectorHeader("Everything else", percent: rest, range: 0...1.5).padding(.top, 6)
            StepSlider(value: rest, range: 0...1.5, step: 0.05, ticks: 7).help("Brighten or darken the rest of the screenshot (100% = unchanged)")
            InspectorHeader("Annotations").padding(.top, 6)
            Toggle(isOn: Binding(get: { doc.spotlightKeepsAnnotations }, set: actions.setSpotlightKeepsAnnotations)) {
                Text("Exclude annotations").font(.system(size: 12.5)).foregroundStyle(.white)
            }
            .toggleStyle(.checkbox)
            .help("Arrows, text and other annotations outside the spotlight keep their brightness")
            let soft = Binding(get: { Double(doc.spotlightSoftness) }, set: { actions.setSpotlightSoftness(CGFloat($0)) })
            InspectorHeader("Soft edge", percent: soft, range: 0...1).padding(.top, 6)
            StepSlider(value: soft, range: 0...1, step: 0.05, ticks: 5).help("How gently the spotlight's edge fades into the rest (0% = a sharp edge)")
            InspectorHeader("Border").padding(.top, 6)
            Toggle(isOn: Binding(get: { doc.spotlightBorder }, set: actions.setSpotlightBorder)) {
                Text("Show border").font(.system(size: 13.5)).foregroundStyle(.white)
            }
            .toggleStyle(.checkbox)
            .help("A line around the spotlight, in the color below")
            // The border's color, right under its switch (a spotlight has no color otherwise).
            if doc.spotlightBorder { colorSection }
        }
    }

    /// The hand-drawn look for this tool (remembered per tool), its roughness, and a new sketch for the selection.
    private var handDrawnSection: some View {
        let on = doc.handDrawnTools.contains(tool)
        return VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Look").padding(.top, 6)
            Toggle(isOn: Binding(get: { on }, set: { value in
                let t = tool
                actions.setHandDrawn { doc in if value { doc.handDrawnTools.insert(t) } else { doc.handDrawnTools.remove(t) } }
            })) {
                Text("Hand-drawn").font(.system(size: 13.5)).foregroundStyle(.white)
            }
            .toggleStyle(.checkbox)
            .help("A sketched look, as if drawn with a pen")
            if on {
                InspectorHeader("Roughness")
                HStack(spacing: 6) {
                    ForEach(HandDrawn.Roughness.allCases, id: \.self) { level in
                        TileButton(selected: doc.roughness == level, height: 30, help: "\(level.title) wobble") {
                            actions.setHandDrawn { $0.roughness = level }
                        } label: {
                            Text(level.title).font(.system(size: 12, weight: .medium))
                        }
                    }
                }
                if doc.selected?.sketch != nil {
                    Button { doc.newSketch() } label: {
                        Label("New Sketch", systemImage: "shuffle").font(.system(size: 12.5, weight: .medium))
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(W.box))
                    }
                    .buttonStyle(.plain)
                    .help("Draw this shape again with a different wobble (⌘R)")
                }
            }
        }
    }

    /// Callout or in place, shape, zoom, the callout's link, and what is enlarged.
    private var magnifierSection: some View {
        let zoom = Binding(get: { Double(doc.magnifierZoom) }, set: { z in actions.setMagnifier { $0.magnifierZoom = CGFloat(z) } })
        return VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Style").padding(.top, 6)
            HStack(spacing: 6) {
                ForEach(MagnifierStyle.allCases, id: \.self) { style in
                    TileButton(selected: doc.magnifierStyle == style, height: 30, help: style.help) {
                        actions.setMagnifier { $0.magnifierStyle = style }
                    } label: {
                        Text(style.title).font(.system(size: 12, weight: .medium))
                    }
                }
            }
            InspectorHeader("Shape").padding(.top, 6)
            HStack(spacing: 6) {
                ForEach(MagnifierShape.allCases, id: \.self) { shape in
                    TileButton(selected: doc.magnifierShape == shape, height: 36, help: shape.title) {
                        actions.setMagnifier { $0.magnifierShape = shape }
                    } label: {
                        Image(systemName: shape.symbol).font(.system(size: 15, weight: .medium))
                    }
                }
            }
            InspectorHeader("Zoom", value: String(format: "%.1f×", doc.magnifierZoom)).padding(.top, 6)
            StepSlider(value: zoom, range: Double(MagnifierZoom.range.lowerBound)...Double(MagnifierZoom.range.upperBound), step: 0.25, ticks: 10)
                .help("How much the area is enlarged. You can also scroll over a selected magnifier.")
            if doc.magnifierStyle == .callout {
                InspectorHeader("Link").padding(.top, 6)
                HStack(spacing: 6) {
                    ForEach(MagnifierLink.allCases, id: \.self) { link in
                        TileButton(selected: doc.magnifierLink == link, height: 30, help: "What joins the area and its enlarged copy") {
                            actions.setMagnifier { $0.magnifierLink = link }
                        } label: {
                            Text(link.title).font(.system(size: 12, weight: .medium))
                        }
                    }
                }
            }
            InspectorHeader("Enlarged").padding(.top, 6)
            Toggle(isOn: Binding(get: { doc.magnifierIncludesAnnotations }, set: { on in actions.setMagnifier { $0.magnifierIncludesAnnotations = on } })) {
                Text("Include annotations").font(.system(size: 12.5)).foregroundStyle(.white)
            }
            .toggleStyle(.checkbox)
            .help("Arrows, text and other annotations under the area are enlarged too")
            Toggle(isOn: Binding(get: { doc.magnifierSmooth }, set: { on in actions.setMagnifier { $0.magnifierSmooth = on } })) {
                Text("Smooth").font(.system(size: 12.5)).foregroundStyle(.white)
            }
            .toggleStyle(.checkbox)
            .help("Smooth scaling for photos. Off: every pixel stays sharp, best for text and interfaces.")
        }
    }

    private var counterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Starting number").font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62))
                Spacer()
                CounterStartField(value: doc.counter.start, commit: actions.setCounterStart)
            }
            .padding(.top, 6)
            let size = Binding(get: { Double(doc.shownCounter.size) }, set: { actions.setCounterSize(CGFloat($0)) })
            InspectorHeader("Exact size", percent: size, range: 0...1).padding(.top, 6)
            StepSlider(value: size, range: 0...1, ticks: 5).help("The size of every counter (the thickness steps pick common ones)")
        }
    }
}

/// A color in the palette: a 26pt dot with a white ring when picked.
private struct ColorDot: View {
    let color: Color
    let selected: Bool
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Circle().fill(color).frame(width: 26, height: 26)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
                .padding(2)
                // Selected: a blue ring, which shows on the white swatch too.
                .overlay(Circle().strokeBorder(selected ? W.blue : (hovering ? Color.white.opacity(0.35) : .clear), lineWidth: 2.5))
                .scaleEffect(hovering && !selected ? 1.08 : 1)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovering)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Any other emoji: type or paste one, or pick it in the Character Viewer ("All Emoji…", which types into the field).
private struct EmojiField: View {
    let current: String
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField("Other emoji", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(W.box))
                .focused($focused)
                .onChange(of: draft) { _, text in
                    // The last character typed or picked is the emoji.
                    if let last = text.last, String(last) != current { commit(String(last)) }
                }
            Button {
                focused = true
                DispatchQueue.main.async { NSApp.orderFrontCharacterPalette(nil) }
            } label: {
                Text("All Emoji…").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(W.box))
            }
            .buttonStyle(.plain)
            .help("Pick any emoji in the Character Viewer")
        }
    }
}

/// The counters' starting number: applies on Return or when leaving the field.
private struct CounterStartField: View {
    let value: Int
    let commit: (Int) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $draft)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .monospacedDigit()
            .font(.system(size: 13, weight: .semibold))
            .frame(width: 54, height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(W.box))
            .focused($focused)
            .onAppear { draft = "\(value)" }
            .onChange(of: value) { _, v in draft = "\(v)" }
            .onSubmit(apply)
            .onChange(of: focused) { _, now in if !now { apply() } }
    }

    private func apply() {
        if let n = Int(draft.filter(\.isNumber)), n >= 1 { commit(n) } else { draft = "\(value)" }
    }
}

// MARK: Add

/// Add Image mode: a screenshot or an image file goes on top of the screenshot as an object.
private struct AddImagePanel: View {
    let actions: AnnotateSidebarActions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelTitle(title: "Add Image", subtitle: "Put another screenshot or an image on top of this one.")
            VStack(spacing: 10) {
                BigActionButton(symbol: "camera.viewfinder", title: "Take Screenshot", shortcut: "⇧⌘I",
                                help: "Capture an area of the screen and add it", action: actions.takeScreenshot)
                BigActionButton(symbol: "folder", title: "Choose From File…", shortcut: "⌘I",
                                help: "Add an image file", action: actions.chooseImage)
            }
            .sectionBreak(line: false)
        }
    }
}

private struct BigActionButton: View {
    let symbol: String
    let title: String
    let shortcut: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 22)
                Text(title).font(.system(size: 13.5, weight: .medium))
                Spacer()
                Text(shortcut).font(.system(size: 12)).foregroundStyle(Color(white: 0.55))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hovering ? Color(white: 0.21) : W.box))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .help(help)
    }
}

// MARK: Crop

/// Crop mode: which part of the screenshot to keep. Trim to Content first (one click), then the frame's shape (ratio or
/// an exact size in pixels, snapping), its exact position and size, Straighten, Add Canvas (room around it), and the
/// fill where the frame or the room reaches past the screenshot; at the bottom the result's size, over Cancel and Crop.
/// Rotate and Flip live in the bottom bar (they work in every mode); changing the number of pixels is Resize mode's
/// job. The grid and Trim to Content's margin are in Settings › Annotate. Explanations are tooltips.
private struct CropPanel: View {
    @Bindable var state: CropState
    let doc: AnnotationDocument
    let imageFill: (CropState.Fill) -> CGColor?
    let actions: AnnotateSidebarActions

    private static let landscape: [CropState.Ratio] = [.r4x3, .r3x2, .r16x9, .r16x10, .r191x1]
    private static let portrait: [CropState.Ratio] = [.r4x5, .r3x4, .r2x3, .r9x16]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PanelTitle(title: "Crop", subtitle: "Drag the frame or its handles to choose the part to keep. Past the screenshot's edge adds room around it.")

                    SidebarSection("Trim", first: true) {
                        TileButton(selected: false, height: 32,
                                   help: "Move the frame in to the content: plain borders such as white margins or an empty window background are left out",
                                   action: actions.trimToContent) {
                            Label("Trim to Content", systemImage: "arrow.down.right.and.arrow.up.left").font(.system(size: 12.5, weight: .medium))
                        }
                    }

                    SidebarSection("Aspect ratio") {
                        SidebarMenu(title: menuTitle, help: "The crop frame's shape (Freeform: any), or an exact size in pixels") {
                            ForEach([CropState.Ratio.freeform, .original, .square]) { ratioItem($0) }
                            Divider()
                            ForEach(Self.landscape) { ratioItem($0) }
                            Divider()
                            ForEach(Self.portrait) { ratioItem($0) }
                            Divider()
                            Toggle("Custom Ratio…", isOn: Binding(get: { state.ratio == .customRatio && state.platform == nil },
                                                                  set: { if $0 { actions.setCropRatio(.customRatio) } }))
                            Divider()
                            Menu("Exact Size") {
                                ForEach(PlatformSize.all.indices, id: \.self) { group in
                                    if group > 0 { Divider() }
                                    ForEach(PlatformSize.all[group]) { size in
                                        Toggle("\(size.title)  ·  \(size.use)", isOn: Binding(get: { state.platform == size },
                                                                                            set: { if $0 { actions.setPlatformSize(size) } }))
                                    }
                                }
                            }
                        }
                        if state.ratio == .customRatio, state.platform == nil {
                            HStack(spacing: 8) {
                                Text("Custom ratio").font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62))
                                Spacer()
                                HStack(spacing: 0) {
                                    CropRatioField(state: state, width: true)
                                    Text(verbatim: ":").font(.system(size: 13, weight: .medium)).foregroundStyle(Color(white: 0.55))
                                    CropRatioField(state: state, width: false)
                                }
                                .padding(.horizontal, 6)
                                .frame(height: 28)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(W.box))
                                .help("Aspect ratio, e.g. 16 : 9 (Return or a click elsewhere applies it; the side you edit changes)")
                            }
                            .transition(.opacity)
                        }
                        if let size = state.platform {
                            InfoBox { Text("The frame is exactly \(size.title) px of the screenshot. Nothing is scaled; to change the number of pixels, use Resize.") }
                                .transition(.opacity)
                        }
                        Toggle(isOn: $state.snapToEdges) {
                            Text("Snap to edges").font(.system(size: 13.5)).foregroundStyle(.white)
                        }
                        .toggleStyle(.checkbox)
                        .padding(.top, 2)
                        .help("The frame snaps to the screenshot's edges and middle. Hold ⌘ while dragging to stop snapping for a moment.")
                    }

                    SidebarSection("Frame") {
                        let r = state.rect, s = state.pixelScale
                        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                            GridRow {
                                PixelField(label: "X", value: r.minX * s, allowsNegative: true, help: "Left edge, in pixels from the screenshot's left (negative: past its edge)") {
                                    actions.setCropFrame($0, nil, nil, nil)
                                }
                                PixelField(label: "Y", value: r.minY * s, allowsNegative: true, help: "Top edge, in pixels from the screenshot's top (negative: past its edge)") {
                                    actions.setCropFrame(nil, $0, nil, nil)
                                }
                            }
                            GridRow {
                                PixelField(label: "W", value: r.width * s, help: "The frame's width in pixels") { actions.setCropFrame(nil, nil, $0, nil) }
                                PixelField(label: "H", value: r.height * s, help: "The frame's height in pixels") { actions.setCropFrame(nil, nil, nil, $0) }
                            }
                        }
                    }

                    SidebarSection(nil) {
                        let angle = Binding(get: { state.straighten }, set: { actions.setStraighten($0) })
                        HStack(spacing: 6) {
                            InspectorHeader("Straighten", value: String(format: "%.1f°", state.straighten), editing: angle,
                                            range: CropState.straightenRange, decimals: 1)
                            if state.straighten != 0 {
                                Button { actions.setStraighten(0) } label: {
                                    Image(systemName: "arrow.counterclockwise").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color(white: 0.62))
                                }
                                .buttonStyle(HoverButtonStyle(lift: 1.15))
                                .help("Back to 0°")
                            }
                        }
                        .padding(.top, 6)
                        StepSlider(value: angle, range: CropState.straightenRange, step: 0.1, ticks: 7)
                            .help("Turn the screenshot by any angle to level it. It grows just enough that no empty corners show.")
                    }

                    SidebarSection("Add canvas", value: state.padding.isEmpty ? nil : "+\(Int(state.padding.left + state.padding.right)) × \(Int(state.padding.top + state.padding.bottom)) px") {
                        AddCanvasFields(state: state)
                    }

                    SidebarSection("Fill", value: state.fill.isCustom ? "Custom" : state.fill.title) {
                        FillPicker(fill: state.fill, imageFill: imageFill, set: actions.setCropFill, custom: actions.customCropFill)
                            .help("What shows where the frame reaches past the screenshot, and in the canvas added around it")
                    }
                }
                .padding(EdgeInsets(top: 22, leading: 22, bottom: 16, trailing: 22))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            // What's kept, in pixels (Resize changes the number of pixels afterwards), right over the button that keeps it.
            SidebarFooter(result: "\(Int(state.croppedPixels.width.rounded())) × \(Int(state.croppedPixels.height.rounded())) px",
                          resultTitle: "Result",
                          resultHelp: state.padding.isEmpty ? "The size of the part inside the frame. To make the whole image bigger or smaller, use Resize."
                                                            : "The part inside the frame with the canvas added around it",
                          cancelHelp: "Leave Crop without changes (Esc)", cancel: actions.cancelCrop,
                          applyTitle: "Crop", applyHelp: "Keep the part inside the frame (Return)", apply: actions.applyCrop)
        }
        .animation(.easeOut(duration: 0.15), value: state.ratio == .customRatio)
        .animation(.easeOut(duration: 0.15), value: state.platform)
        .animation(.easeOut(duration: 0.15), value: state.padding.isEmpty)
    }

    private var menuTitle: String {
        if let p = state.platform { return "\(p.title)  ·  \(p.use)" }
        return state.ratio.title
    }

    private func ratioItem(_ ratio: CropState.Ratio) -> some View {
        Toggle(title(ratio), isOn: Binding(get: { state.ratio == ratio && state.platform == nil }, set: { if $0 { actions.setCropRatio(ratio) } }))
    }

    /// "16:9 · YouTube, X, LinkedIn video": where a shape is used, after it.
    private func title(_ ratio: CropState.Ratio) -> String {
        let hint = SocialRatio.hint(ratio == .square ? "1:1" : ratio.title)
        return hint.map { "\(ratio.title)  ·  \($0)" } ?? ratio.title
    }
}

extension CropState.Fill {
    var isCustom: Bool { if case .custom = self { true } else { false } }
}

/// The fill choices as dots: transparent, the screenshot's edge color (A), white, gray, black, and a custom color.
private struct FillPicker: View {
    let fill: CropState.Fill
    let imageFill: (CropState.Fill) -> CGColor?
    let set: (CropState.Fill) -> Void
    let custom: () -> Void

    private static let fills: [CropState.Fill] = [.transparent, .auto, .white, .gray, .black]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.fills, id: \.title) { f in dot(f).frame(maxWidth: .infinity) }
            Button(action: custom) {
                Image(nsImage: SwatchImage.colorWheel(diameter: 22)).resizable().frame(width: 26, height: 26)
                    .overlay(Circle().strokeBorder(fill.isCustom ? W.blue : .clear, lineWidth: 2).padding(-3))
            }
            .buttonStyle(HoverButtonStyle(lift: 1.12))
            .help("Custom color…")
            .frame(maxWidth: .infinity)
        }
    }

    private func dot(_ f: CropState.Fill) -> some View {
        let selected = fill == f
        return Button { set(f) } label: {
            Group {
                if let color = imageFill(f), let ns = NSColor(cgColor: color) {
                    Circle().fill(Color(nsColor: ns))
                } else {
                    Image(nsImage: SwatchImage.transparentCircle(diameter: 22)).resizable()
                }
            }
            .frame(width: 26, height: 26)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.5))
            .overlay(alignment: .bottomTrailing) {
                if f == .auto { Text("A").font(.system(size: 8, weight: .bold)).foregroundStyle(.white).padding(2).background(Circle().fill(Color.black.opacity(0.6))) }
            }
            .overlay(Circle().strokeBorder(selected ? W.blue : .clear, lineWidth: 2).padding(-3))
        }
        .buttonStyle(HoverButtonStyle(lift: 1.12))
        .help(f == .auto ? "Auto: the screenshot's edge color" : f.title)
    }
}

/// A labeled number box in the sidebar's look ("W 1280 px"): applies on Return or when leaving it.
private struct PixelField: View {
    let label: String
    let value: CGFloat
    var unit = "px"
    var placeholder = ""
    /// Frame X and Y may go past the screenshot's top left; sizes and room can't be negative (a "-" can't be typed).
    var allowsNegative = false
    let help: String
    let commit: (CGFloat) -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(white: 0.55))
            CropDraftField(current: placeholder.isEmpty ? CropNumber.text(value.rounded()) : "", placeholder: placeholder, width: 52,
                           allowed: allowsNegative ? CropDraftField.signedNumber : CropDraftField.number) { text in
                guard let v = CropNumber.parse(text.replacingOccurrences(of: "−", with: "-")) else { return }
                commit(allowsNegative && (text.trimmingCharacters(in: .whitespaces).hasPrefix("-") || text.hasPrefix("−")) ? -abs(v) : v)
            }
            Text(unit).font(.system(size: 11)).foregroundStyle(Color(white: 0.45))
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(W.box))
        .help(help)
    }
}

/// Crop › Add canvas: room per side, laid out like the sides of a box (top over left · link · right over bottom),
/// in pixels; nothing is scaled. Linked: one value for every side.
private struct AddCanvasFields: View {
    @Bindable var state: CropState

    var body: some View {
        let p = state.padding
        VStack(spacing: 6) {
            field("Top", p.top, \.top).frame(width: 112)
            HStack(spacing: 4) {
                field("Left", p.left, \.left)
                Button { state.padLinked.toggle() } label: {
                    Image(systemName: state.padLinked ? "link" : "xmark")
                        .font(.system(size: state.padLinked ? 11 : 9, weight: .bold))
                        .foregroundStyle(state.padLinked ? W.blue : Color(white: 0.45))
                        .frame(width: 20, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(HoverButtonStyle(lift: 1.15))
                .help(state.padLinked ? "The same room on every side (click to set each side on its own)" : "Each side on its own (click to use one value for all)")
                field("Right", p.right, \.right)
            }
            field("Bottom", p.bottom, \.bottom).frame(width: 112)
        }
        .frame(maxWidth: .infinity)
    }

    private func field(_ side: String, _ value: CGFloat, _ key: WritableKeyPath<CropState.Padding, CGFloat>) -> some View {
        PixelField(label: String(side.prefix(1)), value: value, help: "Room added at the \(side.lowercased()) of the result, in pixels, filled with the Fill below") { v in
            let v = min(max(v.rounded(), 0), 4000)
            if state.padLinked { state.padding = CropState.Padding(top: v, left: v, bottom: v, right: v) } else { state.padding[keyPath: key] = v }
        }
    }
}

/// Resize mode: how many pixels the whole screenshot has. It only ever scales: nothing is cut off and no room is added
/// (that's Crop, with its frame and Add Canvas). The current and the new size (and about how big the file gets) on top,
/// then quick sizes with Custom (width and height), Fit within, and how pixels are made; the canvas shows the result as
/// it changes. Cancel or Resize at the bottom.
private struct ResizePanel: View {
    @Bindable var state: CropState
    let imageFill: (CropState.Fill) -> CGColor?
    let actions: AnnotateSidebarActions
    @State private var fitWidth = true
    /// Custom picked (or a size no preset matches): the width and height fields show.
    @State private var customPicked = false

    private static let fitWidths: [Int] = [640, 800, 1024, 1280, 1600, 1920]
    private static let fitHeights: [Int] = [480, 720, 900, 1080]

    private var current: CGSize { CGSize(width: state.rect.width * state.pixelScale, height: state.rect.height * state.pixelScale) }
    private func pixels(_ size: CGSize) -> String { "\(Int(size.width.rounded())) × \(Int(size.height.rounded())) px" }

    /// 50%, 200%, @1x (one pixel per point), @2x (two per point).
    private var presets: [(title: String, factor: CGFloat, help: String)] {
        let s = state.pixelScale
        return [("50%", 0.5, "Half the size: a Retina screenshot at standard resolution"),
                ("200%", 2, "Twice the size"),
                ("@1x", 1 / s, "One pixel per point: how big it looked on screen, at standard resolution"),
                ("@2x", 2 / s, "Two pixels per point: Retina resolution")]
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PanelTitle(title: "Resize", subtitle: "Make the whole screenshot bigger or smaller. Nothing is cut off or added: to keep only part of it or add room around it, use Crop.")

                    SidebarSection("Size", first: true) {
                        HStack(spacing: 0) {
                            sizeSummary("Current", pixels(current), bytes: state.currentFileBytes, highlighted: false)
                            Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(white: 0.45))
                                .frame(width: 26)
                            sizeSummary("New", pixels(state.outputPixels), bytes: state.newFileBytes, highlighted: true)
                        }
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(W.box))
                        .help("The file sizes are estimates for the export format in Settings, without a background")
                        HStack(spacing: 6) {
                            ForEach(presets, id: \.title) { p in
                                TileButton(selected: !showsCustom && isPreset(p.factor), height: 30, help: p.help) {
                                    customPicked = false
                                    state.setScale(p.factor)
                                } label: {
                                    Text(p.title).font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                                }
                            }
                        }
                        TileButton(selected: showsCustom, height: 30, help: "Type the width and height, in pixels or percent") {
                            customPicked = true
                        } label: {
                            Label("Custom Size", systemImage: "character.cursor.ibeam").font(.system(size: 12.5, weight: .medium))
                        }
                        if showsCustom {
                            VStack(alignment: .leading, spacing: 8) {
                                ChoiceButtons(titles: ["Pixels", "Percent"], selected: state.outputInPercent ? 1 : 0,
                                              helps: ["Type the size in pixels", "Type the size in percent, e.g. 50% turns a Retina screenshot into standard size"]) {
                                    state.outputInPercent = $0 == 1
                                }
                                HStack(spacing: 4) {
                                    sizeField(width: true)
                                    // Linked: width and height change together, so the screenshot keeps its shape.
                                    Button { state.lockOutputRatio.toggle() } label: {
                                        Image(systemName: state.lockOutputRatio ? "link" : "xmark")
                                            .font(.system(size: state.lockOutputRatio ? 11 : 9, weight: .bold))
                                            .foregroundStyle(state.lockOutputRatio ? W.blue : Color(white: 0.45))
                                            .frame(width: 20, height: 30)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(HoverButtonStyle(lift: 1.15))
                                    .help(state.lockOutputRatio ? "Width and height change together (click to change them on their own, which stretches or squashes it)"
                                                                : "Width and height change on their own (click to keep the proportions)")
                                    sizeField(width: false)
                                }
                            }
                            .padding(.top, 2)
                            .transition(.opacity)
                        }
                    }

                    SidebarSection("Fit within") {
                        HStack(spacing: 6) {
                            SidebarMenu(title: fitWidth ? "Max width" : "Max height",
                                        help: "Make it smaller if it's wider (or taller) than this; smaller screenshots keep their size") {
                                Toggle("Max Width (no wider than)", isOn: Binding(get: { fitWidth }, set: { if $0 { fitWidth = true } }))
                                Toggle("Max Height (no taller than)", isOn: Binding(get: { !fitWidth }, set: { if $0 { fitWidth = false } }))
                                Divider()
                                ForEach(Self.fitWidths, id: \.self) { w in
                                    Button("\(w) px wide") { fitWidth = true; state.fit(within: CGFloat(w), width: true) }
                                }
                                Divider()
                                ForEach(Self.fitHeights, id: \.self) { h in
                                    Button("\(h) px tall") { fitWidth = false; state.fit(within: CGFloat(h), width: false) }
                                }
                            }
                            PixelField(label: "", value: 0, placeholder: "1280", help: fitWidth ? "The widest it may be, in pixels" : "The tallest it may be, in pixels") {
                                state.fit(within: $0, width: fitWidth)
                            }
                            .frame(width: 96)
                        }
                    }

                    SidebarSection("Pixels") {
                        let choices = CropState.Resampling.available
                        ChoiceButtons(titles: choices.map(\.title), selected: choices.firstIndex(of: state.resampling) ?? 0,
                                      helps: choices.map(\.help)) { state.resampling = choices[$0] }
                        if state.resampling == .enhance {
                            if let p = state.enhanceProgress {
                                HStack(spacing: 8) {
                                    ProgressView(value: p).controlSize(.small)
                                    Text("Enhancing…").font(.system(size: 12)).foregroundStyle(Color(white: 0.62))
                                }
                            } else if state.outputScaleX <= 1 && state.outputScaleY <= 1 {
                                Text("Enhance works when enlarging; making it smaller uses Smooth.")
                                    .font(.system(size: 12)).foregroundStyle(Color(white: 0.62)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                }
                .padding(EdgeInsets(top: 22, leading: 22, bottom: 16, trailing: 22))
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeOut(duration: 0.15), value: showsCustom)
            }
            .scrollIndicators(.never)
            SidebarFooter(result: nil, resultTitle: "", resultHelp: "",
                          cancelHelp: "Leave Resize without changes (Esc)", cancel: actions.cancelResize,
                          applyTitle: "Resize", applyHelp: "Give the screenshot the new size (Return)", apply: actions.applyResize)
        }
    }

    private func isPreset(_ factor: CGFloat) -> Bool {
        abs(state.outputScaleX - factor) < 0.0005 && abs(state.outputScaleY - factor) < 0.0005
    }

    /// The fields show for Custom, and for a size no preset gives (typed, Fit within), so it's clear where it came from.
    private var showsCustom: Bool {
        customPicked || (!presets.contains { isPreset($0.factor) } && !(state.outputScaleX == 1 && state.outputScaleY == 1))
    }

    private func sizeSummary(_ title: String, _ value: String, bytes: Int?, highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11)).foregroundStyle(Color(white: 0.55))
            Text(value).font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                .foregroundStyle(highlighted ? Color.white : Color(white: 0.75))
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(bytes.map { "≈ " + ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "…")
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(Color(white: 0.55))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sizeField(width: Bool) -> some View {
        let px = state.outputPixels
        let value = state.outputInPercent ? ((width ? state.outputScaleX : state.outputScaleY) * 100).rounded() : (width ? px.width : px.height)
        return HStack(spacing: 4) {
            Text(width ? "W" : "H").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(white: 0.55))
            CropDraftField(current: CropNumber.text(value), width: 48, allowed: CropDraftField.number) { text in
                guard let v = CropNumber.parse(text), v > 0 else { return }
                state.setOutput(v, width: width)
            }
            Text(state.outputInPercent ? "%" : "px").font(.system(size: 11)).foregroundStyle(Color(white: 0.45))
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(W.box))
        .help(width ? "The new width" : "The new height")
    }
}

/// Redact's Automatic section: one button covers everything sensitive found in the screenshot (in the mode below, as
/// one undo step); the triangle next to it opens the kinds to look for, remembered across Glint.
private struct AutoRedactSection: View {
    let doc: AnnotationDocument
    @State private var kinds = SensitiveKind.enabled
    @State private var working = false
    @State private var result: String?
    @State private var showsKinds = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Automatic").padding(.top, 6)
            HStack(spacing: 4) {
                TileButton(selected: false, height: 32,
                           help: "Covers the sensitive information found in the screenshot: \(summary). The triangle picks what is looked for.",
                           action: run) {
                    HStack(spacing: 6) {
                        if working { ProgressView().controlSize(.small) } else { Image(systemName: "wand.and.stars") }
                        Text("Redact Sensitive Info").font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
                .disabled(working || kinds.isEmpty)
                Button { showsKinds.toggle() } label: {
                    Image(systemName: "triangle.fill").font(.system(size: 7)).rotationEffect(.degrees(180))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 32)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(showsKinds ? Color(white: 0.21) : W.box))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("What Redact Sensitive Info looks for")
                // A popover, not a menu: it stays open while kinds are switched on and off (Escape or a click outside
                // closes it).
                .popover(isPresented: $showsKinds, arrowEdge: .bottom) { kindsList }
            }
            if let result {
                Text(result).font(.system(size: 12)).foregroundStyle(Color(white: 0.62))
            }
        }
        .onAppear { kinds = SensitiveKind.enabled }
    }

    private var kindsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Look For").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(SensitiveKind.allCases) { kind in
                Toggle(kind.title, isOn: Binding(get: { kinds.contains(kind) }, set: { on in
                    if on { kinds.insert(kind) } else { kinds.remove(kind) }
                    SensitiveKind.enabled = kinds
                }))
                .toggleStyle(.checkbox)
            }
            Divider().padding(.vertical, 2)
            HStack {
                Button("Select All") { kinds = Set(SensitiveKind.allCases); SensitiveKind.enabled = kinds }
                Button("Defaults") { kinds = Set(SensitiveKind.allCases.filter(\.onByDefault)); SensitiveKind.enabled = kinds }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(minWidth: 220, alignment: .leading)
    }

    private var summary: String {
        let names = SensitiveKind.allCases.filter(kinds.contains).map { $0.title.lowercased() }
        return names.isEmpty ? "nothing is picked" : names.joined(separator: ", ")
    }

    private func run() {
        working = true
        result = nil
        Task {
            let count = await doc.autoRedact(kinds)
            working = false
            result = count == 0 ? "Nothing new found to redact." : "Redacted \(count) \(count == 1 ? "place" : "places"). ⌘Z undoes it."
        }
    }
}
