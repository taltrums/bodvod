import BodVodCore
import SwiftUI

// Planning when you train: a month at a glance, the day you pick, and your usual week.
//
// Days gone by show what you logged, and days from today on show what is planned. A
// planned day that passes with nothing logged shows nothing: a missed day is never
// marked, so the calendar doesn't read like a register to keep up with.

/// The schedule, opened from Today and from Settings.
struct ScheduleView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var model: AppModel
    @State private var month: CalendarMonth
    @State private var selected: CalendarDay
    @State private var dayToPlan: DayToPlan?

    /// How many months ahead the calendar goes. The schedule keeps a plan for every
    /// day of the next four.
    static let monthsAhead = 3

    init(model: AppModel) {
        self.model = model
        _month = State(initialValue: CalendarMonth(containing: model.today))
        _selected = State(initialValue: model.today)
    }

    var body: some View {
        let counts = model.workoutCountsByDay
        VStack(alignment: .leading, spacing: Theme.gutter) {
            monthCard(counts)
            dayCard(counts)
            UsualWeekEditor(model: model)
            SettingsRowGroup {
                NavigationLink {
                    SettingsDetailPage("Reminders") {
                        ReminderSettings(model: model, linksToSchedule: false)
                    }
                } label: {
                    SettingsRow(
                        title: "Reminders",
                        symbolName: "bell",
                        value: model.reminderSettings.isAnyOn ? "On" : "Off"
                    )
                }
                .buttonStyle(.plain)
            }
            SettingsNote("Kept with your profile on this phone, and in the backups you make.")
        }
        .sheet(item: $dayToPlan) { item in
            PlanDaySheet(model: model, day: item.day)
        }
    }

    // MARK: The month

    private func monthCard(_ counts: [CalendarDay: Int]) -> some View {
        let current = CalendarMonth(containing: model.today)
        let latest = current.adding(months: Self.monthsAhead)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                Text(month.first.formatted(.dateTime.month(.wide).year()))
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if month != current {
                    Button("Today") {
                        month = current
                        selected = model.today
                    }
                    .font(Theme.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accentInk.resolve(scheme))
                    .frame(minHeight: 44)
                }
                monthButton(
                    "chevron.left", label: "Previous month",
                    to: month.adding(months: -1), isEnabled: month > earliestMonth
                )
                monthButton(
                    "chevron.right", label: "Next month",
                    to: month.adding(months: 1), isEnabled: month < latest
                )
            }
            // Seven columns don't fit the largest text sizes, so the days become a list.
            if typeSize.isAccessibilitySize {
                dayList(counts)
            } else {
                grid(counts)
            }
            legend
        }
        .card(padding: 12)
    }

    /// The first month with a workout logged, or this one.
    private var earliestMonth: CalendarMonth {
        let current = CalendarMonth(containing: model.today)
        guard let first = model.sessions.map(\.startedAt).min() else { return current }
        return min(CalendarMonth(containing: CalendarDay(first, calendar: .current)), current)
    }

    private func monthButton(
        _ symbolName: String, label: String, to target: CalendarMonth, isEnabled: Bool
    ) -> some View {
        Button {
            month = target
        } label: {
            Image(systemName: symbolName)
                .scaledFont(15, weight: .semibold)
                .foregroundStyle(
                    isEnabled ? Theme.accentInk.resolve(scheme) : Theme.inkMuted.resolve(scheme)
                )
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }

    private func grid(_ counts: [CalendarDay: Int]) -> some View {
        let calendar = Calendar.current
        let cells = month.cells(firstWeekday: calendar.firstWeekday)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            GridRow {
                ForEach(TrainingSchedule.week(startingOn: calendar.firstWeekday), id: \.self) { weekday in
                    Text(Self.symbol(symbols, weekday))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            ForEach(0..<(cells.count / 7), id: \.self) { row in
                GridRow {
                    ForEach(0..<7, id: \.self) { column in
                        if let day = cells[row * 7 + column] {
                            ScheduleDayCell(
                                day: day,
                                status: model.status(of: day, counts: counts),
                                isToday: day == model.today,
                                isSelected: day == selected
                            ) {
                                selected = day
                            }
                        } else {
                            Color.clear
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }

    /// The month as a list, for the largest text sizes.
    private func dayList(_ counts: [CalendarDay: Int]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(month.days, id: \.self) { day in
                let status = model.status(of: day, counts: counts)
                let isSelected = day == selected
                Button {
                    selected = day
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated).day()))
                            .font(Theme.body.weight(day == model.today ? .bold : .regular))
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        if let words = status.words, let symbolName = status.symbolName {
                            Label {
                                Text(words)
                                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                            } icon: {
                                Image(systemName: symbolName)
                                    .foregroundStyle(status.tint(scheme))
                            }
                            .font(Theme.caption)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSelected ? Theme.accent.resolve(scheme).opacity(0.18) : .clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    /// What the marks mean. Each day says it in words to VoiceOver already.
    private var legend: some View {
        let items: [DayStatus] = [.trained(workouts: 1), .planned(nil), .rest, .notTraining]
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { legendItems(items) }
            VStack(alignment: .leading, spacing: 6) { legendItems(items) }
        }
        .accessibilityHidden(true)
    }

    private func legendItems(_ items: [DayStatus]) -> some View {
        ForEach(items, id: \.self) { status in
            HStack(spacing: 4) {
                Image(systemName: status.symbolName ?? "circle")
                    .scaledFont(10, weight: .semibold)
                    .foregroundStyle(status.tint(scheme))
                Text(status.legendName)
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize()
            }
        }
    }

    // MARK: The day

    private func dayCard(_ counts: [CalendarDay: Int]) -> some View {
        let today = model.today
        let status = model.status(of: selected, counts: counts)
        let plan = model.schedule.plan(on: selected)
        let isAhead = selected >= today
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selected.name(today: today))
                    .font(Theme.title)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                // "Today" and "Tomorrow" say which date they are.
                if abs(today.days(until: selected)) <= 1 {
                    Text(selected.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
            }
            .accessibilityElement(children: .combine)

            Label {
                Text(Self.words(for: status, plan: plan, isAhead: isAhead))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: status.symbolName ?? "calendar")
                    .foregroundStyle(status.tint(scheme))
            }
            .font(Theme.body)

            ForEach(model.workouts(on: selected)) { session in
                workoutRow(session)
            }

            if isAhead {
                Button {
                    dayToPlan = DayToPlan(day: selected)
                } label: {
                    Label(Self.planButtonTitle(plan), systemImage: "clock")
                }
                .buttonStyle(.primary)
            }
        }
        .card()
    }

    private func workoutRow(_ session: WorkoutSession) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "figure.strengthtraining.traditional")
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            Text(session.title.isEmpty ? "Workout" : session.title)
                .font(Theme.body)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Spacer(minLength: 8)
            Text(session.startedAt.formatted(date: .omitted, time: .shortened))
                .font(Theme.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
        .accessibilityElement(children: .combine)
    }

    /// The selected day, in words.
    static func words(for status: DayStatus, plan: DayPlan, isAhead: Bool) -> String {
        switch status {
        case .planned(let time):
            guard case .usual = plan else { return status.words ?? "" }
            return time.map { "Your usual day, at \($0.formatted())" } ?? "Your usual day, no time set"
        case .nothing:
            return isAhead ? "Nothing planned" : "Nothing logged"
        default:
            return status.words ?? ""
        }
    }

    static func planButtonTitle(_ plan: DayPlan) -> String {
        switch plan {
        case .usual(nil): "Set a time"
        case .usual, .planned: "Change the time"
        case .none, .notTraining: "Plan this day"
        }
    }

    /// A weekday's entry from one of `Calendar`'s symbol lists, Sunday first.
    static func symbol(_ symbols: [String], _ weekday: Int) -> String {
        symbols.indices.contains(weekday - 1) ? symbols[weekday - 1] : ""
    }
}

/// One day of the month: its date, and a mark for what happened or is planned.
struct ScheduleDayCell: View {
    @Environment(\.colorScheme) private var scheme
    let day: CalendarDay
    let status: DayStatus
    let isToday: Bool
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            VStack(spacing: 2) {
                Text(day.day, format: .number)
                    .scaledFont(15, weight: isToday ? .bold : .regular)
                    .monospacedDigit()
                    .foregroundStyle(
                        isToday ? Theme.accentInk.resolve(scheme) : Theme.inkPrimary.resolve(scheme)
                    )
                // Always there, so every row of the month is the same height.
                Image(systemName: status.symbolName ?? "circle")
                    .scaledFont(10, weight: .semibold)
                    .foregroundStyle(status.tint(scheme))
                    .opacity(status.symbolName == nil ? 0 : 1)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(shape.fill(isSelected ? Theme.accent.resolve(scheme).opacity(0.18) : .clear))
            .overlay(shape.strokeBorder(isSelected ? Theme.accent.resolve(scheme) : .clear, lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            day.formatted(.dateTime.weekday(.wide).day().month(.wide)) + (isToday ? ", today" : "")
        )
        .accessibilityValue(status.words ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Planning a day

/// A day to open ``PlanDaySheet`` for.
struct DayToPlan: Identifiable {
    let day: CalendarDay
    var id: String { day.isoString }
}

/// A time for one day, or not training then. Opened from the schedule, from Today, and
/// from a reminder's "Other time…".
struct PlanDaySheet: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: AppModel
    let day: CalendarDay
    @State private var time: Date

    /// Where the picker starts when there is no time anywhere yet, and no habit to go by.
    static let suggestedTime = ClockTime(hour: 18, minute: 0)

    init(model: AppModel, day: CalendarDay) {
        self.model = model
        self.day = day
        let schedule = model.schedule
        let start = schedule.plan(on: day).time ?? schedule.usualTime
            ?? model.habitualStartTime ?? Self.suggestedTime
        _time = State(initialValue: start.pickerDate)
    }

    var body: some View {
        let schedule = model.schedule
        let plan = schedule.plan(on: day)
        let picked = ClockTime(pickerDate: time)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gutter) {
                    Text(Self.current(plan))
                        .font(Theme.body)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)

                    DatePicker("Start time", selection: $time, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        #if os(iOS)
                        .datePickerStyle(.wheel)
                        #endif
                        .frame(maxWidth: .infinity)

                    VStack(spacing: 8) {
                        Button("Plan for \(picked.formatted())") {
                            model.setPlan(picked, on: day)
                            dismiss()
                        }
                        .buttonStyle(.primary)

                        // Without a usual week every day is asked about, so saying no
                        // to one is worth having there too.
                        if plan != .notTraining, plan.isTraining || !schedule.hasUsualWeek {
                            Button(notTrainingTitle) {
                                model.setPlan(nil, on: day)
                                dismiss()
                            }
                            .buttonStyle(.secondaryFullWidth)
                        }

                        if schedule.isChanged(day) {
                            Button(schedule.hasUsualWeek ? "Back to your usual week" : "Clear this day") {
                                model.resetToUsual(day)
                                dismiss()
                            }
                            .buttonStyle(.secondaryFullWidth)
                        }
                    }
                }
                .padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            .navigationTitle(day.name(today: model.today))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var notTrainingTitle: String {
        switch model.today.days(until: day) {
        case 0: "Not training today"
        case 1: "Not training tomorrow"
        default: "Not training this day"
        }
    }

    /// What the day has now.
    static func current(_ plan: DayPlan) -> String {
        switch plan {
        case .usual(let time?): "One of your usual days, at \(time.formatted())."
        case .usual(nil): "One of your usual days, with no time set."
        case .planned(let time): "Planned for \(time.formatted())."
        case .notTraining: "You said you're not training this day."
        case .none: "Nothing planned yet."
        }
    }
}

// MARK: - Your usual week

/// The days and time you usually train. Sessions per week follows the days.
struct UsualWeekEditor: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel

    var body: some View {
        let schedule = model.schedule
        let calendar = Calendar.current
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        let names = calendar.standaloneWeekdaySymbols
        VStack(alignment: .leading, spacing: 10) {
            SettingsGroupTitle(title: "Your usual week", info: .schedule)

            HStack(spacing: 6) {
                ForEach(TrainingSchedule.week(startingOn: calendar.firstWeekday), id: \.self) { weekday in
                    let isOn = schedule.usualWeekdays.contains(weekday)
                    Button {
                        var days = schedule.usualWeekdays
                        if isOn {
                            days.remove(weekday)
                        } else {
                            days.insert(weekday)
                        }
                        model.setUsualWeekdays(days)
                    } label: {
                        Text(ScheduleView.symbol(letters, weekday))
                            .scaledFont(13, weight: .semibold)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(
                                Circle().fill(isOn
                                    ? Theme.accent.resolve(scheme)
                                    : Theme.surfaceRaised.resolve(scheme))
                            )
                            .foregroundStyle(isOn
                                ? Theme.onAccent.resolve(scheme)
                                : Theme.inkSecondary.resolve(scheme))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(ScheduleView.symbol(names, weekday))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .sensoryFeedback(.selection, trigger: schedule.usualWeekdays)

            HStack(spacing: 8) {
                Text("Usual time")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                Spacer()
                if let time = schedule.usualTime {
                    DatePicker(
                        "Usual time",
                        selection: Binding(
                            get: { time.pickerDate },
                            set: { model.setUsualTime(ClockTime(pickerDate: $0)) }
                        ),
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                    Button {
                        model.setUsualTime(nil)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove the usual time")
                } else {
                    Button("Add a time") {
                        model.setUsualTime(model.habitualStartTime ?? PlanDaySheet.suggestedTime)
                    }
                    .buttonStyle(.secondary)
                }
            }

            if let suggestion = model.usualTimeSuggestion {
                UsualTimeSuggestionView(model: model, suggestion: suggestion)
            }

            SettingsNote(
                schedule.hasUsualWeek
                    ? "\(schedule.usualWeekdays.count) "
                        + (schedule.usualWeekdays.count == 1 ? "day" : "days")
                        + " a week. Sessions per week follows them, and any single day can "
                        + "still be changed on the calendar."
                    : "Pick the days you usually train. They show as planned on the "
                        + "calendar, and the reminders follow them."
            )
        }
        .card(padding: 12)
    }
}

/// When your workouts have been starting, offered as your usual time. Only ever an
/// offer: one tap to take it, one to leave it for a few weeks.
struct UsualTimeSuggestionView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    let suggestion: UsualTimeSuggestion

    var body: some View {
        let time = suggestion.time.formatted()
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(Self.words(suggestion, usual: model.schedule.usualTime))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "clock.arrow.circlepath")
                    .foregroundStyle(Theme.accentInk.resolve(scheme))
            }
            .font(Theme.caption)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons(time) }
                VStack(alignment: .leading, spacing: 8) { buttons(time) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.surfaceRaised.resolve(scheme))
        )
    }

    @ViewBuilder private func buttons(_ time: String) -> some View {
        Button("Make it \(time)") {
            model.setUsualTime(suggestion.time)
        }
        .buttonStyle(.secondary)
        Button("Not now") {
            model.dismissUsualTimeSuggestion()
        }
        .buttonStyle(.secondary)
    }

    /// "7 of your last 9 workouts started around 18:30. Your usual time is 07:00."
    static func words(_ suggestion: UsualTimeSuggestion, usual: ClockTime?) -> String {
        let share = suggestion.matching == suggestion.counted
            ? "All of your last \(suggestion.counted)"
            : "\(suggestion.matching) of your last \(suggestion.counted)"
        let started = share + " workouts started around \(suggestion.time.formatted())."
        guard let usual else { return started + " Make that your usual time?" }
        return started + " Your usual time is \(usual.formatted())."
    }
}

// MARK: - Showing days and times

extension DayStatus {
    /// A shape for each state, so the calendar never rests on colour alone.
    var symbolName: String? {
        switch self {
        case .trained: "checkmark.circle.fill"
        case .planned: "circle"
        case .rest: "moon.zzz"
        case .notTraining: "minus.circle"
        case .nothing: nil
        }
    }

    /// Whether a workout was logged that day.
    var isTrained: Bool {
        switch self {
        case .trained: true
        default: false
        }
    }

    /// Its name in the calendar's legend.
    var legendName: String {
        switch self {
        case .trained: "Trained"
        case .planned: "Planned"
        case .rest: "Rest day"
        case .notTraining: "Not training"
        case .nothing: ""
        }
    }

    /// In words: "Planned for 18:00". `nil` for a day with nothing on it.
    var words: String? {
        switch self {
        case .trained(let workouts): workouts == 1 ? "Trained" : "Trained, \(workouts) workouts"
        case .planned(let time): time.map { "Planned for \($0.formatted())" } ?? "Planned, no time set"
        case .rest: "Rest day"
        case .notTraining: "Not training"
        case .nothing: nil
        }
    }

    func tint(_ scheme: ColorScheme) -> Color {
        switch self {
        case .trained: Theme.statusInk(Theme.statusGood, scheme)
        case .planned: Theme.inkSecondary.resolve(scheme)
        case .rest, .notTraining, .nothing: Theme.inkMuted.resolve(scheme)
        }
    }
}

extension CalendarDay {
    /// As the phone writes dates, read in the Gregorian calendar the plan is kept in.
    func formatted(_ style: Date.FormatStyle) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        var style = style
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return start(in: calendar).formatted(style)
    }

    /// "Today", "Tomorrow", "Yesterday", or "Wednesday 4 November".
    func name(today: CalendarDay) -> String {
        switch today.days(until: self) {
        case 0: "Today"
        case 1: "Tomorrow"
        case -1: "Yesterday"
        default: formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
    }
}

extension ClockTime {
    /// This time on a fixed day, for a time picker: a day with no clock change on it,
    /// so every time of day exists.
    var pickerDate: Date {
        Self.pickerCalendar.date(
            from: DateComponents(year: 2001, month: 1, day: 1, hour: hour, minute: minute)
        ) ?? Date(timeIntervalSinceReferenceDate: 0)
    }

    /// The time a picker shows.
    init(pickerDate date: Date) {
        let parts = Self.pickerCalendar.dateComponents([.hour, .minute], from: date)
        self.init(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }

    private static var pickerCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
}
