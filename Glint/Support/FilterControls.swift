import SwiftUI

/// The Filters controls of Annotate and the video editor: what the filter covers, the presets (as previews of
/// `sample`), and the adjustments under "Adjust" (hidden until opened). A preset is a set of adjustment values:
/// changing a value makes the look Custom, or the preset it now matches.
struct FilterControls: View {
    @Binding var filter: ImageFilter
    /// A small picture the preset previews are made of.
    let sample: CGImage?
    /// Tooltips of "Capture" and "Everything".
    let scopeHelps: [String]
    @State private var previews: [ImageFilter.Preset: CGImage] = [:]
    @State private var showsAdjust = false
    /// The saved presets, read live: saving or deleting one in either editor shows in the other at once.
    @AppStorage(FilterPresets.key) private var savedData = Data()
    private var saved: [FilterPresets.Saved] { (try? JSONDecoder().decode([FilterPresets.Saved].self, from: savedData)) ?? [] }

    private static let blue = Color(.displayP3, red: 0x34 / 255.0, green: 0x78 / 255.0, blue: 0xF6 / 255.0)
    private static let box = Color(red: 0x2A / 255.0, green: 0x2A / 255.0, blue: 0x2A / 255.0)
    private static let tints: [UInt32] = [0x2F7BEA, 0x1FB5A8, 0x7B4DE0, 0xE0458F, 0xF08A24, 0x3BAA4F]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // None and the saved presets side by side, like Background.
            HStack(spacing: 8) {
                noneButton
                SidebarMenu(title: "Presets", help: "Apply, save or delete filter presets (shared by both editors)") { presetMenu }
                    .frame(width: 104)
            }
            VStack(alignment: .leading, spacing: 8) {
                EditorSubheading("Scope")
                ChoiceButtons(titles: ["Capture", "Everything"], selected: filter.scope == .content ? 0 : 1, helps: scopeHelps) {
                    filter.scope = $0 == 0 ? .content : .everything
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                EditorSubheading("Looks")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                    ForEach(ImageFilter.Preset.allCases.filter { $0 != .none }, id: \.self) { preset in tile(preset) }
                }
            }
            if filter.preset != .none {
                FilterSlider(title: "Strength", value: Binding(get: { filter.strength }, set: { k in
                    var next = filter
                    next.setStrength(k)
                    filter = next
                }), range: 0...1, neutral: 1)
                .help("How strongly the look applies (moving it makes the look Custom)")
            }
            VStack(alignment: .leading, spacing: 14) {
                Button { withAnimation(.easeOut(duration: 0.15)) { showsAdjust.toggle() } } label: {
                    HStack(spacing: 5) {
                        EditorSubheading("Adjust")
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Color(white: 0.62))
                            .rotationEffect(.degrees(showsAdjust ? 0 : -90))
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(showsAdjust ? "Hide the adjustments" : "Light, color and effects, one by one")
                if showsAdjust { adjustSections }
            }
        }
        .task(id: sample.map(ObjectIdentifier.init)) { makePreviews() }
        .onChange(of: filter.adjustments) { _, value in
            previews[.custom] = sample.map { ImageFilter(adjustments: value).apply($0) }
        }
    }

    private func tile(_ preset: ImageFilter.Preset) -> some View {
        let selected = filter.preset == preset
        return Button {
            filter.pick(preset)
            // Custom opens the adjustments; another preset leaves them as they are.
            if preset == .custom { withAnimation(.easeOut(duration: 0.15)) { showsAdjust = true } }
        } label: {
            VStack(spacing: 5) {
                // A fixed-size box the preview fills (cropped), so wide or tall samples never spill into their neighbors.
                Color.clear
                    .frame(height: 46).frame(maxWidth: .infinity)
                    .overlay {
                        if let image = previews[preset] { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                        else { Color.gray.opacity(0.3) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(selected ? Self.blue : .clear, lineWidth: 2).padding(-3))
                Text(preset.title).font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.white : Color(white: 0.7))
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle())
        .help(preset == .custom ? "Your own adjustments, starting from the current look" : preset == .none ? "No filter" : "\(preset.title) filter")
    }

    private var noneButton: some View {
        Button { filter.pick(.none) } label: {
            Text("None").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Self.box))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(filter.preset == .none ? Self.blue : .clear, lineWidth: 2))
                .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle())
        .help("No filter")
    }

    @ViewBuilder private var presetMenu: some View {
        let saved = saved
        if saved.isEmpty { Text("No presets yet") }
        ForEach(Array(saved.enumerated()), id: \.offset) { _, preset in
            Button(preset.name) {
                var next = filter
                next.apply(preset.adjustments)
                next.scope = preset.scope
                filter = next
            }
        }
        Divider()
        Button("Save Current Filter as Preset…") { FilterPresets.save(filter) }.disabled(filter.isIdentity)
        if !saved.isEmpty {
            Menu("Delete Preset") {
                ForEach(Array(saved.enumerated()), id: \.offset) { i, preset in
                    Button(preset.name) { FilterPresets.confirmDelete(i) }
                }
            }
        }
    }

    /// Light, Color and Effects, like a photo editor's basic adjustments.
    @ViewBuilder private var adjustSections: some View {
        group("Light") {
            FilterSlider(title: "Exposure", value: adjustment(\.exposure), range: -1...1).help("Brighter or darker overall")
            FilterSlider(title: "Contrast", value: adjustment(\.contrast), range: -1...1).help("More or less difference between light and dark")
            FilterSlider(title: "Highlights", value: adjustment(\.highlights), range: -1...1).help("The bright parts: lower brings back detail")
            FilterSlider(title: "Shadows", value: adjustment(\.shadows), range: -1...1).help("The dark parts: higher opens them up")
        }
        group("Color") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Color Profile").font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62))
                HStack(spacing: 6) {
                    ForEach(ImageFilter.Profile.allCases, id: \.self) { profile in
                        let selected = filter.adjustments.profile == profile
                        Button { adjustment(\.profile).wrappedValue = profile } label: {
                            Text(profile.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity).frame(height: 28)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Self.blue : Self.box))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(HoverButtonStyle())
                        .help("Color temperature: \(profile.title.lowercased())")
                    }
                }
            }
            FilterSlider(title: "Saturation", value: adjustment(\.saturation), range: -1...1).help("All colors stronger or paler")
            FilterSlider(title: "Vibrance", value: adjustment(\.vibrance), range: -1...1).help("Pale colors stronger, already strong ones (and skin) spared")
            FilterSlider(title: "Hue", value: adjustment(\.hue), range: -1...1).help("Turns every color around the color wheel")
        }
        group("Effects") {
            FilterSlider(title: "Sharpness", value: adjustment(\.sharpness), range: 0...1).help("Crisper edges")
            FilterSlider(title: "Sepia", value: adjustment(\.sepia), range: 0...1).help("An old-photo brown tone")
            VStack(alignment: .leading, spacing: 10) {
                Text("Tint").font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62))
                HStack(spacing: 9) {
                    ForEach(Self.tints, id: \.self) { hex in tintButton(hex) }
                    Button {
                        ColorPanelBridge.shared.open { adjustment(\.tint).wrappedValue = AnnotationColor($0).hex }
                    } label: {
                        Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                            .frame(width: 19, height: 19)
                    }
                    .buttonStyle(HoverButtonStyle(lift: 1.18)).help("Any tint color")
                }
                FilterSlider(title: "Tint Amount", value: adjustment(\.tintAmount), range: 0...1).help("How much of the tint color is laid over the picture")
            }
        }
    }

    /// A group of adjustments under its subheading (white, a little bigger than a slider's title).
    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).padding(.top, 4)
            content()
        }
    }

    private func tintButton(_ hex: UInt32) -> some View {
        let a = filter.adjustments
        return Button {
            var next = filter
            next.change { $0.tint = hex; if $0.tintAmount == 0 { $0.tintAmount = 0.35 } }
            filter = next
        } label: {
            Circle().fill(Color(nsColor: BackgroundPalette.nsColor(hex))).frame(width: 19, height: 19)
                .overlay(Circle().strokeBorder(a.tintAmount > 0 && a.tint == hex ? Self.blue : .clear, lineWidth: 2).padding(-3))
        }
        .buttonStyle(HoverButtonStyle(lift: 1.18))
        .help("Tint color")
    }

    /// An adjustment; changing it makes the look Custom, or the preset whose values it now has.
    private func adjustment<V>(_ key: WritableKeyPath<ImageFilter.Adjustments, V>) -> Binding<V> {
        Binding(get: { filter.adjustments[keyPath: key] }, set: { value in
            var next = filter
            next.change { $0[keyPath: key] = value }
            filter = next
        })
    }

    /// A small copy of `image` (about 240 px wide) for the preset previews.
    static func sample(of image: CGImage, width: CGFloat = 240) -> CGImage? {
        let s = min(width / CGFloat(max(image.width, 1)), 1)
        let w = max(Int(CGFloat(image.width) * s), 1), h = max(Int(CGFloat(image.height) * s), 1)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private func makePreviews() {
        guard let sample else { previews = [:]; return }
        var result: [ImageFilter.Preset: CGImage] = [:]
        for preset in ImageFilter.Preset.allCases {
            result[preset] = ImageFilter(adjustments: preset == .custom ? filter.adjustments : preset.adjustments).apply(sample)
        }
        previews = result
    }
}

/// Title and value (in %, click it to type one) over the inspector slider.
private struct FilterSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// Where the slider snaps back to (0 for adjustments, 100% for Strength).
    var neutral: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62))
                Spacer(minLength: 4)
                EditableValue(text: "\(Int((value * 100).rounded()))", value: $value, range: range, scale: 100)
                    .font(.system(size: 12.5, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
            }
            StepSlider(value: Binding(get: { value }, set: { value = abs($0 - neutral) < 0.02 ? neutral : $0 }), range: range, ticks: 5)
        }
    }
}

/// Saving and deleting filter presets. The screenshot and video editors share one list.
enum FilterPresets {
    static let key = "filter.presets"

    struct Saved: Codable {
        var name: String
        var adjustments: ImageFilter.Adjustments
        var scope: ImageFilter.Scope
    }

    static var all: [Saved] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Saved].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// Asks for a name, then saves `filter`'s look and scope.
    static func save(_ filter: ImageFilter) {
        let number = all.count + 1
        let alert = NSAlert()
        alert.messageText = "Save Preset"
        alert.informativeText = "Name this filter preset."
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = filter.preset == .custom ? "Preset \(number)" : "\(filter.preset.title) \(number)"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        all.append(Saved(name: name.isEmpty ? "Preset \(number)" : name, adjustments: filter.adjustments, scope: filter.scope))
    }

    static func confirmDelete(_ index: Int) {
        var list = all
        guard list.indices.contains(index) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete “\(list[index].name)”?"
        alert.informativeText = "This preset will be removed. This can't be undone."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        list.remove(at: index)
        all = list
    }
}
