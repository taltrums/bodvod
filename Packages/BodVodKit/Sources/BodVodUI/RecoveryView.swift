import BodVodCore
import SwiftUI

/// The recovery screen: per-muscle fatigue as a heatmap, plus the two axes a
/// per-muscle view cannot show on its own.
///
/// A grid rather than an anatomical body diagram. An illustrated body would look
/// better and lie more: it implies a spatial precision the model does not have,
/// and there is nowhere on a silhouette to honestly put "systemic". The grid says
/// exactly what it knows.
public struct RecoveryView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var selected: Muscle?

    public init(model: AppModel) {
        self.model = model
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 96), spacing: Theme.surfaceGap * 2)]
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                clock
                axes
                heatmap
                if let selected, let readout = model.readouts.first(where: { $0.muscle == selected }) {
                    detail(readout)
                }
                table
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Recovery")
    }

    // MARK: Time travel

    private var clock: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(
                title: "As of \(model.asOf.formatted(date: .abbreviated, time: .shortened))",
                subtitle: "Fatigue decays on a half-life, so scrub forward to see when "
                    + "a muscle comes back"
            )
            HStack(spacing: 6) {
                ForEach([0.5, 1.0, 2.0, 3.0], id: \.self) { days in
                    Button("+\(days == 0.5 ? "12h" : "\(Int(days))d")") {
                        model.advance(days: days)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button("Reset") { model.resetClock() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    // MARK: The other two axes

    private var axes: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { axisTiles }
                VStack(spacing: 8) { axisTiles }
            }
            if !model.joints.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 2) {
                        Text("Joint stress")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        InfoButton(topic: .jointStress)
                    }
                    Text(
                        "Connective tissue clears far slower than muscle. This is the "
                            + "axis you cannot feel until it is a problem."
                    )
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    ForEach(model.joints, id: \.joint) { item in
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

    @ViewBuilder private var axisTiles: some View {
        let systemic = model.fatigue.systemic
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
    private var mostFatigued: MuscleReadout? {
        model.readouts
            .filter { Int(($0.fatigue * 100).rounded()) > 0 }
            .max { $0.fatigue < $1.fatigue }
    }

    // MARK: Heatmap

    private var heatmap: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader(
                    title: "Per-muscle fatigue",
                    subtitle: "Tap a muscle for its numbers",
                    info: .muscleFatigue
                )
                Spacer(minLength: 8)
                FatigueLegend()
            }
            LazyVGrid(columns: columns, spacing: Theme.surfaceGap * 2) {
                ForEach(model.readouts) { readout in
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
                    .font(.system(size: 15, weight: .semibold))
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

    private var table: some View {
        DisclosureGroup("Table view") {
            VStack(spacing: 0) {
                ForEach(model.readouts) { readout in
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
