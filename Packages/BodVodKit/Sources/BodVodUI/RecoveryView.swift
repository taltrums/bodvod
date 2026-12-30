import BodVodCore
import SwiftUI

/// The recovery screen: per-muscle fatigue as a heatmap, plus the two axes a
/// per-muscle view cannot show on its own.
///
/// The diagram is an illustrative group-level view, with the existing exact grid
/// and separate systemic and joint metrics preserved.
public struct RecoveryView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var selected: Muscle?
    /// How far ahead this screen is looking, in days. Only this screen: the app's
    /// clock, and with it Today's plan and the date a workout is stamped with, stay
    /// put. Looking ahead used to move the whole app's clock, which left Today on a
    /// future date until Reset was found.
    @State private var lookAhead: Double = 0
    @ScaledMetric private var lookAheadButtonWidth: CGFloat = 72

    /// Recovery now, or as it would read `lookAhead` days on.
    private var reading: RecoveryReading {
        model.recoveryReading(
            asOf: lookAhead > 0 ? model.asOf.addingTimeInterval(lookAhead * 24 * 3600) : nil
        )
    }

    public init(model: AppModel) {
        self.model = model
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 96), spacing: Theme.surfaceGap * 2)]
    }

    public var body: some View {
        // Read once per body: looking ahead works the model out afresh.
        let reading = self.reading
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                SleepLifestyleLink(model: model)
                clock(reading)
                axes(reading)
                heatmap(reading)
                if let selected, let readout = reading.readouts.first(where: { $0.muscle == selected }) {
                    detail(readout)
                }
                table(reading)
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        // Looking ahead is for a glance; it does not follow you to another tab.
        .onDisappear { lookAhead = 0 }
    }

    // MARK: Looking ahead

    private func clock(_ reading: RecoveryReading) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(
                title: lookAhead > 0
                    ? "Looking ahead to \(reading.asOf.formatted(date: .abbreviated, time: .shortened))"
                    : "As of \(reading.asOf.formatted(date: .abbreviated, time: .shortened))",
                subtitle: "Fatigue fades on a half-life, so look ahead to see when a "
                    + "muscle comes back. Only this screen moves; Today stays on today."
            )
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { lookAheadButtons }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: lookAheadButtonWidth), spacing: 6)]) {
                    lookAheadButtons
                }
            }
            .sensoryFeedback(.selection, trigger: lookAhead)
        }
    }

    @ViewBuilder private var lookAheadButtons: some View {
        ForEach([0.5, 1.0, 2.0, 3.0], id: \.self) { days in
            Button("+\(days == 0.5 ? "12h" : "\(Int(days))d")") {
                lookAhead += days
            }
            .buttonStyle(.secondary)
            .accessibilityLabel(
                days == 0.5 ? "Look 12 hours further ahead" : "Look \(Int(days)) days further ahead"
            )
        }
        if lookAhead > 0 {
            Button("Now") { lookAhead = 0 }
                .buttonStyle(.secondary)
                .accessibilityLabel("Back to now")
        }
    }

    // MARK: The other two axes

    private func axes(_ reading: RecoveryReading) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { axisTiles(reading) }
                VStack(spacing: 8) { axisTiles(reading) }
            }
            if !reading.joints.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 2) {
                        Text("Joint stress")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        InfoButton(topic: .jointStress)
                    }
                    Text(
                        "Joints are estimated to recover more slowly than muscle, and you "
                            + "may not feel it the same way."
                    )
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    ForEach(reading.joints, id: \.joint) { item in
                        HStack(spacing: 8) {
                            Text(item.joint.displayName)
                                .font(.caption2)
                                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                                .frame(width: 68, alignment: .leading)
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: Theme.cornerRadius)
                                        .fill(Theme.gridline.resolve(scheme))
                                    UnevenRoundedRectangle(
                                        topLeadingRadius: 0,
                                        bottomLeadingRadius: 0,
                                        bottomTrailingRadius: Theme.cornerRadius,
                                        topTrailingRadius: Theme.cornerRadius
                                    )
                                    .fill(Theme.fatigueColor(item.stress, scheme))
                                    .frame(width: max(geometry.size.width * item.stress, 3))
                                }
                            }
                            .frame(height: 8)
                            Text("\(Int((item.stress * 100).rounded()))")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                                .frame(width: 24, alignment: .trailing)
                        }
                    }
                }
        .card(padding: 12)
            }
        }
    }

    @ViewBuilder private func axisTiles(_ reading: RecoveryReading) -> some View {
        let systemic = reading.fatigue.systemic
        StatTile(
            label: "Systemic fatigue",
            value: "\(Int((systemic * 100).rounded()))%",
            caption: systemic >= Deload.systemicFatigueThreshold
                ? "past the deload threshold"
                : "whole-body cost",
            accent: systemic >= Deload.systemicFatigueThreshold
                ? Theme.statusCritical : Theme.statusGood,
            symbolName: systemic >= Deload.systemicFatigueThreshold
                ? "exclamationmark.triangle" : "checkmark.circle",
            info: .systemicFatigue
        )
        StatTile(
            label: "Recovery scale",
            value: model.recovery.scale.formatted(.number.precision(.fractionLength(2))),
            caption: "RPE suggests "
                + model.recalibrated.scale.formatted(.number.precision(.fractionLength(2))),
            info: .sessionRPE
        )
        let mostFatigued = mostFatigued(in: reading)
        StatTile(
            label: "Most fatigued",
            value: mostFatigued?.muscle.displayName ?? "—",
            caption: mostFatigued.map { "\(Int(($0.fatigue * 100).rounded()))% fatigued" }
                ?? "Nothing is fatigued",
            info: .muscleFatigue
        )
    }

    /// The most fatigued muscle, if any is fatigued at all: with nothing logged, the
    /// first muscle in the list at 0% is not a finding.
    private func mostFatigued(in reading: RecoveryReading) -> MuscleReadout? {
        reading.readouts
            .filter { Int(($0.fatigue * 100).rounded()) > 0 }
            .max { $0.fatigue < $1.fatigue }
    }

    // MARK: Heatmap

    private func heatmap(_ reading: RecoveryReading) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader(
                    title: "Per-muscle fatigue",
                    subtitle: "Tap a muscle tile for its numbers",
                    info: .muscleFatigue
                )
                Spacer(minLength: 8)
                FatigueLegend()
            }
            AnatomyMap(
                colors: Dictionary(uniqueKeysWithValues: reading.readouts
                    .filter { $0.fatigue.isFinite && $0.fatigue > 0.02 }
                    .map { ($0.muscle, Theme.fatigueColor($0.fatigue, scheme)) }),
                selected: selected
            )
            Text("Illustrative muscle groups based on your log, not a body scan.")
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            LazyVGrid(columns: columns, spacing: Theme.surfaceGap * 2) {
                ForEach(reading.readouts) { readout in
                    Button {
                        selected = selected == readout.muscle ? nil : readout.muscle
                    } label: {
                        FatigueCell(readout: readout, isSelected: selected == readout.muscle)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func detail(_ readout: MuscleReadout) -> some View {
        // Formatted up front: a string interpolation cannot span lines, and these
        // read far worse crammed onto one.
        let percent = Int((readout.fatigue * 100).rounded())
        let sets = readout.weeklySets.formatted(.number.precision(.fractionLength(0...1)))
        let mev = readout.landmarks.mev.formatted(.number.precision(.fractionLength(0...1)))
        let mrv = readout.landmarks.mrv.formatted(.number.precision(.fractionLength(0...1)))
        let halfLife = model.recovery
            .halfLifeHours(for: readout.muscle)
            .formatted(.number.precision(.fractionLength(0)))

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(readout.muscle.displayName)
                    .scaledFont(15, weight: .semibold)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer()
                if readout.isExcluded {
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
            Text(
                "\(percent)% fatigued · \(sets) effective sets this week "
                    + "· MEV \(mev) / MRV \(mrv)"
            )
            .font(.caption)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
            Text(
                "Half-life \(halfLife) h · \(readout.muscle.size.rawValue) muscle "
                    + "· \(readout.muscle.region.displayName)"
            )
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
        .card(padding: 12, isEmphasised: true)
    }

    // MARK: Table view
    //
    // A heatmap encodes with colour, so the same numbers must be reachable without
    // it. This is the accessibility fallback, not a duplicate.

    private func table(_ reading: RecoveryReading) -> some View {
        DisclosureGroup("Table view") {
            VStack(spacing: 0) {
                ForEach(reading.readouts) { readout in
                    HStack(spacing: 8) {
                        Text(readout.muscle.displayName)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(Int((readout.fatigue * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                        Text(readout.weeklySets.formatted(.number.precision(.fractionLength(0...1))))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                        Text(readout.isExcluded ? "Ruled out" : readout.status.displayName)
                            .frame(width: 96, alignment: .leading)
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    }
                    .font(.caption2)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .padding(.vertical, 4)
                    Divider().overlay(Theme.gridline.resolve(scheme))
                }
            }
        }
        .font(.caption)
        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        .padding(12)
        .background(Theme.surface.resolve(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
