import BodVodCore
import SwiftUI

// The visual system, in one place.
//
// Both modes are *selected*, never an automatic flip of the light values: the
// dark steps were chosen for the dark surface and validated against it. Every
// colour below comes from a palette that passed its checks in both modes —
// notably the fatigue ramp, which clears lightness-monotonicity, adjacent-step
// separation, light-end contrast, and single-hue in light and dark alike.

extension Color {
    /// Hex convenience so the palette can be written as the validated hex values
    /// rather than transcribed into floating-point triples by hand.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

/// A colour with a chosen value per mode.
struct ModeColor {
    let light: Color
    let dark: Color

    init(light: UInt32, dark: UInt32) {
        self.light = Color(hex: light)
        self.dark = Color(hex: dark)
    }

    func resolve(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? dark : light
    }
}

enum Theme {
    // MARK: Surfaces and ink

    static let surface = ModeColor(light: 0xFCFCFB, dark: 0x1A1A19)
    static let plane = ModeColor(light: 0xF9F9F7, dark: 0x0D0D0D)
    static let inkPrimary = ModeColor(light: 0x0B0B0B, dark: 0xFFFFFF)
    static let inkSecondary = ModeColor(light: 0x52514E, dark: 0xC3C2B7)
    /// Axis labels and other deliberately recessive text.
    static let inkMuted = ModeColor(light: 0x898781, dark: 0x898781)
    static let gridline = ModeColor(light: 0xE1E0D9, dark: 0x2C2C2A)
    static let baseline = ModeColor(light: 0xC3C2B7, dark: 0x383835)

    // MARK: Status
    //
    // Reserved roles, never reused as "series 4". On the light surface `warning`
    // and `serious` sit below 3:1 by design, so every status mark ships with a
    // text label beside it — hue never carries the meaning alone.

    static let statusGood = Color(hex: 0x0CA30C)
    static let statusWarning = Color(hex: 0xFAB219)
    static let statusSerious = Color(hex: 0xEC835A)
    static let statusCritical = Color(hex: 0xD03B3B)

    // MARK: Fatigue ramp (sequential, one hue)
    //
    // Magnitude, so: one hue, light→dark, five steps. Validated as an ordinal
    // ramp in both modes — the stricter gate — so it is safe read either as
    // binned cells or as a continuous scale.
    //
    // Direction is inverted per mode because the surface is: on light, more
    // fatigue is *darker*; on dark, more fatigue is *brighter*. Both read as
    // "more ink where it hurts".

    private static let rampLight: [Color] = [
        Color(hex: 0x86B6EF), Color(hex: 0x5598E7), Color(hex: 0x2A78D6),
        Color(hex: 0x1C5CAB), Color(hex: 0x0D366B),
    ]

    private static let rampDark: [Color] = [
        Color(hex: 0x184F95), Color(hex: 0x256ABF), Color(hex: 0x3987E5),
        Color(hex: 0x6DA7EC), Color(hex: 0xB7D3F6),
    ]

    /// Colour for a 0…1 fatigue value.
    ///
    /// Binned rather than interpolated: five discrete steps are easier to compare
    /// across a grid than a continuous gradient, where neighbouring cells differ
    /// by an amount nobody can perceive.
    static func fatigueColor(_ fatigue: Double, _ scheme: ColorScheme) -> Color {
        let ramp = scheme == .dark ? rampDark : rampLight
        guard fatigue.isFinite, fatigue > 0.02 else {
            // Genuinely fresh reads as empty, not as the lightest blue — otherwise
            // an untrained muscle looks like a lightly trained one.
            return gridline.resolve(scheme)
        }
        let index = Int((fatigue * Double(ramp.count)).rounded(.down))
        return ramp[min(max(index, 0), ramp.count - 1)]
    }

    /// Ink that stays legible on top of a given fatigue cell.
    ///
    /// A label set inside a coloured fill is the one place text may leave the ink
    /// tokens: it picks white or dark by the fill's luminance so it always clears
    /// contrast. The ramp runs light→dark on the light surface and dark→light on
    /// the dark one, so the threshold flips with the mode.
    static func fatigueLabelColor(_ fatigue: Double, _ scheme: ColorScheme) -> Color {
        guard fatigue.isFinite, fatigue > 0.02 else { return inkMuted.resolve(scheme) }
        let fillIsDark = scheme == .dark ? fatigue < 0.6 : fatigue > 0.4
        return fillIsDark ? .white : Color(hex: 0x0B0B0B)
    }

    // MARK: Metrics

    /// Bars are capped rather than filling their slot: the leftover is air.
    static let barThickness: CGFloat = 10
    /// One consistent gap, in the surface colour, does the separating — never a
    /// stroke drawn around a mark.
    static let surfaceGap: CGFloat = 2
    static let cornerRadius: CGFloat = 4
    static let gutter: CGFloat = 16
}

extension VolumeStatus {
    /// Status colour. Always shown alongside ``displayName``, never alone.
    var tint: Color {
        switch self {
        case .underMinimum: Theme.statusWarning
        case .productive: Theme.statusGood
        case .diminishing: Theme.statusSerious
        case .overreaching: Theme.statusCritical
        }
    }

    /// A shape cue in addition to hue, so the state survives colour blindness,
    /// greyscale printing, and forced-colours mode.
    var symbolName: String {
        switch self {
        case .underMinimum: "arrow.down.circle"
        case .productive: "checkmark.circle"
        case .diminishing: "exclamationmark.circle"
        case .overreaching: "exclamationmark.triangle"
        }
    }
}

extension ProgressionReason {
    var tint: Color {
        switch self {
        case .earnedIncrease, .repProgression: Theme.statusGood
        case .consolidate, .noHistory: Theme.statusWarning
        case .incrementTooCoarse, .atEquipmentCeiling: Theme.statusSerious
        case .backOff, .deloadVolume, .deloadFatigue: Theme.statusCritical
        }
    }

    var symbolName: String {
        switch self {
        case .earnedIncrease: "arrow.up.circle.fill"
        case .repProgression: "plus.circle.fill"
        case .consolidate: "equal.circle.fill"
        case .noHistory: "questionmark.circle.fill"
        case .incrementTooCoarse, .atEquipmentCeiling: "exclamationmark.circle.fill"
        case .backOff: "arrow.down.circle.fill"
        case .deloadVolume, .deloadFatigue: "exclamationmark.triangle.fill"
        }
    }
}
