import BodVodCore
import SwiftUI

// The visual system, in one place.
//
// Dark-first: near-black planes, a single blue accent, and one blue ramp carrying
// every magnitude. Both modes are still *selected* rather than one being an
// automatic flip of the other, because a flipped palette lands its steps in the
// wrong lightness band for the surface underneath.
//
// The dark values are validated against the near-black card surface they actually
// render on (`#0E1116`), not against a generic dark grey — contrast and
// lightness-band results are only meaningful against the real surface. The fatigue
// ramp clears lightness-monotonicity, adjacent-step separation, light-end contrast,
// and single-hue there; all four status colours clear 3:1, which they do not manage
// on the light surface.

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

    /// The page behind everything. Near-black with a trace of blue so it reads as
    /// deliberate rather than as a switched-off screen.
    static let plane = ModeColor(light: 0xF9F9F7, dark: 0x06070A)
    /// Cards and chart surfaces sit one step up from the plane, which is what
    /// separates them — no drop shadows.
    static let surface = ModeColor(light: 0xFCFCFB, dark: 0x0E1116)
    /// One step further up again, for controls and nested rows.
    static let surfaceRaised = ModeColor(light: 0xF3F3F0, dark: 0x151A21)

    static let inkPrimary = ModeColor(light: 0x0B0B0B, dark: 0xF3F6FA)
    static let inkSecondary = ModeColor(light: 0x52514E, dark: 0xA6B0BF)
    /// Axis labels and other deliberately recessive text.
    static let inkMuted = ModeColor(light: 0x898781, dark: 0x6E798A)

    /// Hairline chrome. Recessive by construction: one step off the surface.
    static let gridline = ModeColor(light: 0xE1E0D9, dark: 0x1D2430)
    static let baseline = ModeColor(light: 0xC3C2B7, dark: 0x2A3441)

    // MARK: Accent
    //
    // One blue, used for interaction and selection only — never to encode data.
    // Keeping the accent off the data channel is what stops "the blue one" meaning
    // two different things on the same screen.

    static let accent = ModeColor(light: 0x2A78D6, dark: 0x3987E5)
    /// Brighter step, for the one element on a screen that should catch the eye.
    static let accentBright = ModeColor(light: 0x1C5CAB, dark: 0x6DA7EC)

    // MARK: A single data series
    //
    // The mark colour for a chart of one series — a line over time, a column per
    // week. A step of the same blue ramp that carries fatigue, so blue on a chart still
    // only ever means "the thing measured", and a different step from the accent in
    // each mode so a line is never mistaken for a control. Validated against the card
    // surface it sits on, in each mode: inside the lightness band, above the chroma
    // floor, and over 3:1 contrast.

    static let series = ModeColor(light: 0x1C5CAB, dark: 0x256ABF)

    // MARK: Status
    //
    // Reserved roles, never reused as "series 4". Mode-invariant: the same four
    // steps clear 3:1 on the near-black surface. Every status mark still ships with
    // a symbol and a word, so hue never carries the meaning alone — on the light
    // surface two of these are sub-3:1 by design.

    static let statusGood = Color(hex: 0x0CA30C)
    static let statusWarning = Color(hex: 0xFAB219)
    static let statusSerious = Color(hex: 0xEC835A)
    static let statusCritical = Color(hex: 0xD03B3B)

    // MARK: Fatigue ramp (sequential, one hue)
    //
    // Magnitude, so: one hue, five steps, binned rather than interpolated —
    // neighbouring cells in a continuous gradient differ by an amount nobody can
    // perceive. Direction inverts per mode because the surface does: on light more
    // fatigue is darker, on dark more fatigue is brighter. Both read as "more ink
    // where it hurts".

    private static let rampLight: [Color] = [
        Color(hex: 0x86B6EF), Color(hex: 0x5598E7), Color(hex: 0x2A78D6),
        Color(hex: 0x1C5CAB), Color(hex: 0x0D366B),
    ]

    private static let rampDark: [Color] = [
        Color(hex: 0x184F95), Color(hex: 0x256ABF), Color(hex: 0x3987E5),
        Color(hex: 0x6DA7EC), Color(hex: 0xB7D3F6),
    ]

    /// Colour for a 0…1 fatigue value.
    static func fatigueColor(_ fatigue: Double, _ scheme: ColorScheme) -> Color {
        let ramp = scheme == .dark ? rampDark : rampLight
        guard fatigue.isFinite, fatigue > 0.02 else {
            // Genuinely fresh reads as empty track, not as the faintest blue —
            // otherwise an untrained muscle looks like a lightly trained one.
            return gridline.resolve(scheme)
        }
        let index = Int((fatigue * Double(ramp.count)).rounded(.down))
        return ramp[min(max(index, 0), ramp.count - 1)]
    }

    /// Ink that stays legible on top of a given fatigue cell.
    ///
    /// A label inside a coloured fill is the one place text may leave the ink
    /// tokens: it picks white or near-black by the fill's luminance so it always
    /// clears contrast. The ramp runs light→dark on light and dark→light on dark, so
    /// the threshold flips with the mode.
    static func fatigueLabelColor(_ fatigue: Double, _ scheme: ColorScheme) -> Color {
        guard fatigue.isFinite, fatigue > 0.02 else { return inkMuted.resolve(scheme) }
        let fillIsDark = scheme == .dark ? fatigue < 0.6 : fatigue > 0.4
        return fillIsDark ? Color(hex: 0xF3F6FA) : Color(hex: 0x0B0B0B)
    }

    // MARK: Metrics

    /// Bars are capped rather than filling their slot: the leftover is air.
    static let barThickness: CGFloat = 10
    /// One consistent gap, in the surface colour, does the separating — never a
    /// stroke drawn around a mark.
    static let surfaceGap: CGFloat = 2
    static let cornerRadius: CGFloat = 4
    static let cardRadius: CGFloat = 10
    static let gutter: CGFloat = 16
}

// MARK: - Card chrome

/// The standard card: surface fill, hairline ring, rounded.
///
/// Extracted because it was repeated verbatim in seven places, and a card style
/// duplicated seven times is a card style that drifts.
struct CardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var padding: CGFloat = 12
    /// Selected cards ring in the accent instead of the hairline.
    var isEmphasised = false

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface.resolve(scheme))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius)
                    .strokeBorder(
                        isEmphasised
                            ? Theme.accent.resolve(scheme)
                            : Theme.gridline.resolve(scheme),
                        lineWidth: 1
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
    }
}

extension View {
    func card(padding: CGFloat = 12, isEmphasised: Bool = false) -> some View {
        modifier(CardModifier(padding: padding, isEmphasised: isEmphasised))
    }
}

// MARK: - Engine value styling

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
