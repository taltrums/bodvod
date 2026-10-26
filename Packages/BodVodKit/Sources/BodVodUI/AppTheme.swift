import SwiftUI

// The themes you can pick in Settings.
//
// Midnight and Daylight are the app's own dark and light palettes. The rest take a
// mood from characters in anime and games, by colour alone: every name here is our
// own, and no theme borrows a logo, a symbol, artwork, or a font. Only the palette
// changes between themes — layout, the data colours, the fatigue ramp, and the
// status colours stay exactly the same, so a number never means something different
// because the theme did.

/// Every colour a theme decides.
struct Palette {
    let plane: ModeColor
    let surface: ModeColor
    let surfaceRaised: ModeColor
    let inkPrimary: ModeColor
    let inkSecondary: ModeColor
    let inkMuted: ModeColor
    let gridline: ModeColor
    let baseline: ModeColor
    let accent: ModeColor
    /// The brighter step: the one element on a screen that should catch the eye, and
    /// accent-coloured text and icons, so it clears 4.5:1 on every surface.
    let accentBright: ModeColor
    /// Ink on an accent fill.
    let onAccent: ModeColor
    /// The glow on quest windows.
    let system: ModeColor
}

public enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case midnight
    case daylight
    /// Midnight or Daylight, following the iPhone's own light or dark setting.
    case matchPhone = "match_phone"
    case awakened
    case warbound
    case goldenAura = "golden_aura"
    case duskRunner = "dusk_runner"
    case neonDistrict = "neon_district"
    case blossom

    /// Where the choice is kept. Raw values are stored, so **never rename a case's
    /// raw value**; an unknown one falls back to Midnight.
    public static let storageKey = "appTheme"

    public var id: String { rawValue }

    var name: String {
        switch self {
        case .midnight: "Midnight"
        case .daylight: "Daylight"
        case .matchPhone: "Match iPhone"
        case .awakened: "Awakened"
        case .warbound: "Warbound"
        case .goldenAura: "Golden Aura"
        case .duskRunner: "Dusk Runner"
        case .neonDistrict: "Neon District"
        case .blossom: "Blossom"
        }
    }

    /// One line on the mood, shown under the name.
    var mood: String {
        switch self {
        case .midnight: "Calm near-black. The default."
        case .daylight: "Bright and clean, for a sunny gym."
        case .matchPhone: "Midnight or Daylight, following your iPhone's setting."
        case .awakened: "Glowing quest windows on a deep night sky."
        case .warbound: "Ash and iron with a dark crimson edge."
        case .goldenAura: "Soft gold on deep indigo."
        case .duskRunner: "Warm orange at twilight, built for speed."
        case .neonDistrict: "Electric yellow and cyan on a rain-dark city."
        case .blossom: "Soft petals and spring light."
        }
    }

    /// The mode the theme runs in, or nil to follow the iPhone's setting.
    var colorScheme: ColorScheme? {
        switch self {
        case .daylight, .blossom: .light
        case .matchPhone: nil
        default: .dark
        }
    }

    /// Midnight and Daylight share the app's original palette, each pinned to one
    /// mode; Match iPhone uses both halves. The others are single-mode palettes of
    /// their own.
    ///
    /// Every palette is checked against WCAG AA on its plane, surface and raised
    /// surface: ink and `accentBright` text at 4.5:1 or more (`inkMuted` included),
    /// `onAccent` on the accent fill at 4.5:1, and the accent fill at 3:1 against the
    /// raised surface. The accent also stays clear of the status colours, so a button
    /// never reads as a warning.
    var palette: Palette {
        switch self {
        case .midnight, .daylight, .matchPhone:
            Palette(
                plane: ModeColor(light: 0xF9F9F7, dark: 0x06070A),
                surface: ModeColor(light: 0xFCFCFB, dark: 0x0E1116),
                surfaceRaised: ModeColor(light: 0xF3F3F0, dark: 0x151A21),
                inkPrimary: ModeColor(light: 0x0B0B0B, dark: 0xF3F6FA),
                inkSecondary: ModeColor(light: 0x52514E, dark: 0xA6B0BF),
                inkMuted: ModeColor(light: 0x6F6D67, dark: 0x788495),
                gridline: ModeColor(light: 0xE1E0D9, dark: 0x1D2430),
                baseline: ModeColor(light: 0xC3C2B7, dark: 0x2A3441),
                accent: ModeColor(light: 0x2674D2, dark: 0x2575D1),
                accentBright: ModeColor(light: 0x1C5CAB, dark: 0x6DA7EC),
                onAccent: ModeColor(0xFFFFFF),
                system: ModeColor(light: 0x007C91, dark: 0x5CC8FF)
            )
        case .awakened:
            Palette(
                plane: ModeColor(0x04050C),
                surface: ModeColor(0x0B0E1A),
                surfaceRaised: ModeColor(0x131830),
                inkPrimary: ModeColor(0xEEF3FF),
                inkSecondary: ModeColor(0xA3AECB),
                inkMuted: ModeColor(0x7883A2),
                gridline: ModeColor(0x1A2140),
                baseline: ModeColor(0x28305A),
                accent: ModeColor(0x7757FA),
                accentBright: ModeColor(0xA38CFF),
                onAccent: ModeColor(0xFFFFFF),
                system: ModeColor(0x4FD8FF)
            )
        case .warbound:
            Palette(
                plane: ModeColor(0x0A0807),
                surface: ModeColor(0x15110F),
                surfaceRaised: ModeColor(0x1F1A16),
                inkPrimary: ModeColor(0xF4EEE8),
                inkSecondary: ModeColor(0xBFB2A6),
                inkMuted: ModeColor(0x918273),
                gridline: ModeColor(0x2A221D),
                baseline: ModeColor(0x3B302A),
                accent: ModeColor(0xAC445C),
                accentBright: ModeColor(0xCD6278),
                onAccent: ModeColor(0xFFFFFF),
                system: ModeColor(0xE8A33D)
            )
        case .goldenAura:
            Palette(
                plane: ModeColor(0x07060F),
                surface: ModeColor(0x110F1D),
                surfaceRaised: ModeColor(0x1A1729),
                inkPrimary: ModeColor(0xFFF8E6),
                inkSecondary: ModeColor(0xC9BFA3),
                inkMuted: ModeColor(0x8B8371),
                gridline: ModeColor(0x241F35),
                baseline: ModeColor(0x352E4A),
                accent: ModeColor(0xF0D27A),
                accentBright: ModeColor(0xFFE7A6),
                onAccent: ModeColor(0x1A1300),
                system: ModeColor(0xFFC93C)
            )
        case .duskRunner:
            Palette(
                plane: ModeColor(0x0B0907),
                surface: ModeColor(0x16120E),
                surfaceRaised: ModeColor(0x201A14),
                inkPrimary: ModeColor(0xFFF4EA),
                inkSecondary: ModeColor(0xC9B8A6),
                inkMuted: ModeColor(0x938270),
                gridline: ModeColor(0x2B231B),
                baseline: ModeColor(0x3D3227),
                accent: ModeColor(0xFF7A1A),
                accentBright: ModeColor(0xFF9E54),
                onAccent: ModeColor(0x1A0D00),
                system: ModeColor(0xFFB347)
            )
        case .neonDistrict:
            Palette(
                plane: ModeColor(0x050608),
                surface: ModeColor(0x0D0F14),
                surfaceRaised: ModeColor(0x151922),
                inkPrimary: ModeColor(0xF2F5F8),
                inkSecondary: ModeColor(0xA7B0BC),
                inkMuted: ModeColor(0x798492),
                gridline: ModeColor(0x1C222C),
                baseline: ModeColor(0x2A3240),
                accent: ModeColor(0xF7E733),
                accentBright: ModeColor(0xFFF27A),
                onAccent: ModeColor(0x111100),
                system: ModeColor(0x00E5FF)
            )
        case .blossom:
            Palette(
                plane: ModeColor(0xFBF6F7),
                surface: ModeColor(0xFFFFFF),
                surfaceRaised: ModeColor(0xF5ECEF),
                inkPrimary: ModeColor(0x1E1418),
                inkSecondary: ModeColor(0x5E4B53),
                inkMuted: ModeColor(0x78666E),
                gridline: ModeColor(0xEADCE1),
                baseline: ModeColor(0xD6C2CA),
                accent: ModeColor(0xCD3E70),
                accentBright: ModeColor(0xB8335F),
                onAccent: ModeColor(0xFFFFFF),
                system: ModeColor(0x875BBA)
            )
        }
    }

    /// The saved choice, or Midnight.
    init(stored: String) {
        self = AppTheme(rawValue: stored) ?? .midnight
    }
}

extension Theme {
    /// Makes `theme` the palette every token reads from. Called by `RootView` before
    /// it draws; returns nothing useful, so it can sit in a view builder as `let _ =`.
    @discardableResult
    static func use(_ theme: AppTheme) -> AppTheme {
        palette = theme.palette
        return theme
    }
}

// MARK: - Picker

/// The theme picker in Settings: a swatch per theme, drawn in that theme's own
/// colours so you can see it before you pick it.
struct AppearanceSettings: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AppTheme.storageKey) private var stored = AppTheme.midnight.rawValue

    private var selected: AppTheme { AppTheme(stored: stored) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Theme")
                .font(Theme.headline)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                ForEach(AppTheme.allCases) { theme in
                    Button {
                        stored = theme.rawValue
                    } label: {
                        ThemeSwatch(theme: theme, isSelected: theme == selected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(theme.name). \(theme.mood)")
                    .accessibilityAddTraits(theme == selected ? .isSelected : [])
                }
            }
            .sensoryFeedback(.selection, trigger: stored)
            Text("Changes colours only. Your numbers, charts and status colours stay the same.")
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }
}

/// A miniature of a theme: its page, a card with a quest edge, and its accent.
struct ThemeSwatch: View {
    @Environment(\.colorScheme) private var scheme
    let theme: AppTheme
    let isSelected: Bool

    var body: some View {
        let palette = theme.palette
        let mode = theme.colorScheme ?? scheme
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                palette.plane.resolve(mode)
                VStack(alignment: .leading, spacing: 6) {
                    Capsule()
                        .fill(palette.inkPrimary.resolve(mode))
                        .frame(width: 34, height: 4)
                    Capsule()
                        .fill(palette.inkMuted.resolve(mode))
                        .frame(width: 52, height: 3)
                    Spacer(minLength: 0)
                    Capsule()
                        .fill(palette.accent.resolve(mode))
                        .frame(height: 12)
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(palette.surface.resolve(mode))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(palette.system.resolve(mode).opacity(0.6), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(
                    CornerBrackets(length: 8)
                        .stroke(palette.system.resolve(mode), lineWidth: 1.5)
                )
                .padding(10)
            }
            .frame(height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 4) {
                Text(theme.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.accentInk.resolve(scheme))
                }
            }
            Text(theme.mood)
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surfaceRaised.resolve(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isSelected ? Theme.accent.resolve(scheme) : .clear,
                    lineWidth: 2
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
