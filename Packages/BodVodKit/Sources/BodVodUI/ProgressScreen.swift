import BodVodCore
import Charts
import SwiftUI

// How training is going over weeks and months.
//
// Each block's form comes from what the reader has to do with it: a handful of
// headline numbers are stat tiles; strength and bodyweight change over time, so
// lines; training per week is a count per period, so columns. One series per chart,
// so no legend — the heading names it — and one range control above everything it
// scopes. Every chart has a table view, and every value on it is also in that table.

/// How far back the screen looks.
enum ProgressRange: String, CaseIterable, Identifiable {
    case month, quarter, halfYear, year

    var id: String { rawValue }

    /// Calendar weeks covered, the current one included.
    var weeks: Int {
        switch self {
        case .month: 4
        case .quarter: 13
        case .halfYear: 26
        case .year: 52
        }
    }

    var title: String {
        switch self {
        case .month: "4 weeks"
        case .quarter: "3 months"
        case .halfYear: "6 months"
        case .year: "1 year"
        }
    }
}

struct ProgressScreen: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var range: ProgressRange = .quarter

    var body: some View {
        let weeks = Trends.weeks(
            range.weeks, endingAt: model.asOf, sessions: model.sessions, catalog: model.catalog
        )
        // Everything else starts where the first week does, so every block agrees.
        let start = weeks.first?.start ?? model.asOf
        let lifts = Trends.strengthTrends(
            in: model.sessions, catalog: model.catalog, since: start,
            bodyweightKg: model.profile.bodyweightKg
        )
        let bodyweight = Trends.bodyweight(in: model.sessions, since: start)
        let records = model.records.count { $0.achievedAt >= start }

        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                Picker("Range", selection: $range) {
                    ForEach(ProgressRange.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                tiles(weeks: weeks, records: records)
                strength(lifts)
                weekly(weeks)
                bodyweightSection(bodyweight)
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Progress")
    }

    // MARK: Headline numbers

    private func tiles(weeks: [WeekSummary], records: Int) -> some View {
        let count = Double(max(weeks.count, 1))
        let workouts = Double(weeks.reduce(0) { $0 + $1.sessions }) / count
        let sets = weeks.reduce(0) { $0 + $1.effectiveSets } / count
        let trained = weeks.count { $0.sessions > 0 }

        return LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
            spacing: 8
        ) {
            StatTile(
                label: "Workouts",
                value: workouts.formatted(.number.precision(.fractionLength(0...1))),
                caption: "a week, on average"
            )
            StatTile(
                label: "Effective sets",
                value: sets.formatted(.number.precision(.fractionLength(0))),
                caption: "a week, on average",
                info: .effectiveSets
            )
            StatTile(
                label: "Weeks trained",
                value: "\(trained) of \(weeks.count)",
                caption: "with at least one workout"
            )
            StatTile(
                label: "Records",
                value: "\(records)",
                caption: "all-time bests set in this time",
                info: .records
            )
        }
    }

    // MARK: Strength

    @ViewBuilder private func strength(_ lifts: [StrengthTrend]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(
                title: "Strength",
                subtitle: "Estimated one-rep max, in \(model.profile.units.abbreviation), on "
                    + "the lifts you log most",
                info: .progress
            )
            if lifts.isEmpty {
                Text(
                    "Log a lift in \(Trends.minimumPoints) workouts within this time and its "
                        + "line appears here."
                )
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
                .card(padding: 12)
            } else {
                ForEach(lifts) { trend in
                    StrengthTrendCard(trend: trend, units: model.profile.units)
                }
            }
        }
    }

    // MARK: Weekly training

    private func weekly(_ weeks: [WeekSummary]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(
                title: "Training each week",
                subtitle: "Effective sets across every muscle — the count weekly volume uses",
                info: .effectiveSets
            )
            WeeklySetsChart(weeks: weeks)
                .card(padding: 12)
        }
    }

    // MARK: Bodyweight

    private func bodyweightSection(_ points: [TrendPoint]) -> some View {
        let units = model.profile.units

        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(
                title: "Bodyweight",
                subtitle: "In \(units.abbreviation), as each workout recorded it",
                info: .bodyweight
            )
            VStack(alignment: .leading, spacing: 8) {
                if points.count >= Trends.minimumPoints {
                    TrendLineChart(
                        points: points,
                        seriesName: "Bodyweight",
                        units: units
                    )
                    TrendTable(points: points, units: units)
                } else {
                    Text(
                        "Set your bodyweight in Settings. Each workout records it, and the "
                            + "line appears once there are \(Trends.minimumPoints) days of it."
                    )
                    .font(.caption)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .card(padding: 12)
        }
    }
}

// MARK: - Pieces

/// One lift: where it is now, how far it has come, and the line between.
struct StrengthTrendCard: View {
    @Environment(\.colorScheme) private var scheme
    let trend: StrengthTrend
    let units: UnitSystem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(trend.exercise.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 8)
                if let change = trend.change {
                    changeChip(change)
                }
            }
            TrendLineChart(points: trend.points, seriesName: "Estimated 1RM", units: units)
            TrendTable(points: trend.points, units: units)
        }
        .card(padding: 12)
    }

    /// The change since the first point. Direction is a symbol and a sign as well as a
    /// colour, so it never rests on colour alone.
    private func changeChip(_ change: Double) -> some View {
        let isFlat = abs(change) < 0.05
        let text = isFlat
            ? "No change"
            : (change > 0 ? "+" : "−") + Mass.formatted(abs(change), in: units)
        return StatusChip(
            text: text,
            tint: isFlat
                ? Theme.inkSecondary.resolve(scheme)
                : change > 0 ? Theme.statusGood : Theme.statusWarning,
            symbolName: isFlat ? "equal" : change > 0 ? "arrow.up.right" : "arrow.down.right"
        )
    }
}

/// One series over time: a 2 pt line, the latest value labelled at its end, and a
/// crosshair that snaps to the nearest point for the rest.
struct TrendLineChart: View {
    @Environment(\.colorScheme) private var scheme
    let points: [TrendPoint]
    let seriesName: String
    let units: UnitSystem
    var height: CGFloat = 120

    @State private var selectedDate: Date?

    private var selected: TrendPoint? {
        guard let selectedDate else { return nil }
        return points.min {
            abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate))
        }
    }

    var body: some View {
        let series = Theme.series.resolve(scheme)
        let surface = Theme.surface.resolve(scheme)

        Chart {
            ForEach(points) { point in
                LineMark(
                    x: .value("Date", point.date),
                    y: .value(seriesName, Mass.display(point.value, in: units))
                )
                .foregroundStyle(series)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
                .accessibilityValue(Mass.formatted(point.value, in: units))
            }

            if let last = points.last {
                // The end dot, with a ring of card surface so it stays clear of the line.
                PointMark(
                    x: .value("Date", last.date),
                    y: .value(seriesName, Mass.display(last.value, in: units))
                )
                .symbolSize(144)
                .foregroundStyle(surface)
                PointMark(
                    x: .value("Date", last.date),
                    y: .value(seriesName, Mass.display(last.value, in: units))
                )
                .symbolSize(64)
                .foregroundStyle(series)
                .annotation(
                    position: .top,
                    alignment: .trailing,
                    spacing: 4,
                    overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                ) {
                    Text(Mass.formatted(last.value, in: units))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                }
            }

            if let selected {
                RuleMark(x: .value("Date", selected.date))
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        ChartTooltip(
                            value: Mass.formatted(selected.value, in: units),
                            label: selected.date.formatted(date: .abbreviated, time: .omitted)
                        )
                    }
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Theme.gridline.resolve(scheme))
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Theme.gridline.resolve(scheme))
                AxisValueLabel()
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
        }
        .frame(height: height)
        // Room above the plot for the end label and the crosshair's readout.
        .padding(.top, 18)
    }
}

/// Effective sets per week as columns: capped width, rounded only at the data end,
/// the latest week labelled on its cap.
struct WeeklySetsChart: View {
    @Environment(\.colorScheme) private var scheme
    let weeks: [WeekSummary]

    @State private var selectedDate: Date?

    private var selected: WeekSummary? {
        guard let selectedDate else { return nil }
        return weeks.last { $0.start <= selectedDate } ?? weeks.first
    }

    /// Never wider than 12 pt: a column that fills its slot reads as a block. Past a
    /// quarter the slots are narrower than that, so the columns take most of each.
    private var columnWidth: MarkDimension {
        weeks.count <= 13 ? .fixed(12) : .ratio(0.6)
    }

    var body: some View {
        let series = Theme.series.resolve(scheme)

        VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(weeks) { week in
                    let isLatest = week.id == weeks.last?.id
                    BarMark(
                        x: .value("Week", week.start, unit: .weekOfYear),
                        y: .value("Effective sets", week.effectiveSets),
                        width: columnWidth
                    )
                    .foregroundStyle(series)
                    .clipShape(
                        UnevenRoundedRectangle(
                            topLeadingRadius: Theme.cornerRadius,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: Theme.cornerRadius
                        )
                    )
                    .accessibilityLabel(
                        "Week of " + week.start.formatted(date: .abbreviated, time: .omitted)
                    )
                    .accessibilityValue(
                        "\(Int(week.effectiveSets.rounded())) effective sets, "
                            + "\(week.sessions) workout\(week.sessions == 1 ? "" : "s")"
                    )
                    // Only the latest week is labelled on its cap; the axis and the
                    // table carry the rest.
                    .annotation(position: .top, spacing: 2) {
                        if isLatest, week.effectiveSets > 0 {
                            Text("\(Int(week.effectiveSets.rounded()))")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        }
                    }
                }

                if let selected {
                    RuleMark(x: .value("Week", selected.start, unit: .weekOfYear))
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .annotation(
                            position: .top,
                            spacing: 4,
                            overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                        ) {
                            ChartTooltip(
                                value: "\(Int(selected.effectiveSets.rounded())) sets",
                                label: "Week of "
                                    + selected.start.formatted(.dateTime.day().month(.abbreviated))
                                    + " · \(selected.sessions) workout"
                                    + (selected.sessions == 1 ? "" : "s")
                            )
                        }
                }
            }
            .chartXSelection(value: $selectedDate)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Theme.gridline.resolve(scheme))
                    AxisValueLabel()
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
            }
            .frame(height: 140)
            .padding(.top, 18)

            DisclosureGroup("Table view") {
                VStack(spacing: 0) {
                    ForEach(weeks.reversed()) { week in
                        HStack(spacing: 8) {
                            Text(week.start, format: .dateTime.day().month(.abbreviated).year())
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(week.sessions)")
                                .monospacedDigit()
                                .frame(width: 60, alignment: .trailing)
                            Text("\(Int(week.effectiveSets.rounded()))")
                                .monospacedDigit()
                                .frame(width: 60, alignment: .trailing)
                        }
                        .font(.caption2)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .padding(.vertical, 3)
                    }
                }
                .padding(.top, 4)
            }
            .font(.caption)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .tint(Theme.accentInk.resolve(scheme))
        }
    }
}

/// A chart's hover readout: the value first and loud, what it is second.
struct ChartTooltip: View {
    @Environment(\.colorScheme) private var scheme
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Theme.surfaceRaised.resolve(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// Every point of a line, as rows — the chart's twin for anyone who cannot, or would
/// rather not, read it off the line.
struct TrendTable: View {
    @Environment(\.colorScheme) private var scheme
    let points: [TrendPoint]
    let units: UnitSystem

    var body: some View {
        DisclosureGroup("Table view") {
            VStack(spacing: 0) {
                ForEach(points.reversed()) { point in
                    HStack {
                        Text(point.date, format: .dateTime.day().month(.abbreviated).year())
                        Spacer()
                        Text(Mass.formatted(point.value, in: units))
                            .monospacedDigit()
                    }
                    .font(.caption2)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .padding(.vertical, 3)
                }
            }
            .padding(.top, 4)
        }
        .font(.caption)
        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        .tint(Theme.accentInk.resolve(scheme))
    }
}
