import BodVodCore
import Charts
import SwiftUI

struct SleepDetailView: View {
    @Environment(\.colorScheme) private var scheme
    let day: LifestyleDay
    let today: Bool
    let edit: () -> Void

    private func time(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = day.entry?.manualSleep?.timeZone ?? .current
        return date.formatted(style)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(today ? "Last night" : "Sleep ending on this date", systemImage: "moon.stars.fill")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                Spacer()
                Button(day.entry?.manualSleep == nil ? "Log manually" : "Edit sleep", action: edit)
                    .font(Theme.body.weight(.semibold))
                    .foregroundStyle(Theme.accentInk.resolve(scheme))
                    .frame(minHeight: 44)
            }
            if let hours = day.hours, let start = day.start, let end = day.end {
                Text(HealthSnapshot.duration(hours: hours))
                    .scaledFont(36, weight: .bold, design: .rounded)
                    .accessibilityLabel("\(HealthSnapshot.duration(hours: hours)) asleep")
                HStack {
                    Label(time(start), systemImage: "bed.double")
                        .accessibilityLabel("Fell asleep \(time(start))")
                    Spacer()
                    Label(time(end), systemImage: "sunrise")
                        .accessibilityLabel("Woke up \(time(end))")
                }
                .font(Theme.body.weight(.medium))
                if let night = day.night {
                    if night.stageHours.keys.contains(where: { $0 != .unspecified }) {
                        SleepStagesView(night: night)
                    } else {
                        Text("This recording includes sleep time only.")
                            .font(Theme.caption)
                    }
                    Label(night.sources.joined(separator: ", "), systemImage: "heart.text.square")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                } else {
                    let zone = day.entry?.manualSleep?.timeZone ?? .current
                    Label(zone == .current ? "Entered by hand" : "Entered by hand · \(zone.identifier)", systemImage: "pencil")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                }
            } else {
                Text("No sleep recorded")
                    .font(Theme.title)
                Text("Log when you fell asleep and woke up, or sync a watch that shares sleep with Apple Health.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            }
        }
        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
        .card()
    }
}

private extension SleepStage {
    var title: String {
        switch self {
        case .awake: "Awake"
        case .rem: "REM"
        case .core: "Core"
        case .deep: "Deep"
        case .unspecified: "Unstaged"
        }
    }

    func color(_ scheme: ColorScheme) -> Color {
        switch self {
        case .awake: ModeColor(light: 0xAE4828, dark: 0xFF987C).resolve(scheme)
        case .rem: ModeColor(light: 0x007980, dark: 0x51DCD4).resolve(scheme)
        case .core: Theme.series.resolve(scheme)
        case .deep: ModeColor(light: 0x6040BD, dark: 0xAA90FF).resolve(scheme)
        case .unspecified: Theme.inkMuted.resolve(scheme)
        }
    }
}

/// Each row shares the same clock. No segment is drawn across a recording gap.
private struct SleepStagesView: View {
    @Environment(\.colorScheme) private var scheme
    let night: SleepNight

    var body: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 6) {
            ForEach(SleepStage.allCases, id: \.self) { stage in
                if let hours = night.stageHours[stage], hours > 0 {
                    GridRow {
                        Text(stage.title).gridColumnAlignment(.leading)
                        track(stage)
                        Text(HealthSnapshot.duration(hours: hours))
                            .monospacedDigit()
                            .gridColumnAlignment(.trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .font(.caption.weight(.medium))
    }

    private func track(_ stage: SleepStage) -> some View {
        let span = max(night.end.timeIntervalSince(night.start), 1)
        let color = stage.color(scheme)
        return Canvas { context, size in
            for segment in night.segments where segment.stage == stage {
                let left = segment.start.timeIntervalSince(night.start) / span
                let fraction = segment.end.timeIntervalSince(segment.start) / span
                let frame = CGRect(
                    x: left * size.width, y: 0, width: max(1, fraction * size.width), height: size.height
                )
                context.fill(Path(roundedRect: frame, cornerRadius: 2), with: .color(color))
            }
        }
        .frame(height: 18)
        .background(Theme.surfaceRaised.resolve(scheme), in: RoundedRectangle(cornerRadius: 3))
        .accessibilityHidden(true)
    }
}

struct SleepTrendView: View {
    @Environment(\.colorScheme) private var scheme
    let history: LifestyleHistory
    let selected: CalendarDay
    let select: (CalendarDay) -> Void
    let goalMinutes: Int
    @State private var range = 7
    @State private var selectedIndex: Int?

    var body: some View {
        let days = Array(history.days.suffix(range))
        let hours = days.compactMap(\.hours)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Sleep trend").font(Theme.headline)
                Spacer()
                Picker("Trend range", selection: $range) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 170)
            }
            if !hours.isEmpty {
                let average = hours.reduce(0, +) / Double(hours.count)
                Text("\(HealthSnapshot.duration(hours: average)) average")
                    .font(Theme.title)
                chart(days)
                HStack {
                    Text("\(hours.count) of \(range) nights recorded")
                    Spacer()
                    if goalMinutes > 0 {
                        let reached = hours.count { $0 * 60 >= Double(goalMinutes) }
                        Text("\(reached) at goal")
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                DisclosureGroup("Nightly totals") {
                    ForEach(days.reversed()) { day in
                        Button { select(day.id) } label: {
                            HStack {
                                Text(day.day.formatted(.dateTime.weekday().month().day()))
                                Spacer()
                                Text(day.hours.map(HealthSnapshot.duration(hours:)) ?? "No record")
                                    .monospacedDigit()
                            }
                            .frame(minHeight: 36)
                        }
                    }
                }
                .font(Theme.caption)
            } else {
                Text("No nights recorded in the last week. Choose 30 days to see earlier sleep.")
                    .font(Theme.caption)
            }
        }
        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
        .card()
    }

    private func chart(_ days: [LifestyleDay]) -> some View {
        Chart {
            ForEach(days.indices, id: \.self) { index in
                let day = days[index]
                if let hours = day.hours {
                    BarMark(x: .value("Wake date", index), y: .value("Time asleep", hours))
                        .foregroundStyle(Theme.series.resolve(scheme))
                        .cornerRadius(3)
                        .opacity(day.id == selected ? 1 : 0.65)
                        .accessibilityLabel(day.day.formatted(date: .abbreviated, time: .omitted))
                        .accessibilityValue(HealthSnapshot.duration(hours: hours))
                }
            }
            if goalMinutes > 0 {
                RuleMark(y: .value("Sleep goal", Double(goalMinutes) / 60))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            }
        }
        .chartXScale(domain: -0.5...(Double(days.count) - 0.5))
        .chartXAxis {
            AxisMarks(values: range == 7 ? Array(0..<7) : [0, 7, 14, 21, 29]) { value in
                if let index = value.as(Int.self), days.indices.contains(index) {
                    AxisValueLabel {
                        if range == 7 {
                            Text(days[index].day, format: .dateTime.weekday(.narrow))
                        } else {
                            Text(days[index].day, format: .dateTime.month(.abbreviated).day())
                        }
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Theme.gridline.resolve(scheme))
                if let hours = value.as(Double.self) {
                    AxisValueLabel { Text("\(hours.formatted())h") }
                }
            }
        }
        .chartXSelection(value: $selectedIndex)
        .onChange(of: selectedIndex) { _, index in
            if let index, days.indices.contains(index) { select(days[index].id) }
        }
        .frame(height: 128)
    }
}

/// Keep the preferred clock time through travel, but count actual elapsed time
/// back from tomorrow's wake date across daylight saving changes.
struct SleepGoalView: View {
    let today: CalendarDay
    @Binding var goalMinutes: Int
    @AppStorage("sleep.wakeMinutes") private var wakeMinutes = 7 * 60

    private var wake: Date {
        today.adding(days: 1).at(ClockTime(minutesSinceMidnight: wakeMinutes), in: .current)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Sleep goal", systemImage: "bed.double").font(Theme.headline)
                Spacer()
                Picker("Sleep goal", selection: $goalMinutes) {
                    Text("Off").tag(0)
                    ForEach(Array(stride(from: 240, through: 720, by: 15)), id: \.self) { minutes in
                        Text(HealthSnapshot.duration(hours: Double(minutes) / 60)).tag(minutes)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            if goalMinutes > 0 {
                DatePicker("Wake tomorrow", selection: Binding(
                    get: { wake },
                    set: { date in
                        let calendar = Calendar.current
                        wakeMinutes = calendar.component(.hour, from: date) * 60
                            + calendar.component(.minute, from: date)
                    }
                ), displayedComponents: .hourAndMinute)
                let bedtime = wake.addingTimeInterval(-Double(goalMinutes) * 60)
                LabeledContent("Asleep by", value: bedtime.formatted(.dateTime.weekday().hour().minute()))
            }
        }
        .font(Theme.body)
        .card()
    }
}

struct SleepRecoveryView: View {
    @Environment(\.colorScheme) private var scheme
    let day: LifestyleDay

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recovery on wake day").font(Theme.headline)
            if let hrv = day.overnightHRV {
                LabeledContent("Sleeping HRV (SDNN)", value: "\(hrv.rounded().formatted()) ms")
            }
            if let rate = day.restingHeartRate {
                LabeledContent("Resting heart rate", value: "\(rate.rounded().formatted()) bpm")
            }
            if let report = day.checkIn {
                LabeledContent("Your check-in", value: report.displayName)
            }
        }
        .font(Theme.body)
        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
        .card()
    }
}
