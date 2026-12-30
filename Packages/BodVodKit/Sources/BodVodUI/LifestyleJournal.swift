import BodVodCore
import SwiftUI

struct DailyLogView: View {
    @Environment(\.colorScheme) private var scheme
    let model: AppModel
    let day: LifestyleDay
    let edit: (CalendarDay) -> Void
    let select: (CalendarDay) -> Void

    private var recent: [LifestyleEntry] {
        model.profile.lifestyleEntries.filter { !$0.habits.isEmpty || !$0.note.isEmpty }
    }

    var body: some View {
        let entry = day.entry
        let logged = entry.map { !$0.habits.isEmpty || !$0.note.isEmpty } ?? false
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Daily habits", subtitle: logged ? nil :
                "Pick a few habits to track. Compare them with your sleep and check-in the next day.")
            if let entry, logged { HabitSummary(entry: entry) }
            Button { edit(day.id) } label: {
                Label(logged ? "Edit log" : "Log habits", systemImage: "square.and.pencil")
            }
            .buttonStyle(.primary)
        }
        .card()

        dayContext

        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent logs").font(Theme.headline)
                ForEach(recent.prefix(7)) { log in
                    Button { select(log.id) } label: {
                        HStack {
                            Text(log.day.formatted(.dateTime.weekday().month().day()))
                            Spacer()
                            Text(log.habits.isEmpty ? "Note" : "\(log.habits.count) answered")
                                .font(Theme.caption)
                            Image(systemName: log.id == day.id ? "checkmark" : "chevron.right")
                                .font(.caption.weight(.bold))
                        }
                        .frame(minHeight: 38)
                        .contentShape(Rectangle())
                    }
                    .font(Theme.body)
                }
            }
            .card()
        }
    }

    @ViewBuilder private var dayContext: some View {
        let health = model.healthReading
        let steps = Calendar.current.isDate(day.day, inSameDayAs: model.asOf)
            ? model.stepsToday : health?.dailySteps[day.day]
        let training = model.sessions.filter {
            !$0.isInProgress && Calendar.current.isDate($0.startedAt, inSameDayAs: day.day)
        }
        let outside = model.countedOutsideWorkouts.filter { Calendar.current.isDate($0.start, inSameDayAs: day.day) }
        if steps != nil || !training.isEmpty || !outside.isEmpty || day.checkIn != nil || day.hours != nil {
            VStack(alignment: .leading, spacing: 12) {
                Text("On this day").font(Theme.headline)
                if let hours = day.hours {
                    LabeledContent("Sleep", value: HealthSnapshot.duration(hours: hours))
                }
                if let report = day.checkIn {
                    LabeledContent("Check-in", value: report.displayName)
                }
                if let steps {
                    LabeledContent("Steps", value: steps.rounded().formatted())
                }
                if !training.isEmpty {
                    LabeledContent("BodVod workouts", value: training.count.formatted())
                }
                ForEach(outside) { workout in
                    LabeledContent(workout.kind.displayName.capitalized, value: "\(workout.minutes.rounded().formatted()) min")
                }
            }
            .font(Theme.body)
            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            .card()
        }
    }
}

struct HabitSummary: View {
    @Environment(\.colorScheme) private var scheme
    let entry: LifestyleEntry

    var body: some View {
        ForEach([true, false], id: \.self) { answer in
            let names = entry.habits.filter { $0.value == answer }.keys.map(\.displayName).sorted()
            if !names.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(answer ? "Yes" : "No")
                        .font(Theme.body.weight(.semibold))
                        .frame(width: 36, alignment: .leading)
                    Text(names.joined(separator: ", "))
                        .font(Theme.body)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                }
                .accessibilityElement(children: .combine)
            }
        }
        if !entry.note.isEmpty {
            Text(entry.note).font(Theme.body).textSelection(.enabled)
        }
    }
}

/// The two editors share a journal day, but saving one only changes its fields.
/// A watch interval is never copied into an editable or persisted value.
struct LifestyleEdit: Identifiable {
    enum Section { case habits, sleep }
    let id = UUID()
    let section: Section
    let entry: LifestyleEntry

    @MainActor init(section: Section, day: CalendarDay, model: AppModel) {
        self.section = section
        let date = day.start(in: .current)
        entry = model.lifestyleEntry(on: date) ?? LifestyleEntry(day: date)
    }
}

struct LifestyleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let model: AppModel
    let edit: LifestyleEdit
    @State private var answers: [LifestyleHabit: Bool]
    @State private var note: String
    @State private var customName = ""
    @State private var customHabits: [LifestyleHabit]
    @State private var start: Date
    @State private var end: Date
    @State private var isSaving = false
    @State private var failed = false
    @State private var confirmRemoval = false
    @State private var confirmOverride = false

    init(model: AppModel, edit: LifestyleEdit) {
        self.model = model
        self.edit = edit
        let entry = edit.entry
        _answers = State(initialValue: entry.habits)
        _note = State(initialValue: entry.note)
        let customs = Set(model.profile.lifestyleEntries.flatMap { $0.habits.keys.filter(\.isCustom) })
        _customHabits = State(initialValue: customs.sorted { $0.displayName < $1.displayName })
        let morning = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: entry.day) ?? entry.day
        let wake = entry.manualSleep?.end ?? min(morning, model.asOf)
        _end = State(initialValue: wake)
        _start = State(initialValue: entry.manualSleep?.start ?? wake.addingTimeInterval(-8 * 3600))
    }

    private var isSleep: Bool { edit.section == .sleep }
    private var zone: TimeZone { edit.entry.manualSleep?.timeZone ?? .current }
    private var existing: Bool {
        isSleep ? edit.entry.manualSleep != nil : !edit.entry.habits.isEmpty || !edit.entry.note.isEmpty
    }
    private var sleep: ManualSleep? { ManualSleep(start: start, end: end, timeZone: zone) }

    private var canSave: Bool {
        if isSleep { return sleep != nil }
        return customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!answers.isEmpty || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gutter) {
                    Text(edit.entry.day.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
                        .font(Theme.title)
                    if isSleep { sleepForm } else { habitsForm }
                    if existing {
                        Button(isSleep ? "Remove manual sleep" : "Delete habits and note", role: .destructive) {
                            confirmRemoval = true
                        }
                        .frame(minHeight: 44)
                    }
                }
                .padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            .navigationTitle(isSleep ? "Log sleep" : "Log habits")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if isSleep, !existing, model.healthReading?.sleepNights.contains(where: {
                            $0.day == edit.entry.day
                        }) == true {
                            confirmOverride = true
                        } else {
                            save()
                        }
                    }
                    .disabled(!canSave)
                }
            }
            .disabled(isSaving)
            .confirmationDialog("Use manual sleep instead of the watch recording?",
                                isPresented: $confirmOverride, titleVisibility: .visible) {
                Button("Use manual sleep") { save() }
            } message: {
                Text("This changes sleep trends and training for this date. Remove the manual entry to see the watch stages and overnight HRV again.")
            }
            .confirmationDialog(
                isSleep ? "Remove this manual sleep entry?" : "Delete this day’s habits and note?",
                isPresented: $confirmRemoval, titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) { save(remove: true) }
            }
            .alert("Couldn’t save this entry", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your changes are still here. Check the date and device storage, then try again.")
            }
        }
        .interactiveDismissDisabled(isSaving)
        #if os(macOS)
        .frame(minWidth: 430, minHeight: 520)
        #endif
    }

    private var sleepForm: some View {
        var calendar = Calendar.current
        calendar.timeZone = zone
        let wakeDay = edit.entry.id.start(in: calendar)
        let previous = edit.entry.id.adding(days: -1).start(in: calendar)
        let dayEnd = edit.entry.id.adding(days: 1).start(in: calendar).addingTimeInterval(-1)
        let latest = min(dayEnd, model.followsWallClock ? Date() : model.asOf)
        return VStack(alignment: .leading, spacing: 16) {
            DatePicker("Fell asleep", selection: $start, in: previous...max(previous, latest))
            DatePicker("Woke up", selection: $end, in: wakeDay...max(wakeDay, latest), displayedComponents: .hourAndMinute)
            if let sleep {
                Text(HealthSnapshot.duration(hours: sleep.hours)).font(Theme.title)
            } else {
                Text("Choose a start before waking, from 1 minute to 24 hours apart.")
                    .font(Theme.caption)
            }
            if zone != .current {
                Text("Times shown in \(zone.identifier)").font(Theme.caption)
            }
            Text("The date above is the day you woke up. Manual sleep takes priority for trends and training. Remove it to use watch data again.")
                .font(Theme.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
        .font(Theme.body)
        .environment(\.timeZone, zone)
        .card()
    }

    @ViewBuilder private var habitsForm: some View {
        Text("Answer what you remember. Tap a selected answer again to clear it. Skipped habits stay out of comparisons.")
            .font(Theme.caption)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        VStack(spacing: 8) {
            ForEach(customHabits + LifestyleHabit.allCases) { habit in
                HStack(spacing: 8) {
                    Image(systemName: habit.symbol)
                        .foregroundStyle(Theme.accentInk.resolve(scheme))
                        .frame(width: 22)
                    Text(habit.displayName).font(Theme.body)
                    Spacer(minLength: 0)
                    answerButton(true, habit: habit)
                    answerButton(false, habit: habit)
                }
            }
        }
        .card()
        VStack(alignment: .leading, spacing: 10) {
            Text("Custom habit").font(Theme.headline)
            TextField("e.g. Evening walk", text: $customName)
                .textFieldStyle(.roundedBorder)
            let habit = LifestyleHabit(customName: customName)
            if let habit, !customHabits.contains(habit) {
                HStack {
                    ForEach([true, false], id: \.self) { value in
                        Button(value ? "Add as Yes" : "Add as No") {
                            customHabits.insert(habit, at: 0)
                            answers[habit] = value
                            customName = ""
                        }
                        .buttonStyle(.secondary)
                    }
                }
            } else if !customName.isEmpty {
                Text("Use a unique name up to \(LifestyleHabit.customNameLimit) characters.")
                    .font(Theme.caption)
            }
            Text("Note").font(Theme.headline).padding(.top, 6)
            TextField("Anything else about the day?", text: $note, axis: .vertical)
                .lineLimit(2...6)
                .textFieldStyle(.roundedBorder)
                .onChange(of: note) { _, text in
                    if text.count > LifestyleEntry.noteLimit { note = String(text.prefix(LifestyleEntry.noteLimit)) }
                }
            Text("\(note.count) / \(LifestyleEntry.noteLimit)")
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
        .card()
    }

    private func answerButton(_ value: Bool, habit: LifestyleHabit) -> some View {
        let selected = answers[habit] == value
        let label = value ? "Yes" : "No"
        return Button {
            answers[habit] = selected ? nil : value
        } label: {
            Text(label)
                .font(Theme.body.weight(.semibold))
                .padding(.horizontal, 6)
                .frame(minWidth: 50, minHeight: 44)
                .foregroundStyle(selected ? Theme.onAccent.resolve(scheme) : Theme.inkSecondary.resolve(scheme))
                .background(
                    selected ? Theme.accent.resolve(scheme) : Theme.surfaceRaised.resolve(scheme),
                    in: RoundedRectangle(cornerRadius: 12)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(habit.displayName), \(label)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func save(remove: Bool = false) {
        guard !isSaving else { return }
        var entry = model.lifestyleEntry(on: edit.entry.day) ?? LifestyleEntry(day: edit.entry.day)
        if isSleep {
            entry.manualSleep = remove ? nil : sleep
        } else {
            entry.habits = remove ? [:] : answers
            entry.note = remove ? "" : note
        }
        isSaving = true
        Task {
            if await model.saveLifestyleEntry(entry) { dismiss() }
            else { failed = true }
            isSaving = false
        }
    }
}
