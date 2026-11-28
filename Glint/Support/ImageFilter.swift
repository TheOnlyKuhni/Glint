import AppKit
import CoreImage

/// A color look for a screenshot (Annotate's Filters) or a stretch of video (the video editor's Filters): the
/// adjustment sliders and tint. A preset is only a set of those values; `preset` names the one they match, or Custom. It is only built-in, single-input Core Image filters, so the same chain
/// filters the editors' layers live (`contentFilters`) and the exported pixels.
nonisolated struct ImageFilter: Codable, Equatable, Sendable {
    enum Preset: String, Codable, CaseIterable, Sendable {
        case none, vivid, warm, cool, fade, dramatic, mono, noir, sepia, ocean, custom

        var title: String {
            switch self {
            case .none: "None"
            case .vivid: "Vivid"
            case .warm: "Warm"
            case .cool: "Cool"
            case .fade: "Fade"
            case .dramatic: "Dramatic"
            case .mono: "Mono"
            case .noir: "Noir"
            case .sepia: "Sepia"
            case .ocean: "Ocean"
            case .custom: "Custom"
            }
        }

        /// What the preset does at full strength.
        var adjustments: Adjustments {
            switch self {
            case .none, .custom: Adjustments()
            case .vivid: Adjustments(contrast: 0.12, saturation: 0.45)
            case .warm: Adjustments(saturation: 0.1, warmth: 0.6)
            case .cool: Adjustments(warmth: -0.6)
            case .fade: Adjustments(brightness: 0.06, contrast: -0.25, saturation: -0.3)
            case .dramatic: Adjustments(brightness: -0.04, contrast: 0.35, saturation: -0.15)
            case .mono: Adjustments(saturation: -1)
            case .noir: Adjustments(brightness: -0.04, contrast: 0.45, saturation: -1)
            case .sepia: Adjustments(sepia: 0.85)
            case .ocean: Adjustments(contrast: 0.05, tint: 0x2F7BEA, tintAmount: 0.35)
            }
        }
    }

    /// Every adjustment is neutral at 0; the sliders go −1…1 (sepia and tint amount 0…1).
    struct Adjustments: Codable, Equatable, Sendable {
        var brightness: Double = 0
        var contrast: Double = 0
        var saturation: Double = 0
        var warmth: Double = 0
        var sepia: Double = 0
        /// A color laid over the picture (a custom color filter) and how much of it.
        var tint: UInt32 = 0x2F7BEA
        var tintAmount: Double = 0

        /// Equal looks: the tint color only counts while there is some tint.
        func looksLike(_ other: Adjustments) -> Bool {
            func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.0005 }
            return close(brightness, other.brightness) && close(contrast, other.contrast) && close(saturation, other.saturation)
                && close(warmth, other.warmth) && close(sepia, other.sepia) && close(tintAmount, other.tintAmount)
                && (tintAmount == 0 || tint == other.tint)
        }
    }

    /// What the filter covers: the screenshot or video only, or everything (the background and, in Annotate, the
    /// annotations too).
    enum Scope: String, Codable, Sendable { case content, everything }

    /// The preset the values match, or Custom.
    var preset: Preset = .none
    /// The look itself.
    var adjustments = Adjustments()
    var scope: Scope = .content
    /// Custom was picked by hand: it stays Custom (although the values still match the previous preset) until a value
    /// changes.
    var heldCustom = false

    static let none = ImageFilter()

    var effective: Adjustments { adjustments }
    var isIdentity: Bool { adjustments.looksLike(Adjustments()) }

    /// The preset whose values these are (None for no change), if any.
    static func matchingPreset(_ a: Adjustments) -> Preset? {
        Preset.allCases.first { $0 != .custom && $0.adjustments.looksLike(a) }
    }

    /// Picking a preset: its values; picking Custom: the current values, held as Custom.
    mutating func pick(_ p: Preset) {
        preset = p
        heldCustom = p == .custom
        if p != .custom { adjustments = p.adjustments }
    }

    /// Changing a value: Custom, unless the values now match a preset.
    mutating func change(_ change: (inout Adjustments) -> Void) {
        change(&adjustments)
        heldCustom = false
        preset = Self.matchingPreset(adjustments) ?? .custom
    }

    /// The filter chain (new instances each time: CIFilter isn't thread-safe). Empty when it changes nothing.
    func ciFilters() -> [CIFilter] {
        let a = effective
        var filters: [CIFilter] = []
        if a.brightness != 0 || a.contrast != 0 || a.saturation != 0, let f = CIFilter(name: "CIColorControls") {
            f.setValue(1 + a.saturation, forKey: kCIInputSaturationKey)
            f.setValue(a.brightness * 0.25, forKey: kCIInputBrightnessKey)
            f.setValue(1 + a.contrast * 0.5, forKey: kCIInputContrastKey)
            filters.append(f)
        }
        if a.warmth != 0, let f = CIFilter(name: "CITemperatureAndTint") {
            // A lower target than the neutral renders the picture warmer.
            f.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
            f.setValue(CIVector(x: 6500 - 2000 * a.warmth, y: 0), forKey: "inputTargetNeutral")
            filters.append(f)
        }
        if a.sepia > 0, let f = CIFilter(name: "CISepiaTone") {
            f.setValue(a.sepia, forKey: kCIInputIntensityKey)
            filters.append(f)
        }
        if a.tintAmount > 0, let f = CIFilter(name: "CIColorMonochrome") {
            f.setValue(CIColor(color: BackgroundPalette.nsColor(a.tint)) ?? CIColor.blue, forKey: kCIInputColorKey)
            f.setValue(a.tintAmount, forKey: kCIInputIntensityKey)
            filters.append(f)
        }
        return filters
    }

    func apply(_ image: CIImage) -> CIImage {
        var output = image
        for f in ciFilters() {
            f.setValue(output, forKey: kCIInputImageKey)
            output = f.outputImage ?? output
        }
        return output.cropped(to: image.extent)
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// The filtered image in the image's own color space (`image` itself when the filter changes nothing).
    func apply(_ image: CGImage) -> CGImage {
        guard !isIdentity else { return image }
        let input = CIImage(cgImage: image)
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        return Self.context.createCGImage(apply(input), from: input.extent, format: .RGBA8, colorSpace: space) ?? image
    }
}

nonisolated extension ImageFilter {
    /// Settings saved before a field existed take its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = ImageFilter()
        self.init(preset: c.value(.preset, or: d.preset), adjustments: c.value(.adjustments, or: d.adjustments),
                  scope: c.value(.scope, or: d.scope), heldCustom: c.value(.heldCustom, or: d.heldCustom))
    }
}
