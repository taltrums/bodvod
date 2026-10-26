import BodVodCore
import SwiftUI

// Reusable marks and tiles.
//
// The specs here are fixed, not per-view choices: bars capped rather than filling
// their slot, 4px rounded data-end, a 2px surface gap doing the separating, and
// recessive hairline chrome. The data is the only thing allowed to be loud.

/// A label-and-value tile. The right form when the data is one number, rather
/// than a one-bar bar chart.
struct StatTile: View {
    @Environment(\.colorScheme) private var scheme

    let label: String
    let value: String
    var caption: String?
    /// Optional status accent. Always paired with a symbol, never colour alone.
    var accent: Color?
    var symbolName: String?
    /// What the ⓘ beside the label explains, if anything.
    var info: InfoTopic?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                Text(label)
                    .font(Theme.caption.weight(.medium))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                if let info {
                    InfoButton(topic: info)
                }
            }
            HStack(spacing: 6) {
                if let accent, let symbolName {
                    Image(systemName: symbolName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                }
                // Proportional figures: a big standalone number looks loose in
                // tabular digits.
                Text(value)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .lineLimit(2)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .card(padding: 14)
    }
}

/// A ratio against a limit, with the landmark thresholds marked on the track.
///
/// A meter rather than a bar chart because that is what this data is: one value
/// measured against a ceiling. The unfilled track is a lighter step of the same
/// ramp so the state reads across the whole bar, and the fill carries severity.
struct VolumeMeter: View {
    @Environment(\.colorScheme) private var scheme

    let sets: Double
    let landmarks: VolumeLandmarks
    let status: VolumeStatus

    /// Scale ends a little past MRV so an overreaching bar has somewhere to go
    /// rather than pinning at full width and hiding how far past it is.
    private var scaleMax: Double { max(landmarks.mrv * 1.25, sets, 1) }

    private func fraction(_ value: Double) -> Double {
        min(max(value / scaleMax, 0), 1)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                // Track.
                RoundedRectangle(cornerRadius: Theme.cornerRadius)
                    .fill(Theme.gridline.resolve(scheme))

                // Fill. Square at the baseline, rounded at the data end.
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: Theme.cornerRadius,
                    topTrailingRadius: Theme.cornerRadius
                )
                .fill(status.tint)
                .frame(width: max(width * fraction(sets), sets > 0 ? 3 : 0))

                // Landmark ticks. Hairline, recessive — they are chrome, not data.
                ForEach(landmarkTicks, id: \.label) { tick in
                    Rectangle()
                        .fill(Theme.baseline.resolve(scheme))
                        .frame(width: 1)
                        .offset(x: width * fraction(tick.value))
                }
            }
        }
        .frame(height: Theme.barThickness)
    }

    private var landmarkTicks: [(label: String, value: Double)] {
        [("MEV", landmarks.mev), ("MAV", landmarks.mav), ("MRV", landmarks.mrv)]
    }
}

/// One muscle's cell in the recovery grid.
struct FatigueCell: View {
    @Environment(\.colorScheme) private var scheme

    let readout: MuscleReadout
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(readout.muscle.displayName)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            // Only the value is labelled directly, not every attribute — the
            // legend and the detail row carry the rest.
            Text("\(Int((readout.fatigue * 100).rounded()))")
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(Theme.fatigueLabelColor(readout.fatigue, scheme))
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 52)
        .background(Theme.fatigueColor(readout.fatigue, scheme))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius)
                .strokeBorder(
                    isSelected ? Theme.accent.resolve(scheme) : .clear,
                    lineWidth: 2
                )
        )
        .overlay(alignment: .topTrailing) {
            if readout.isPriority {
                Image(systemName: "star.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(Theme.fatigueLabelColor(readout.fatigue, scheme))
                    .padding(3)
            }
        }
    }
}

/// The heatmap's legend. A sequential scale needs one, since the cells carry no
/// numbers a reader can calibrate against on their own.
struct FatigueLegend: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 6) {
            Text("Fresh")
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            // 2px gaps in the surface colour do the separating between steps.
            HStack(spacing: Theme.surfaceGap) {
                ForEach([0.0, 0.15, 0.35, 0.55, 0.75, 0.95], id: \.self) { value in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Theme.fatigueColor(value, scheme))
                        .frame(width: 22, height: 8)
                }
            }
            Text("Fatigued")
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
    }
}

/// A status chip: symbol, colour, and always a word. Hue never carries the
/// meaning on its own.
struct StatusChip: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    let tint: Color
    let symbolName: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbolName)
                .font(.system(size: 11, weight: .semibold))
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(Theme.statusInk(tint, scheme))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(tint.opacity(0.14))
        .clipShape(Capsule())
    }
}

/// Section heading used across the screens.
struct SectionHeader: View {
    @Environment(\.colorScheme) private var scheme

    let title: String
    var subtitle: String?
    /// What the ⓘ beside the title explains, if anything.
    var info: InfoTopic?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                Text(title)
                    .font(Theme.title)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                if let info {
                    InfoButton(topic: info)
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A banner for things the user should know are provisional. Used rather than
/// silently presenting placeholder output as finished.
struct NoticeBanner: View {
    @Environment(\.colorScheme) private var scheme

    let text: String
    var symbolName = "info.circle"

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbolName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.statusInk(Theme.statusWarning, scheme))
            Text(text)
                .font(Theme.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.statusWarning.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// One personal record, as a row.
struct RecordRow: View {
    @Environment(\.colorScheme) private var scheme

    let record: PersonalRecord
    let exerciseName: String
    let units: UnitSystem
    /// Set for a record earned in the current workout, which gets the loud treatment.
    var isNew = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isNew ? "trophy.fill" : "trophy")
                .font(.system(size: 13))
                .foregroundStyle(isNew ? Theme.statusWarning : Theme.inkMuted.resolve(scheme))
                .frame(width: 14)

            VStack(alignment: .leading, spacing: 1) {
                Text(exerciseName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(record.kind.displayName)
                    .font(.caption)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 1) {
                Text(record.formattedValue(in: units))
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                if let context = record.formattedContext(in: units) {
                    Text(context)
                        .font(.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
            }
        }
        .padding(.vertical, 6)
    }
}
