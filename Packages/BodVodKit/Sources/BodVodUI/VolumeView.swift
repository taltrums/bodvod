import BodVodCore
import SwiftUI

/// Weekly volume against the MEV/MAV/MRV landmarks, one meter per muscle.
///
/// A meter rather than a bar chart because the reader's job is "am I inside the
/// limits", not "which muscle got the most sets". The landmark ticks are the whole
/// point — a bar without them is a number with no meaning attached.
public struct VolumeView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var region: BodyRegion?

    public init(model: AppModel) {
        self.model = model
    }

    private var visible: [MuscleReadout] {
        guard let region else { return model.readouts }
        return model.readouts.filter { $0.muscle.region == region }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                header
                // Filters in one row above the charts.
                filters
                legend
                VStack(spacing: 10) {
                    ForEach(visible) { readout in
                        VolumeRow(readout: readout)
                    }
                }
                footnote
                NavigationLink {
                    ProgressScreen(model: model)
                } label: {
                    Label("Weeks and months: Progress", systemImage: "chart.line.uptrend.xyaxis")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Volume")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(
                title: "Effective sets, trailing 7 days",
                subtitle: "Landmarks scaled for a \(model.profile.experience.displayName.lowercased())"
                    + " lifter",
                info: .volumeLandmarks
            )
            if !model.overreaching.isEmpty {
                StatusChip(
                    text: "\(model.overreaching.count) past MRV",
                    tint: Theme.statusCritical,
                    symbolName: "exclamationmark.triangle.fill"
                )
            }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(label: "All", value: nil)
                ForEach(BodyRegion.allCases, id: \.self) { candidate in
                    chip(label: candidate.displayName, value: candidate)
                }
            }
        }
    }

    private func chip(label: String, value: BodyRegion?) -> some View {
        Button(label) { region = value }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(region == value ? Theme.accent.resolve(scheme) : Theme.inkMuted.resolve(scheme))
    }

    /// Status is encoded with colour, so it gets a legend — and every row also
    /// carries the word, so the legend is a convenience rather than the only key.
    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { legendItems }
            VStack(alignment: .leading, spacing: 4) { legendItems }
        }
    }

    @ViewBuilder private var legendItems: some View {
        ForEach(VolumeStatus.allCases, id: \.self) { status in
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(status.tint)
                    .frame(width: 10, height: 10)
                Text(status.displayName)
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
        }
    }

    private var footnote: some View {
        Text(
            "MEV, MAV, and MRV are population-level landmarks from the hypertrophy "
                + "literature, scaled by training age — not measurements of you. The "
                + "ticks on each track mark them in order."
        )
        .font(.caption2)
        .foregroundStyle(Theme.inkMuted.resolve(scheme))
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One muscle's meter row.
struct VolumeRow: View {
    @Environment(\.colorScheme) private var scheme
    let readout: MuscleReadout

    var body: some View {
        // A string interpolation cannot span lines, so format first.
        let deficit = readout.landmarks
            .deficit(sets: readout.weeklySets)
            .formatted(.number.precision(.fractionLength(0...1)))
        // A priority is worked past its minimum, up to MAV, so it has further to go.
        let toMAV = max(0, readout.landmarks.mav - readout.weeklySets)
            .formatted(.number.precision(.fractionLength(0...1)))

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(readout.muscle.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                if readout.isPriority {
                    Image(systemName: "star.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
                Spacer(minLength: 8)
                // The value is labelled at the data end, not on every tick.
                Text(readout.weeklySets.formatted(.number.precision(.fractionLength(0...1))))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                if readout.isExcluded {
                    // Not a status: nothing is asked of a muscle you have ruled out.
                    StatusChip(
                        text: "Ruled out",
                        tint: Theme.inkMuted.resolve(scheme),
                        symbolName: "hand.raised"
                    )
                } else {
                    StatusChip(
                        text: readout.status.displayName,
                        tint: readout.status.tint,
                        symbolName: readout.status.symbolName
                    )
                }
            }
            VolumeMeter(
                sets: readout.weeklySets,
                landmarks: readout.landmarks,
                status: readout.status
            )
            HStack(spacing: 10) {
                Text("MEV \(readout.landmarks.mev.formatted(.number.precision(.fractionLength(0))))")
                Text("MAV \(readout.landmarks.mav.formatted(.number.precision(.fractionLength(0))))")
                Text("MRV \(readout.landmarks.mrv.formatted(.number.precision(.fractionLength(0))))")
                if readout.status == .underMinimum, !readout.isExcluded {
                    Text("· \(deficit) short")
                } else if readout.isPriority, !readout.isExcluded,
                          readout.weeklySets < readout.landmarks.mav {
                    Text("· \(toMAV) to MAV")
                }
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
        .card(padding: 10)
    }
}
