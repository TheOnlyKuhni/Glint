import AppKit
import SwiftUI

private typealias W = VideoEditorWindowController

/// The Cursor section (Studio Mode): show, size, style, movement, press and ripple effects, hiding.
struct CursorInspector: View {
    @ObservedObject var project: VideoProject
    private var cursor: CursorSettings { project.edit.cursor }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EditorPanelTitle(title: "Cursor", subtitle: VideoEditorState.Section.cursor.subtitle)
            MainSwitch(title: "Show cursor", isOn: $project.edit.cursor.show, help: "Draw the cursor in the video")
            VStack(alignment: .leading, spacing: 10) {
                InspectorHeader("Size", percent: $project.edit.cursor.size, range: 0.5...3).padding(.top, 8)
                StepSlider(value: $project.edit.cursor.size, range: 0.5...3, ticks: 6)
                    .help("How big the cursor is (100% = as it was on screen)")
                InspectorHeader("Style").padding(.top, 8)
                HStack(spacing: 8) {
                    ForEach(CursorStyle.allCases, id: \.self) { style in
                        StyleTile(title: style.title, selected: cursor.style == style, help: Self.help(style)) {
                            CursorPreview(style: style, project: project)
                        } pick: { project.edit.cursor.style = style }
                    }
                }
                InspectorHeader("Movement").padding(.top, 8)
                ChoiceButtons(titles: ["Natural", "Smooth"], selected: cursor.movement == .natural ? 0 : 1,
                              helps: ["The cursor moves as it did while recording, without jitter", "The cursor glides calmly from place to place"]) {
                    project.edit.cursor.movement = $0 == 0 ? .natural : .smooth
                }
                Divider().overlay(W.line).padding(.vertical, 6)
                Check(title: "Press animation", isOn: $project.edit.cursor.pressEffect, help: "The cursor shrinks a little while a button is held")
                Check(title: "Ripple animation", isOn: $project.edit.cursor.ripple.animation(.easeOut(duration: 0.15)),
                      help: "A ring spreads out from every click")
                if cursor.ripple { rippleOptions.transition(.opacity) }
                Check(title: "Hide cursor when not moving", isOn: $project.edit.cursor.hideWhenIdle,
                      help: "The cursor fades out after 1.5 s without moving and comes back when it moves")
                Check(title: "Hide cursor when typing", isOn: $project.edit.cursor.hideWhenTyping,
                      help: "The cursor hides from the first key press until the mouse moves again")
            }
            .disabled(!cursor.show)
            .opacity(cursor.show ? 1 : 0.45)
        }
    }

    private static func help(_ style: CursorStyle) -> String {
        switch style {
        case .system: "The cursors exactly as they looked while recording"
        case .bold: "A black arrow with a white outline"
        case .light: "A white arrow with a dark outline"
        case .touch: "A soft dot, like a finger on a touch screen"
        }
    }

    /// Color dots and Outline / Filled, in a box under the checkbox.
    private var rippleOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Color", value: cursor.rippleColor.title)
            HStack(spacing: 9) {
                ForEach(RippleColor.allCases, id: \.self) { color in
                    Button { project.edit.cursor.rippleColor = color } label: {
                        Circle().fill(Color(nsColor: color.color)).frame(width: 19, height: 19)
                            .overlay(Circle().strokeBorder(cursor.rippleColor == color ? W.blue : .clear, lineWidth: 2).padding(-3))
                    }
                    .buttonStyle(HoverButtonStyle())
                    .help(color.title)
                }
            }
            InspectorHeader("Style").padding(.top, 4)
            ChoiceButtons(titles: ["Outline", "Filled"], selected: cursor.rippleFilled ? 1 : 0,
                          helps: ["A ring", "A filled circle"]) { project.edit.cursor.rippleFilled = $0 == 1 }
        }
        .padding(EdgeInsets(top: 13, leading: 15, bottom: 13, trailing: 15))
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(W.box))
    }
}

/// The Keystrokes section (Studio Mode): show, size, dark / light, position, which keys.
struct KeystrokesInspector: View {
    @ObservedObject var project: VideoProject
    private var keys: KeystrokeSettings { project.edit.keystrokes }

    /// The shortcuts and special keys pressed in this recording, once each (offered to hide).
    private var recordedShortcuts: [ExcludedKey] {
        var seen = Set<ExcludedKey>()
        var result: [ExcludedKey] = []
        for key in project.studio?.keys ?? [] {
            let flags = NSEvent.ModifierFlags(rawValue: key.flags)
            guard !flags.isDisjoint(with: [.command, .option, .control]) || (key.code != 49 && KeyLabel.special(key.code) != nil) else { continue }
            let excluded = ExcludedKey(code: key.code, flags: key.flags, chars: key.chars)
            if seen.insert(excluded).inserted { result.append(excluded) }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EditorPanelTitle(title: "Keystrokes", subtitle: VideoEditorState.Section.keystrokes.subtitle)
            if let studio = project.studio, !studio.keysRecorded {
                InfoBox { Text("Keystrokes weren't recorded: Glint needs the Input Monitoring permission (System Settings → Privacy & Security).") }
            } else if project.studio?.keys.isEmpty ?? true {
                InfoBox { Text("No keystrokes were captured in this video.") }
            } else {
                MainSwitch(title: "Show keystrokes", isOn: $project.edit.keystrokes.show, help: "Show the keys you pressed in the video")
                VStack(alignment: .leading, spacing: 10) {
                    InspectorHeader("Size", percent: $project.edit.keystrokes.size, range: 0.5...2).padding(.top, 8)
                    StepSlider(value: $project.edit.keystrokes.size, range: 0.5...2, ticks: 7)
                        .help("How big the keystroke labels are")
                    InspectorHeader("Style").padding(.top, 8)
                    ChoiceButtons(titles: ["Dark", "Light"], selected: keys.light ? 1 : 0,
                                  helps: ["White keys on a dark label", "Dark keys on a light label"]) { project.edit.keystrokes.light = $0 == 1 }
                    InspectorHeader("Position", value: keys.position.title).padding(.top, 8)
                    PositionPicker(options: [.topLeft, .topRight, .bottomLeft, .bottom, .bottomRight], selected: keys.position,
                                   spot: CGSize(width: 38, height: 13)) { project.edit.keystrokes.position = $0 }
                    InspectorHeader("Show").padding(.top, 8)
                    let filters = KeystrokeFilter.allCases
                    ChoiceButtons(titles: filters.map(\.title), selected: filters.firstIndex(of: keys.filter) ?? 0,
                                  helps: filters.map(\.help)) { project.edit.keystrokes.filter = filters[$0] }
                    InspectorHeader("Never show").padding(.top, 8)
                    ExcludedKeysEditor(keys: $project.edit.keystrokes.excluded, suggestions: recordedShortcuts)
                    Button {
                        project.edit.keystrokes.filter = KeystrokeFilter.setting
                        project.edit.keystrokes.excluded = ExcludedKey.setting
                    } label: {
                        Text("Use Glint Settings").font(.system(size: 13.5, weight: .medium)).frame(maxWidth: .infinity).frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(W.box)).contentShape(Rectangle())
                    }
                    .buttonStyle(HoverButtonStyle())
                    .padding(.top, 8)
                    .help("Show and hide keys like Settings → Recording → Keystrokes (what new Studio recordings start with)")
                }
                .disabled(!keys.show)
                .opacity(keys.show ? 1 : 0.45)
            }
        }
    }
}

/// The Camera section (Studio Mode): show, size, shape, corner, mirror, shrink while zoomed.
struct CameraInspector: View {
    @ObservedObject var project: VideoProject
    private var camera: CameraSettings { project.edit.camera }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EditorPanelTitle(title: "Camera", subtitle: VideoEditorState.Section.camera.subtitle)
            if project.hasCamera {
                InfoBox { Text("The default camera. Camera actions on the timeline change it for a while: full size, resized, split or hidden.") }
            }
            if !project.hasCamera {
                InfoBox { Text("Camera recording was disabled for this recording.") }
            } else {
                MainSwitch(title: "Show camera", isOn: $project.edit.camera.show, help: "Show the camera in the video")
                VStack(alignment: .leading, spacing: 10) {
                    InspectorHeader("Layout").padding(.top, 8)
                    ChoiceButtons(titles: ["Bubble", "Split Screen"], selected: camera.splitScreen ? 1 : 0,
                                  helps: ["The camera floats in a corner of the video",
                                          "The camera takes one side of the frame and the screen the rest (for vertical videos, pick 9:16 under Background)"]) {
                        project.edit.camera.splitScreen = $0 == 1
                    }
                    if camera.splitScreen {
                        SplitControls(split: camera.split) { project.edit.camera.split = $0 }
                        Divider().overlay(W.line).padding(.vertical, 6)
                        Check(title: "Flip camera", isOn: $project.edit.camera.flip, help: "Mirror the camera picture, like a mirror")
                    }
                }
                .disabled(!camera.show)
                .opacity(camera.show ? 1 : 0.45)
                if !camera.splitScreen {
                VStack(alignment: .leading, spacing: 10) {
                    InspectorHeader("Size", percent: $project.edit.camera.size, range: 0.5...2).padding(.top, 8)
                    StepSlider(value: $project.edit.camera.size, range: 0.5...2, ticks: 7)
                        .help("How big the camera is (100% = the recorder's Medium)")
                    InspectorHeader("Shape").padding(.top, 8)
                    CameraShapePicker(selected: camera.shape) { project.edit.camera.shape = $0 }
                    InspectorHeader("Position", value: camera.position.title).padding(.top, 8)
                    PositionPicker(options: [.topLeft, .topRight, .bottomLeft, .bottomRight], selected: camera.position,
                                   spot: CGSize(width: 18, height: 18), round: camera.shape == 0) { project.edit.camera.position = $0 }
                    Divider().overlay(W.line).padding(.vertical, 6)
                    Check(title: "Flip camera", isOn: $project.edit.camera.flip, help: "Mirror the camera picture, like a mirror")
                    Check(title: "Shrink camera on zoom", isOn: $project.edit.camera.shrinkOnZoom,
                          help: "The camera gets smaller while the video is zoomed in")
                }
                .disabled(!camera.show)
                .opacity(camera.show ? 1 : 0.45)
                }
            }
        }
    }
}

/// A selected camera action (Studio Mode): full size, resized (its own size, shape, corner) or hidden.
struct CameraLayoutInspector: View {
    @ObservedObject var project: VideoProject
    @ObservedObject var state: VideoEditorState
    /// A snapshot; edits go back by id (the action may be removed while this view updates).
    let layout: CameraLayout

    private func edit(_ change: (inout CameraLayout) -> Void) {
        guard let i = project.cameraLayouts.firstIndex(where: { $0.id == layout.id }) else { return }
        change(&project.cameraLayouts[i])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let kinds = CameraLayout.Kind.allCases
            EditorPanelTitle(title: "Camera Action", subtitle: "What the camera does during this part of the video.")
            InspectorHeader("Action")
            ChoiceButtons(titles: kinds.map(\.shortTitle), selected: kinds.firstIndex(of: layout.kind) ?? 0,
                          helps: ["The camera fills the whole video", "The camera gets its own size, shape and corner here",
                                  "The camera takes one side of the frame and the screen the rest", "No camera here"]) { i in edit { $0.kind = kinds[i] } }
            LengthPicker(length: layout.end - layout.start) { project.setLength(cameraAction: layout.id, $0) }
                .padding(.top, 8)
            if layout.kind == .bubble {
                let size = Binding(get: { layout.size }, set: { v in edit { $0.size = v } })
                InspectorHeader("Size", percent: size, range: 0.5...2).padding(.top, 8)
                StepSlider(value: size, range: 0.5...2, ticks: 7)
                    .help("How big the camera is here (100% = the recorder's Medium)")
                InspectorHeader("Shape").padding(.top, 8)
                CameraShapePicker(selected: layout.shape) { shape in edit { $0.shape = shape } }
                InspectorHeader("Position", value: layout.position.title).padding(.top, 8)
                PositionPicker(options: [.topLeft, .topRight, .bottomLeft, .bottomRight], selected: layout.position,
                               spot: CGSize(width: 18, height: 18), round: layout.shape == 0) { corner in edit { $0.position = corner } }
            } else if layout.kind == .split {
                SplitControls(split: layout.split) { split in edit { $0.split = split } }
            }
            InfoBox {
                Text(layout.kind == .full ? "While this action lasts, the camera fills the video. Afterwards the default camera settings apply again."
                     : layout.kind == .hidden ? "While this action lasts, the camera is hidden. Afterwards the default camera settings apply again."
                     : layout.kind == .split ? "While this action lasts, the camera and the screen share the frame. Afterwards the default camera settings apply again."
                     : "While this action lasts, the camera has this size, shape and position. Afterwards the default camera settings apply again.")
            }
            .padding(.top, 4)
            if !project.edit.camera.show {
                InfoBox { Text("The camera is turned off in the Camera section, so it doesn't show anywhere.") }
            }
            Button {
                state.selectedCamera = nil
                state.section = .camera
            } label: {
                Text("Default Camera Settings").font(.system(size: 13.5, weight: .medium)).frame(maxWidth: .infinity).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(W.box)).contentShape(Rectangle())
            }
            .buttonStyle(HoverButtonStyle())
            .padding(.top, 14)
            .help("How the camera looks wherever no camera action is set: show, size, shape, corner, flip")
        }
    }
}

/// The recorder's four camera shapes as buttons; the selected one is blue.
private struct CameraShapePicker: View {
    let selected: Int
    let pick: (Int) -> Void
    private static let shapes: [(symbol: String, help: String)] = [
        ("circle.fill", "Circle"), ("square.fill", "Square"), ("rectangle.fill", "Rectangle"), ("rectangle.portrait.fill", "Vertical"),
    ]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Self.shapes.indices, id: \.self) { i in
                Button { pick(i) } label: {
                    Image(systemName: Self.shapes[i].symbol).font(.system(size: 14))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected == i ? W.blue : W.box))
                        .contentShape(Rectangle())
                }
                .buttonStyle(HoverButtonStyle())
                .help(Self.shapes[i].help)
            }
        }
    }
}

// MARK: - Shared controls

/// The section's main switch (the controls under it apply only while it's on).
private struct MainSwitch: View {
    let title: String
    @Binding var isOn: Bool
    let help: String
    var body: some View {
        Toggle(isOn: $isOn) { Text(title).font(.system(size: 13.5)).foregroundStyle(.white) }
            .toggleStyle(BlueSwitch())
            .help(help)
    }
}

private struct Check: View {
    let title: String
    @Binding var isOn: Bool
    let help: String
    var body: some View {
        Toggle(isOn: $isOn) { Text(title).font(.system(size: 13)).foregroundStyle(.white) }
            .toggleStyle(BlueSwitch())
            .help(help)
    }
}

/// A style choice: a picture in a #2A2A2A tile (blue ring when selected) with its name under it.
struct StyleTile<Content: View>: View {
    let title: String
    let selected: Bool
    let help: String
    @ViewBuilder let content: Content
    let pick: () -> Void
    var body: some View {
        Button(action: pick) {
            VStack(spacing: 5) {
                content
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(W.box))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(selected ? W.blue : .clear, lineWidth: 2).padding(-3))
                Text(title).font(.system(size: 11)).foregroundStyle(selected ? Color.white : Color(white: 0.62))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle())
        .help(help)
    }
}

/// The arrow in a cursor style: the recorded macOS arrow, or Glint's drawing.
private struct CursorPreview: View {
    let style: CursorStyle
    let project: VideoProject
    var body: some View {
        // Trimmed to the drawn pixels and shown at one height: the recorded macOS arrow sits in a large transparent
        // picture, so at its own size it looked much smaller than Glint's drawings.
        if let image, let picture = Self.trimmed(image.picture) {
            Image(decorative: picture, scale: image.scale).resizable().interpolation(.high)
                .aspectRatio(contentMode: .fit).frame(height: style == .touch ? 20 : 24)
        }
    }

    /// `image` cropped to its clearly visible pixels (alpha above ~15%, so soft shadows don't count).
    private static func trimmed(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let pixels = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where pixels[(y * w + x) * 4 + 3] > 40 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return image }
        return image.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
    }

    private var image: (picture: CGImage, scale: CGFloat)? {
        if style == .system {
            // The recorded arrow (2× pictures), else today's system arrow.
            if let studio = project.studio, let i = studio.cursors.firstIndex(where: { $0.type == .arrow }), i < project.cursorImages.count,
               let picture = project.cursorImages[i] {
                return (picture, CGFloat(picture.width) / max(studio.cursors[i].width, 1))
            }
            return NSCursor.arrow.image.cgImage(forProposedRect: nil, context: nil, hints: nil).map { ($0, 2) }
        }
        return StyledCursor.make(style).map { ($0.image, CGFloat($0.image.width) / $0.size.width) }
    }
}

/// A small frame with the spots something can sit in; the selected one is blue.
private struct PositionPicker: View {
    let options: [OverlayCorner]
    let selected: OverlayCorner
    let spot: CGSize
    var round = false
    let pick: (OverlayCorner) -> Void

    var body: some View {
        GeometryReader { geo in
            let inset: CGFloat = 10
            ZStack(alignment: .topLeading) {
                ForEach(options, id: \.self) { option in
                    let origin = position(option, in: geo.size, inset: inset)
                    Button { pick(option) } label: {
                        RoundedRectangle(cornerRadius: round ? spot.height / 2 : 4, style: .continuous)
                            .fill(option == selected ? W.blue : Color.white.opacity(0.14))
                            .frame(width: spot.width, height: spot.height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverButtonStyle())
                    .help(option.title)
                    .offset(x: origin.x, y: origin.y)
                }
            }
        }
        .frame(height: 92)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(W.box))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(W.line, lineWidth: 1))
    }

    private func position(_ option: OverlayCorner, in size: CGSize, inset: CGFloat) -> CGPoint {
        let right = size.width - inset - spot.width, bottom = size.height - inset - spot.height
        return switch option {
        case .topLeft: CGPoint(x: inset, y: inset)
        case .topRight: CGPoint(x: right, y: inset)
        case .bottomLeft: CGPoint(x: inset, y: bottom)
        case .bottom: CGPoint(x: (size.width - spot.width) / 2, y: bottom)
        case .bottomRight: CGPoint(x: right, y: bottom)
        }
    }
}

/// Split screen's options, laid out like the bubble's: where the camera sits (a picture to click), how much of the
/// frame it takes (a menu), how the screen fits the rest, and, when the screen is shrunk, the bars' color.
struct SplitControls: View {
    let split: CameraSplit
    let change: (CameraSplit) -> Void

    private func edit(_ body: (inout CameraSplit) -> Void) { var s = split; body(&s); change(s) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorHeader("Position", value: split.side.title).padding(.top, 8)
            SplitSidePicker(selected: split.side) { side in edit { $0.side = side } }
            InspectorHeader("Camera size").padding(.top, 8)
            Picker("", selection: Binding(get: { split.size }, set: { size in edit { $0.size = size } })) {
                ForEach(CameraSplit.Size.allCases, id: \.self) { Text($0.menuTitle).tag($0) }
            }
            .labelsHidden()
            .help("How much of the frame the camera takes")
            InspectorHeader("Screen").padding(.top, 8)
            ChoiceButtons(titles: CameraSplit.Screen.allCases.map(\.title), selected: split.screen == .crop ? 0 : 1,
                          helps: ["The screen fills its part; what doesn't fit is cut off, following the cursor",
                                  "The whole screen shows, smaller, with bars where the shapes differ"]) { i in
                edit { $0.screen = i == 0 ? .crop : .shrink }
            }
            if split.screen == .shrink {
                InspectorHeader("Bars next to the screen").padding(.top, 8)
                ForEach([BackgroundPalette.colorsDark, BackgroundPalette.colorsLight], id: \.self) { row in
                    HStack(spacing: 9) {
                        ForEach(row, id: \.self) { hex in
                            Button { edit { $0.barsColor = hex; $0.barsBlurred = false; $0.barsAuto = false } } label: {
                                Circle().fill(Color(nsColor: BackgroundPalette.nsColor(hex))).frame(width: 19, height: 19)
                                    .overlay(Circle().strokeBorder(!split.barsBlurred && !split.barsAuto && split.barsColor == hex ? W.blue : .clear,
                                                                   lineWidth: 2).padding(-3))
                            }
                            .buttonStyle(HoverButtonStyle(lift: 1.18))
                            .help("Bars in this color")
                        }
                    }
                }
                // Instead of a color from the rows above (none of the two is blue then).
                ChoiceButtons(titles: ["Blur", "Auto Color"], selected: split.barsBlurred ? 0 : split.barsAuto ? 1 : -1,
                              helps: ["A blurred copy of the screen fills the bars",
                                      "The color found most along the recording's edges, like the screenshot Background tool's inset"]) { i in
                    edit { $0.barsBlurred = i == 0; $0.barsAuto = i == 1 }
                }
                .padding(.top, 2)
            }
        }
    }
}

/// Split screen's side, like the bubble's position picker: a spot on each edge of a small frame; the selected one is blue.
private struct SplitSidePicker: View {
    let selected: CameraSplit.Side
    let pick: (CameraSplit.Side) -> Void

    var body: some View {
        GeometryReader { geo in
            let inset: CGFloat = 10, long: CGFloat = 46, short: CGFloat = 16
            ZStack(alignment: .topLeading) {
                ForEach(CameraSplit.Side.allCases, id: \.self) { side in
                    let size = side.isVertical ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
                    let origin: CGPoint = switch side {
                    case .top: CGPoint(x: (geo.size.width - size.width) / 2, y: inset)
                    case .bottom: CGPoint(x: (geo.size.width - size.width) / 2, y: geo.size.height - inset - size.height)
                    case .left: CGPoint(x: inset, y: (geo.size.height - size.height) / 2)
                    case .right: CGPoint(x: geo.size.width - inset - size.width, y: (geo.size.height - size.height) / 2)
                    }
                    Button { pick(side) } label: {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(side == selected ? W.blue : Color.white.opacity(0.14))
                            .frame(width: size.width, height: size.height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverButtonStyle())
                    .help("Camera at the \(side.rawValue)")
                    .offset(x: origin.x, y: origin.y)
                }
            }
        }
        .frame(height: 92)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(W.box))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(W.line, lineWidth: 1))
    }
}
