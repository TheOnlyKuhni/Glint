import AppKit
import CoreImage

/// A color look for a screenshot (Annotate's Filters) or a stretch of video (the video editor's Filters), set up like
/// a photo editor's basic panel or a TV's picture settings: light (exposure, contrast, highlights, shadows), color
/// (a color profile, saturation, vibrance, hue) and effects (sharpness, sepia, a color tint). A preset is only a set of
/// those values; `preset` names the one they match, or Custom. It is only built-in, single-input Core Image filters, so
/// the same chain filters the editors' layers live (`contentFilters`) and the exported pixels.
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

        /// The preset's values (at 100% strength).
        var adjustments: Adjustments {
            switch self {
            case .none, .custom: Adjustments()
            case .vivid: Adjustments(contrast: 0.15, saturation: 0.15, vibrance: 0.5)
            case .warm: Adjustments(profile: .warm, vibrance: 0.1)
            case .cool: Adjustments(profile: .cool)
            case .fade: Adjustments(contrast: -0.3, shadows: 0.4, saturation: -0.3)
            case .dramatic: Adjustments(contrast: 0.35, highlights: -0.4, shadows: -0.2, saturation: -0.15)
            case .mono: Adjustments(saturation: -1)
            case .noir: Adjustments(contrast: 0.5, shadows: -0.3, saturation: -1)
            case .sepia: Adjustments(sepia: 0.85)
            case .ocean: Adjustments(contrast: 0.05, tint: 0x2F7BEA, tintAmount: 0.35)
            }
        }
    }

    /// The color temperature, as a TV names it: the white point moves toward blue or toward amber.
    enum Profile: String, Codable, CaseIterable, Sendable {
        case cool, standard, warm, warmer
        var title: String {
            switch self {
            case .cool: "Cool"
            case .standard: "Standard"
            case .warm: "Warm"
            case .warmer: "Warmer"
            }
        }
        /// −1 (blue) … 1 (amber).
        var warmth: Double {
            switch self {
            case .cool: -0.6
            case .standard: 0
            case .warm: 0.5
            case .warmer: 1
            }
        }
    }

    /// Sliders are neutral at 0 and go −1…1 (sharpness, sepia and tint amount 0…1).
    struct Adjustments: Codable, Equatable, Sendable {
        // Light
        var exposure: Double = 0
        var contrast: Double = 0
        var highlights: Double = 0
        var shadows: Double = 0
        // Color
        var profile: Profile = .standard
        var saturation: Double = 0
        var vibrance: Double = 0
        var hue: Double = 0
        // Effects
        var sharpness: Double = 0
        var sepia: Double = 0
        /// A color laid over the picture (a custom color filter) and how much of it.
        var tint: UInt32 = 0x2F7BEA
        var tintAmount: Double = 0

        private var numbers: [Double] { [exposure, contrast, highlights, shadows, saturation, vibrance, hue, sharpness, sepia, tintAmount] }

        /// Equal looks: the tint color only counts while there is some tint.
        func looksLike(_ other: Adjustments) -> Bool {
            zip(numbers, other.numbers).allSatisfy { abs($0 - $1) < 0.0005 } && profile == other.profile
                && (tintAmount == 0 || tint == other.tint)
        }

        /// Every slider times `k` (Strength); the profile and the tint color stay.
        func scaled(_ k: Double) -> Adjustments {
            var a = self
            a.exposure *= k; a.contrast *= k; a.highlights *= k; a.shadows *= k
            a.saturation *= k; a.vibrance *= k; a.hue *= k
            a.sharpness *= k; a.sepia *= k; a.tintAmount *= k
            return a
        }
    }

    /// What the filter covers: the capture (with its inset) or everything (the background and, in Annotate, the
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
    /// Strength (0…1): the values are `strengthBase` times it. Moving it away from 100% makes the look Custom.
    var strength: Double = 1
    var strengthBase = Adjustments()

    static let none = ImageFilter()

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
        strength = 1
        strengthBase = adjustments
    }

    /// Changing a value: Custom, unless the values now match a preset. Strength starts again at 100% from here.
    mutating func change(_ change: (inout Adjustments) -> Void) {
        change(&adjustments)
        settle()
        strength = 1
        strengthBase = adjustments
    }

    /// A saved preset's values: the preset they match (or Custom), at 100% strength.
    mutating func apply(_ values: Adjustments) {
        adjustments = values
        settle()
        strength = 1
        strengthBase = values
    }

    /// Strength: the values from when it was last at 100%, scaled.
    mutating func setStrength(_ k: Double) {
        strength = k
        adjustments = strengthBase.scaled(k)
        settle()
    }

    private mutating func settle() {
        heldCustom = false
        preset = Self.matchingPreset(adjustments) ?? .custom
    }

    /// The filter chain (new instances each time: CIFilter isn't thread-safe). Empty when it changes nothing.
    func ciFilters() -> [CIFilter] {
        let a = adjustments
        var filters: [CIFilter] = []
        if a.exposure != 0, let f = CIFilter(name: "CIExposureAdjust") {
            f.setValue(a.exposure * 1.5, forKey: kCIInputEVKey)
            filters.append(f)
        }
        // Highlights and shadows bend the tone curve's upper and lower quarter points.
        if a.highlights != 0 || a.shadows != 0, let f = CIFilter(name: "CIToneCurve") {
            f.setValue(CIVector(x: 0, y: 0), forKey: "inputPoint0")
            f.setValue(CIVector(x: 0.25, y: 0.25 + a.shadows * 0.15), forKey: "inputPoint1")
            f.setValue(CIVector(x: 0.5, y: 0.5 + (a.shadows + a.highlights) * 0.04), forKey: "inputPoint2")
            f.setValue(CIVector(x: 0.75, y: 0.75 + a.highlights * 0.15), forKey: "inputPoint3")
            f.setValue(CIVector(x: 1, y: 1), forKey: "inputPoint4")
            filters.append(f)
        }
        if a.contrast != 0 || a.saturation != 0, let f = CIFilter(name: "CIColorControls") {
            f.setValue(1 + a.saturation, forKey: kCIInputSaturationKey)
            f.setValue(0, forKey: kCIInputBrightnessKey)
            f.setValue(1 + a.contrast * 0.5, forKey: kCIInputContrastKey)
            filters.append(f)
        }
        if a.vibrance != 0, let f = CIFilter(name: "CIVibrance") {
            f.setValue(a.vibrance, forKey: "inputAmount")
            filters.append(f)
        }
        if a.hue != 0, let f = CIFilter(name: "CIHueAdjust") {
            f.setValue(a.hue * .pi, forKey: kCIInputAngleKey)
            filters.append(f)
        }
        if a.profile != .standard, let f = CIFilter(name: "CITemperatureAndTint") {
            // A lower target than the neutral renders the picture warmer.
            f.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
            f.setValue(CIVector(x: 6500 - 2000 * a.profile.warmth, y: 0), forKey: "inputTargetNeutral")
            filters.append(f)
        }
        if a.sharpness > 0, let f = CIFilter(name: "CISharpenLuminance") {
            f.setValue(a.sharpness * 1.5, forKey: kCIInputSharpnessKey)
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

nonisolated extension ImageFilter.Adjustments {
    /// Looks saved before a field existed take its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = Self()
        self.init(exposure: c.value(.exposure, or: d.exposure), contrast: c.value(.contrast, or: d.contrast),
                  highlights: c.value(.highlights, or: d.highlights), shadows: c.value(.shadows, or: d.shadows),
                  profile: c.value(.profile, or: d.profile), saturation: c.value(.saturation, or: d.saturation),
                  vibrance: c.value(.vibrance, or: d.vibrance), hue: c.value(.hue, or: d.hue), sharpness: c.value(.sharpness, or: d.sharpness),
                  sepia: c.value(.sepia, or: d.sepia), tint: c.value(.tint, or: d.tint), tintAmount: c.value(.tintAmount, or: d.tintAmount))
    }
}

nonisolated extension ImageFilter {
    /// Settings saved before a field existed take its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = ImageFilter()
        let adjustments = c.value(.adjustments, or: d.adjustments)
        self.init(preset: c.value(.preset, or: d.preset), adjustments: adjustments, scope: c.value(.scope, or: d.scope),
                  heldCustom: c.value(.heldCustom, or: d.heldCustom), strength: c.value(.strength, or: d.strength),
                  strengthBase: c.value(.strengthBase, or: adjustments))
    }
}
