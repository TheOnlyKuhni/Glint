import SwiftUI

/// The Filters controls of Annotate and the video editor: what the filter covers, the presets (as previews of
/// `sample`), the preset's strength, and the adjustments (moving one makes the look Custom, starting from the preset).
struct FilterControls: View {
    @Binding var filter: ImageFilter
    /// A small picture the preset previews are made of.
    let sample: CGImage?
    /// "Screenshot" / "Video", then "Everything" / "Whole Frame", with their tooltips.
    let scopeTitles: [String]
    let scopeHelps: [String]
    @State private var previews: [ImageFilter.Preset: CGImage] = [:]

    private static let blue = Color(.displayP3, red: 0x34 / 255.0, green: 0x78 / 255.0, blue: 0xF6 / 255.0)
    private static let line = Color(red: 0x30 / 255.0, green: 0x30 / 255.0, blue: 0x30 / 255.0)
    private static let tints: [UInt32] = [0x2F7BEA, 0x1FB5A8, 0x7B4DE0, 0xE0458F, 0xF08A24, 0x3BAA4F]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ChoiceButtons(titles: scopeTitles, selected: filter.scope == .content ? 0 : 1, helps: scopeHelps) {
                filter.scope = $0 == 0 ? .content : .everything
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                ForEach(ImageFilter.Preset.allCases, id: \.self) { preset in tile(preset) }
            }
            if filter.preset != .none, filter.preset != .custom {
                FilterSlider(title: "Strength", value: $filter.amount, range: 0...1)
                    .help("How strongly the preset applies")
            }
            Divider().overlay(Self.line)
            Text("Adjust").font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62))
            FilterSlider(title: "Brightness", value: adjustment(\.brightness), range: -1...1)
            FilterSlider(title: "Contrast", value: adjustment(\.contrast), range: -1...1)
            FilterSlider(title: "Saturation", value: adjustment(\.saturation), range: -1...1)
            FilterSlider(title: "Warmth", value: adjustment(\.warmth), range: -1...1)
            FilterSlider(title: "Sepia", value: adjustment(\.sepia), range: 0...1)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    Text("Tint").font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62)).frame(width: 40, alignment: .leading)
                    ForEach(Self.tints, id: \.self) { hex in tintButton(hex) }
                    Button {
                        ColorPanelBridge.shared.open { adjustment(\.tint).wrappedValue = AnnotationColor($0).hex }
                    } label: {
                        Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                            .frame(width: 19, height: 19)
                    }
                    .buttonStyle(HoverButtonStyle(lift: 1.18)).help("Any tint color")
                }
                FilterSlider(title: "Tint Amount", value: adjustment(\.tintAmount), range: 0...1)
            }
        }
        .task(id: sample.map(ObjectIdentifier.init)) { makePreviews() }
        .onChange(of: filter.custom) { _, _ in previews[.custom] = sample.map { ImageFilter(preset: .custom, custom: filter.custom).apply($0) } }
    }

    private func tile(_ preset: ImageFilter.Preset) -> some View {
        let selected = filter.preset == preset
        return Button {
            filter.preset = preset
            if preset != .custom { filter.amount = 1 }
        } label: {
            VStack(spacing: 5) {
                Group {
                    if let image = previews[preset] { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                    else { Color.gray.opacity(0.3) }
                }
                .frame(height: 46).frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(selected ? Self.blue : .clear, lineWidth: 2).padding(-3))
                Text(preset.title).font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.white : Color(white: 0.7))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle())
        .help(preset == .custom ? "Your own adjustments" : preset == .none ? "No filter" : "\(preset.title) filter")
    }

    private func tintButton(_ hex: UInt32) -> some View {
        let a = filter.effective
        return Button { adjustment(\.tint).wrappedValue = hex; if a.tintAmount == 0 { adjustment(\.tintAmount).wrappedValue = 0.35 } } label: {
            Circle().fill(Color(nsColor: BackgroundPalette.nsColor(hex))).frame(width: 19, height: 19)
                .overlay(Circle().strokeBorder(a.tintAmount > 0 && a.tint == hex ? Self.blue : .clear, lineWidth: 2).padding(-3))
        }
        .buttonStyle(HoverButtonStyle(lift: 1.18))
        .help("Tint color")
    }

    /// An adjustment as the current look shows it; changing it makes the look Custom, starting from what showed.
    private func adjustment<V>(_ key: WritableKeyPath<ImageFilter.Adjustments, V>) -> Binding<V> {
        Binding(get: { filter.effective[keyPath: key] }, set: { value in
            var next = filter
            if next.preset != .custom { next.custom = next.effective; next.preset = .custom }
            next.custom[keyPath: key] = value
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
            result[preset] = ImageFilter(preset: preset, custom: filter.custom).apply(sample)
        }
        previews = result
    }
}

/// Title and value (in %, click it to type one) over the inspector slider.
private struct FilterSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 12.5)).foregroundStyle(Color(white: 0.62))
                Spacer(minLength: 4)
                EditableValue(text: "\(Int((value * 100).rounded()))", value: $value, range: range, scale: 100)
                    .font(.system(size: 12.5, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
            }
            StepSlider(value: Binding(get: { value }, set: { value = abs($0) < 0.02 && range.lowerBound < 0 ? 0 : $0 }),
                       range: range, ticks: range.lowerBound < 0 ? 5 : 5)
        }
    }
}
