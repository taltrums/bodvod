import SwiftUI

struct WorkoutCalendarView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable private var store: WorkoutCalendarStore
    @State private var displayedMonth: Date
    @State private var selectedDate: Date
    @State private var editor: EditorRoute?

    init(store: WorkoutCalendarStore = .shared, initialDate: Date = Date()) {
        self.store = store
        let day = Calendar.current.startOfDay(for: initialDate)
        _selectedDate = State(initialValue: day)
        _displayedMonth = State(
            initialValue: Calendar.current.dateInterval(of: .month, for: day)?.start ?? day
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                monthPicker
                calendarGrid
                agenda
                reminders
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Workout schedule")
        .sheet(item: $editor) { route in
            NavigationStack {
                WorkoutAppointmentEditor(
                    workout: route.workout,
                    defaultDate: route.date,
                    defaultHour: store.preferences.preferredTime.suggestedHour,
                    onSave: { workout in
                        store.save(workout)
                        selectedDate = Calendar.current.startOfDay(for: workout.startsAt)
                        displayedMonth = Calendar.current.dateInterval(of: .month, for: workout.startsAt)?.start ?? displayedMonth
                    },
                    onDelete: route.workout.map { workout in
                        { store.remove(workout) }
                    }
                )
            }
        }
        .task {
            await store.refreshNotifications(requestPermission: true)
        }
    }

    private var monthPicker: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Your plan")
                    .font(Theme.title)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(displayedMonth, format: .dateTime.month(.wide).year())
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
            Spacer()
            Button {
                moveMonth(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel("Previous month")
            Button {
                moveMonth(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel("Next month")
        }
        .buttonStyle(.bordered)
        .tint(Theme.accent.resolve(scheme))
    }

    private var calendarGrid: some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)) {
                ForEach(weekdaySymbols.indices, id: \.self) { index in
                    Text(weekdaySymbols[index])
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .accessibilityHidden(true)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 5) {
                ForEach(monthDays.indices, id: \.self) { index in
                    if let day = monthDays[index] {
                        dayButton(day)
                    } else {
                        Color.clear.frame(height: 42)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .card(padding: 12)
        .accessibilityLabel("Workout calendar")
    }

    private func dayButton(_ day: Date) -> some View {
        let selected = Calendar.current.isDate(day, inSameDayAs: selectedDate)
        let today = Calendar.current.isDateInToday(day)
        let hasWorkout = store.hasWorkout(on: day)
        return Button {
            selectedDate = day
        } label: {
            VStack(spacing: 2) {
                Text(day, format: .dateTime.day())
                    .font(.caption.weight(selected || today ? .bold : .regular))
                    .foregroundStyle(selected
                        ? Color.white
                        : Theme.inkPrimary.resolve(scheme))
                Circle()
                    .fill(selected
                        ? Color.white
                        : Theme.accent.resolve(scheme))
                    .frame(width: 4, height: 4)
                    .opacity(hasWorkout ? 1 : 0)
            }
            .frame(maxWidth: .infinity, minHeight: 42)
            .background {
                Circle()
                    .fill(selected ? Theme.accent.resolve(scheme) : Color.clear)
                    .frame(width: 40, height: 40)
            }
            .overlay {
                if today && !selected {
                    Circle()
                        .stroke(Theme.accent.resolve(scheme), lineWidth: 1)
                        .frame(width: 40, height: 40)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue(hasWorkout ? "Workout scheduled" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var agenda: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedDate, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                        .font(Theme.headline)
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    Text(agendaSubtitle)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
                Spacer()
                Button {
                    editor = EditorRoute(workout: nil, date: selectedDate)
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent.resolve(scheme))
                .accessibilityHint("Schedules a workout on this day")
            }

            if selectedWorkouts.isEmpty {
                Text("Nothing scheduled. Add a workout for this day.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(selectedWorkouts) { workout in
                        Button {
                            editor = EditorRoute(workout: workout, date: selectedDate)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Text(workout.startsAt, format: .dateTime.hour().minute())
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.accent.resolve(scheme))
                                    .frame(width: 62, alignment: .leading)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(workout.title)
                                        .font(Theme.body.weight(.semibold))
                                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                                    if !workout.notes.isEmpty {
                                        Text(workout.notes)
                                            .font(Theme.caption)
                                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if workout.id != selectedWorkouts.last?.id {
                            Divider().overlay(Theme.gridline.resolve(scheme))
                        }
                    }
                }
            }
        }
        .card(padding: 12)
    }

    private var reminders: some View {
        WorkoutCalendarReminderSettings(store: store)
    }

    private var agendaSubtitle: String {
        let count = selectedWorkouts.count
        return count == 0 ? "No workouts yet" : "\(count) scheduled \(count == 1 ? "workout" : "workouts")"
    }

    private var selectedWorkouts: [ScheduledWorkout] {
        store.workouts
            .filter { Calendar.current.isDate($0.startsAt, inSameDayAs: selectedDate) }
            .sorted { $0.startsAt < $1.startsAt }
    }

    private var weekdaySymbols: [String] {
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        let start = max(0, min(symbols.count - 1, Calendar.current.firstWeekday - 1))
        return Array(symbols[start...]) + Array(symbols[..<start])
    }

    private var monthDays: [Date?] {
        let calendar = Calendar.current
        guard let interval = calendar.dateInterval(of: .month, for: displayedMonth),
              let dayRange = calendar.range(of: .day, in: .month, for: displayedMonth)
        else { return [] }
        let firstWeekday = calendar.component(.weekday, from: interval.start)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        let days = dayRange.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: interval.start) }
        return Array<Date?>(repeating: nil, count: leading) + days.map(Optional.some)
    }

    private func moveMonth(by amount: Int) {
        guard let nextMonth = Calendar.current.date(byAdding: .month, value: amount, to: displayedMonth) else {
            return
        }
        displayedMonth = nextMonth
        selectedDate = Calendar.current.startOfDay(for: nextMonth)
    }

    private struct EditorRoute: Identifiable {
        let id = UUID()
        let workout: ScheduledWorkout?
        let date: Date
    }
}

struct WorkoutPlanningPrompt: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var store: WorkoutCalendarStore

    private var date: Date { store.planningDate }
    private var shouldShow: Bool {
        !store.hasWorkout(on: date) && !store.promptWasDismissed(for: date)
    }

    var body: some View {
        if shouldShow {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .foregroundStyle(Theme.accent.resolve(scheme))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.preferences.preferredTime.promptTitle)
                            .font(Theme.body.weight(.semibold))
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        Text("Pick a time that works for you, or skip this one.")
                            .font(Theme.caption)
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    }
                }
                HStack(spacing: 12) {
                    NavigationLink {
                        WorkoutCalendarView(store: store, initialDate: date)
                    } label: {
                        Label("Plan a workout", systemImage: "plus")
                    }
                    .buttonStyle(.secondary)
                    Button(store.preferences.preferredTime == .evening ? "Not tomorrow" : "Not today") {
                        store.dismissPrompt(for: date)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: 12)
        }
    }
}

private struct WorkoutCalendarReminderSettings: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var store: WorkoutCalendarStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsGroupTitle(title: "Reminders")
            preferenceToggle(
                "2 hours before · meal with carbs and protein",
                keyPath: \.mealReminderEnabled
            )
            preferenceToggle(
                "30 minutes before · workout starts",
                keyPath: \.workoutReminderEnabled
            )
            preferenceToggle("Daily planning notification", keyPath: \.planningPromptEnabled)

            VStack(alignment: .leading, spacing: 5) {
                Text("I usually work out")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                Picker("Preferred workout time", selection: Binding(
                    get: { store.preferences.preferredTime },
                    set: { time in
                        var updated = store.preferences
                        updated.preferredTime = time
                        store.updatePreferences(updated)
                    }
                )) {
                    ForEach(PreferredWorkoutTime.allCases, id: \.self) { time in
                        Text(time.title).tag(time)
                    }
                }
                .pickerStyle(.segmented)
                Text(preferenceDescription)
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if store.notificationsBlocked {
                note("Notifications are off for BodVod. Allow them in the Settings app for reminders to arrive.")
            } else {
                note("Reminders are scheduled on this phone. Nothing is sent anywhere.")
            }
        }
        .card(padding: 12)
    }

    private var preferenceDescription: String {
        switch store.preferences.preferredTime {
        case .morning:
            "We’ll ask in the morning about today and suggest 7:00 a.m."
        case .evening:
            "We’ll ask the evening before and suggest 6:00 p.m."
        }
    }

    private func preferenceToggle(
        _ title: String,
        keyPath: WritableKeyPath<WorkoutCalendarPreferences, Bool>
    ) -> some View {
        Toggle(title, isOn: Binding(
            get: { store.preferences[keyPath: keyPath] },
            set: { value in
                var updated = store.preferences
                updated[keyPath: keyPath] = value
                store.updatePreferences(updated)
            }
        ))
        .font(.caption)
        .toggleStyle(.switch)
        .controlSize(.mini)
    }

    private func note(_ value: String) -> some View {
        Text(value)
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct WorkoutAppointmentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var startsAt: Date
    @State private var title: String
    @State private var notes: String

    private let workout: ScheduledWorkout?
    private let onSave: (ScheduledWorkout) -> Void
    private let onDelete: (() -> Void)?

    init(
        workout: ScheduledWorkout?,
        defaultDate: Date,
        defaultHour: Int,
        onSave: @escaping (ScheduledWorkout) -> Void,
        onDelete: (() -> Void)?
    ) {
        self.workout = workout
        self.onSave = onSave
        self.onDelete = onDelete
        _startsAt = State(initialValue: workout?.startsAt ?? Calendar.current.date(
            bySettingHour: defaultHour,
            minute: 0,
            second: 0,
            of: defaultDate
        ) ?? defaultDate)
        _title = State(initialValue: workout?.title ?? "Workout")
        _notes = State(initialValue: workout?.notes ?? "")
    }

    var body: some View {
        Form {
            DatePicker("Date and time", selection: $startsAt, displayedComponents: [.date, .hourAndMinute])
            TextField("Session name", text: $title)
            TextField("Notes (optional)", text: $notes, axis: .vertical)
                .lineLimit(2...4)

            if onDelete != nil {
                Section {
                    Button("Delete workout", role: .destructive) {
                        onDelete?()
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(workout == nil ? "Plan a workout" : "Edit workout")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(ScheduledWorkout(
                        id: workout?.id ?? UUID(),
                        startsAt: startsAt,
                        title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                        notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
                    ))
                    dismiss()
                }
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}
