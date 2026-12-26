import BodVodCore
import SwiftUI

// The visual system, in one place.
//
// Dark-first: near-black planes, a single blue accent, and one blue ramp carrying
// every magnitude. Soft continuous-cornered cards, a rounded face for the big
// figures, and — for the few panels that hand you a quest — a glowing System window.
// Both modes are still *selected* rather than one being an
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

    /// One value for both modes, for a theme that only ever runs in one of them.
    init(_ hex: UInt32) {
        self.init(light: hex, dark: hex)
    }

    func resolve(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? dark : light
    }
}

enum Theme {
    /// The palette every token below reads from: the theme picked in Settings.
    ///
    /// Global rather than in the environment because the tokens are read as statics
    /// from hundreds of call sites, many outside any view. `RootView` sets it before
    /// drawing and rebuilds the tree when it changes, so nothing reads a stale one;
    /// it is only ever written there, on the main thread.
    nonisolated(unsafe) static var palette: Palette = AppTheme.midnight.palette

    // MARK: Surfaces and ink

    /// The page behind everything. Near-black with a trace of blue so it reads as
    /// deliberate rather than as a switched-off screen.
    static var plane: ModeColor { palette.plane }
    /// Cards and chart surfaces sit one step up from the plane, which is what
    /// separates them — no drop shadows.
    static var surface: ModeColor { palette.surface }
    /// One step further up again, for controls and nested rows.
    static var surfaceRaised: ModeColor { palette.surfaceRaised }

    static var inkPrimary: ModeColor { palette.inkPrimary }
    static var inkSecondary: ModeColor { palette.inkSecondary }
    /// Axis labels and other deliberately recessive text.
    static var inkMuted: ModeColor { palette.inkMuted }

    /// Hairline chrome. Recessive by construction: one step off the surface.
    static var gridline: ModeColor { palette.gridline }
    static var baseline: ModeColor { palette.baseline }

    // MARK: Accent
    //
    // One blue, used for interaction and selection only — never to encode data.
    // Keeping the accent off the data channel is what stops "the blue one" meaning
    // two different things on the same screen.

    static var accent: ModeColor { palette.accent }
    /// Brighter step, for the one element on a screen that should catch the eye.
    static var accentBright: ModeColor { palette.accentBright }
    /// The accent as text or an icon. The fill is tuned for the ink on top of it, which
    /// can leave it under 4.5:1 as text on a card; this step clears it everywhere.
    static var accentInk: ModeColor { palette.accentBright }
    /// Text and icons on an accent fill. White on the blues and reds; near-black on
    /// the golds and oranges, where white would not clear contrast.
    static var onAccent: ModeColor { palette.onAccent }

    // MARK: A single data series
    //
    // The mark colour for a chart of one series — a line over time, a column per
    // week. A step of the same blue ramp that carries fatigue, so blue on a chart still
    // only ever means "the thing measured", and a different step from the accent in
    // each mode so a line is never mistaken for a control. Validated against the card
    // surface it sits on, in each mode: inside the lightness band, above the chroma
    // floor, and over 3:1 contrast.

    static let series = ModeColor(light: 0x1C5CAB, dark: 0x6DA7EC)

    // MARK: The System
    //
    // A little RPG: the glowing "System" window that hands out quests.
    // Used sparingly, on the few panels that speak to you as a quest — today's
    // workout, the one in progress, the rest between sets, the finish — and nowhere
    // on the data. A cooler, brighter step than the accent so a quest window never
    // reads as a button.

    static var system: ModeColor { palette.system }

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

    /// A status colour as text, or as a small icon next to text. The four steps above
    /// are for fills and marks; as words on the light surfaces two of them drop
    /// under 2:1, and critical sits just under 4.5:1 on dark. These darker (light)
    /// and brighter (dark) steps of the same hues clear 4.5:1 on every theme's
    /// surfaces. Any other colour is returned unchanged.
    static func statusInk(_ status: Color, _ scheme: ColorScheme) -> Color {
        switch status {
        case statusGood: scheme == .dark ? statusGood : Color(hex: 0x007D00)
        case statusWarning: scheme == .dark ? statusWarning : Color(hex: 0x9D5A00)
        case statusSerious: scheme == .dark ? statusSerious : Color(hex: 0xB04D23)
        case statusCritical: scheme == .dark ? Color(hex: 0xE6514D) : Color(hex: 0xC73234)
        default: status
        }
    }

    // MARK: Fatigue ramp (sequential, one hue)
    //
    // Magnitude, so: one hue, five steps, binned rather than interpolated —
    // neighbouring cells in a continuous gradient differ by an amount nobody can
    // perceive. Direction inverts per mode because the surface does: on light more
    // fatigue is darker, on dark more fatigue is brighter. Both read as "more ink
    // where it hurts".

    private static let rampLight: [Color] = [
        Color(hex: 0x86B6EF), Color(hex: 0x5598E7), Color(hex: 0x2970CB),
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
        guard fatigue.isFinite, fatigue > 0.02 else { return inkSecondary.resolve(scheme) }
        let fillIsDark = scheme == .dark ? fatigue < 0.4 : fatigue >= 0.4
        return fillIsDark ? Color(hex: 0xF3F6FA) : Color(hex: 0x0B0B0B)
    }

    // MARK: Metrics

    /// Bars are capped rather than filling their slot: the leftover is air.
    static let barThickness: CGFloat = 10
    /// One consistent gap, in the surface colour, does the separating — never a
    /// stroke drawn around a mark.
    static let surfaceGap: CGFloat = 2
    static let cornerRadius: CGFloat = 4
    /// Cards are soft and continuous-cornered; the data marks inside them stay at
    /// `cornerRadius`, so a chart never looks like a pile of pills.
    static let cardRadius: CGFloat = 16
    /// Quest windows are squarer than cards, which is half of what makes them read
    /// as a window rather than as another card.
    static let systemRadius: CGFloat = 8
    /// Primary and secondary buttons.
    static let buttonRadius: CGFloat = 14
    static let gutter: CGFloat = 16
    /// Between sections of a screen: more air than inside one, so the sections read
    /// as groups at a glance.
    static let sectionSpacing: CGFloat = 24

    // MARK: Type
    //
    // Rounded for the big figures and screen titles — the one place the app shows a
    // little personality — and the system face everywhere text has to be read.
    //
    // Every size follows the iPhone's text size setting: these are text styles, and
    // the custom sizes elsewhere go through `scaledFont`. A plain
    // `Font.system(size:)` never grows, so it is kept for the few glyphs that sit in
    // a fixed-size badge, and for the share card, which is an image.

    /// The size of the one hero figure on a screen. Use with `scaledFont`, which
    /// grows it with the large title.
    static let displaySize: CGFloat = 48
    /// Section and card titles: 20 pt at the default text size.
    static let title = Font.system(.title3, design: .rounded, weight: .bold)
    /// 16 pt at the default text size.
    static let headline = Font.system(.callout, weight: .semibold)
    static let body = Font.subheadline
    static let caption = Font.footnote
}

// MARK: - Scaled type

/// A system font at a chosen size that still grows and shrinks with the iPhone's
/// text size setting, the way the built-in text styles do.
struct ScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

extension Font.TextStyle {
    /// The text style whose default size is nearest `size`, so a custom size scales
    /// at the same rate as the text around it.
    static func nearest(to size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<11.5: .caption2
        case ..<12.5: .caption
        case ..<14: .footnote
        case ..<15.5: .subheadline
        case ..<16.5: .callout
        case ..<18.5: .body
        case ..<21: .title3
        case ..<25: .title2
        case ..<31: .title
        default: .largeTitle
        }
    }
}

extension View {
    /// `.font(.system(size:weight:design:))`, but following the text size setting.
    func scaledFont(
        _ size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design, relativeTo: .nearest(to: size)))
    }
}

// MARK: - Card chrome

/// The standard card: surface fill, hairline ring, rounded.
///
/// Extracted because it was repeated verbatim in seven places, and a card style
/// duplicated seven times is a card style that drifts.
struct CardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var padding: CGFloat = 16
    /// Selected cards ring in the accent instead of the hairline.
    var isEmphasised = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        return content
            .padding(max(padding, 14))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface.resolve(scheme))
            .overlay(
                shape.strokeBorder(
                    isEmphasised
                        ? Theme.accent.resolve(scheme)
                        : Theme.gridline.resolve(scheme).opacity(0.7),
                    lineWidth: 1
                )
            )
            .clipShape(shape)
    }
}

/// A System window: the quest panel.
///
/// A squarer frame than a card, a faint blue wash, a thin glowing edge, and bright
/// brackets on the corners, with a small spaced-out label on top. Reserved for the
/// few panels that hand you a quest, so it keeps meaning something.
struct SystemPanelModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var label: String?
    var symbolName = "exclamationmark.square"
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        let glow = Theme.system.resolve(scheme)
        let shape = RoundedRectangle(cornerRadius: Theme.systemRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            if let label {
                SystemLabel(text: label, symbolName: symbolName)
            }
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                Theme.surface.resolve(scheme)
                glow.opacity(scheme == .dark ? 0.07 : 0.05)
            }
        )
        .overlay(shape.strokeBorder(glow.opacity(0.45), lineWidth: 1))
        .clipShape(shape)
        .overlay(CornerBrackets().stroke(glow, style: StrokeStyle(lineWidth: 2, lineCap: .square)))
        .shadow(color: glow.opacity(scheme == .dark ? 0.22 : 0.10), radius: 14)
    }
}

/// The spaced-out caps label on top of a System window.
struct SystemLabel: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    var symbolName = "exclamationmark.square"

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbolName)
                .scaledFont(11, weight: .bold)
            Text(text.uppercased())
                .scaledFont(11, weight: .bold, design: .monospaced)
                .tracking(2)
        }
        .foregroundStyle(Theme.system.resolve(scheme))
        .accessibilityElement(children: .combine)
    }
}

/// Short bright strokes on a window's four corners.
struct CornerBrackets: Shape {
    var length: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        let l = min(length, rect.width / 4, rect.height / 4)
        var path = Path()
        // Top leading.
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + l))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))
        // Top trailing.
        path.move(to: CGPoint(x: rect.maxX - l, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))
        // Bottom trailing.
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))
        // Bottom leading.
        path.move(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))
        return path
    }
}

extension View {
    func card(padding: CGFloat = 16, isEmphasised: Bool = false) -> some View {
        modifier(CardModifier(padding: padding, isEmphasised: isEmphasised))
    }

    /// Frames the view as a System window. Use only for quests — see
    /// ``SystemPanelModifier``.
    func systemPanel(
        _ label: String? = nil,
        symbolName: String = "exclamationmark.square",
        padding: CGFloat = 16
    ) -> some View {
        modifier(SystemPanelModifier(label: label, symbolName: symbolName, padding: padding))
    }
}

// MARK: - Buttons

/// The one obvious action on a screen: full width, filled, with a soft press.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    /// Off for the filled button inside a row of others, where full width would
    /// push its neighbours out.
    var isFullWidth = true
    /// A fill other than the accent, for the rare primary action that is destructive.
    var fill: Color?

    /// Disabled drops the colour altogether rather than fading it: a faded bright
    /// yellow or gold still looks tappable.
    private var fillColor: Color {
        guard isEnabled else { return Theme.surfaceRaised.resolve(scheme) }
        return fill ?? Theme.accent.resolve(scheme)
    }

    private var labelColor: Color {
        guard isEnabled else { return Theme.inkMuted.resolve(scheme) }
        return fill == nil ? Theme.onAccent.resolve(scheme) : Color.white
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaledFont(isFullWidth ? 17 : 15, weight: .semibold)
            .foregroundStyle(labelColor)
            .frame(maxWidth: isFullWidth ? .infinity : nil, minHeight: isFullWidth ? 52 : 44)
            .padding(.horizontal, 16)
            .background(
                RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
                    .fill(fillColor)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Everything else you can do: a quiet tinted fill, never competing with the primary.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    var isFullWidth = false
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        let color = tint.map { Theme.statusInk($0, scheme) }
            ?? (configuration.role == .destructive
                ? Theme.statusInk(Theme.statusCritical, scheme)
                : Theme.accentInk.resolve(scheme))
        return configuration.label
            .scaledFont(15, weight: .semibold)
            .foregroundStyle(isEnabled ? color : Theme.inkMuted.resolve(scheme))
            .frame(maxWidth: isFullWidth ? .infinity : nil, minHeight: 44)
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.surfaceRaised.resolve(scheme))
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A selectable capsule, for one-of-many choices like today's focus.
struct ChipButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaledFont(14, weight: isSelected ? .semibold : .medium)
            .foregroundStyle(
                isSelected ? Theme.onAccent.resolve(scheme) : Theme.inkSecondary.resolve(scheme)
            )
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(
                Capsule().fill(
                    isSelected
                        ? Theme.accent.resolve(scheme)
                        : Theme.surfaceRaised.resolve(scheme)
                )
            )
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.15), value: isSelected)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
    static var primaryCompact: PrimaryButtonStyle { PrimaryButtonStyle(isFullWidth: false) }
}

extension ButtonStyle where Self == SecondaryButtonStyle {
    static var secondary: SecondaryButtonStyle { SecondaryButtonStyle() }
    static var secondaryFullWidth: SecondaryButtonStyle { SecondaryButtonStyle(isFullWidth: true) }
}

/// A thin progress bar, for "how far through" rather than for data.
struct QuestProgressBar: View {
    @Environment(\.colorScheme) private var scheme
    let fraction: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.gridline.resolve(scheme))
                Capsule()
                    .fill(Theme.system.resolve(scheme))
                    .frame(width: geometry.size.width * min(max(fraction, 0), 1))
                    .shadow(color: Theme.system.resolve(scheme).opacity(0.6), radius: 4)
            }
        }
        .frame(height: 6)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: fraction)
        .accessibilityElement()
        .accessibilityValue("\(Int((min(max(fraction, 0), 1) * 100).rounded())) percent")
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
