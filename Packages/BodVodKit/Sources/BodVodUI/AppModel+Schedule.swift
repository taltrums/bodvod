import BodVodCore
import Foundation

// Planning when you train. The plan is on the profile and saved with it; which
// reminders are on is this phone's setting, in `ScheduleStorage`. Whatever changes what
// should be waiting (a plan, a workout, a rest day, a switch) puts the notifications
// back in line through `syncReminders()`.
extension AppModel {
    // MARK: The plan

    /// When you plan to train. Empty until you set it up.
    public var schedule: TrainingSchedule {
        profile.schedule ?? TrainingSchedule()
    }

    /// The day ``asOf`` falls on.
    public var today: CalendarDay {
        CalendarDay(asOf, calendar: .current)
    }

    /// How many workouts were logged on each day, for the calendar.
    public var workoutCountsByDay: [CalendarDay: Int] {
        let calendar = Calendar.current
        return sessions.reduce(into: [:]) { counts, session in
            counts[CalendarDay(session.startedAt, calendar: calendar), default: 0] += 1
        }
    }

    /// Workouts logged on `day`, earliest first.
    public func workouts(on day: CalendarDay) -> [WorkoutSession] {
        let calendar = Calendar.current
        return sessions
            .filter { CalendarDay($0.startedAt, calendar: calendar) == day }
            .sorted { $0.startedAt < $1.startedAt }
    }

    /// What the calendar shows for `day`. `counts` is ``workoutCountsByDay``, passed in
    /// so a month of days doesn't work it out again for each.
    public func status(of day: CalendarDay, counts: [CalendarDay: Int]) -> DayStatus {
        schedule.status(
            of: day, today: today, workouts: counts[day] ?? 0,
            isRestDay: profile.isRestDay(day.start(in: .current))
        )
    }

    /// The next session still to come, from today: today's is done once a workout is
    /// logged or under way.
    public var nextPlannedDay: CalendarDay? {
        let trainedToday = activeSession != nil || !workouts(on: today).isEmpty
        return schedule.nextPlanned(from: trainedToday ? today.adding(days: 1) : today)
    }

    /// Plan `day` for `time`, or say you are not training with `nil`.
    public func setPlan(_ time: ClockTime?, on day: CalendarDay) {
        updateSchedule { $0.set(time, on: day) }
        noteAnswered(day)
    }

    /// Put `day` back to your usual week.
    public func resetToUsual(_ day: CalendarDay) {
        updateSchedule { $0.resetToUsual(day) }
        noteAnswered(day)
    }

    /// The days you usually train. Sessions per week follows how many there are, so the
    /// plan's weekly spread and your character's target match the days you picked.
    public func setUsualWeekdays(_ weekdays: Set<Int>) {
        var updated = profile
        var schedule = updated.schedule ?? TrainingSchedule()
        schedule.usualWeekdays = weekdays
        updated.schedule = schedule
        if !schedule.usualWeekdays.isEmpty {
            updated.daysPerWeek = schedule.usualWeekdays.count
        }
        apply(updated)
    }

    /// When you usually start, or no usual time.
    public func setUsualTime(_ time: ClockTime?) {
        updateSchedule { $0.usualTime = time }
    }

    /// Morning or evening person. It replaces the time carried over from the old
    /// "Remind me to train", since it now decides when the question comes.
    public func setRhythm(_ rhythm: MorningOrEvening) {
        updateSchedule { $0.rhythm = rhythm }
        if reminderSettings.askTime != nil {
            var settings = reminderSettings
            settings.askTime = nil
            saveReminderSettings(settings)
        }
    }

    // MARK: Suggesting a usual time

    /// A usual time from when your workouts have started, when it differs from the one
    /// you have and "Not now" isn't keeping it away.
    public var usualTimeSuggestion: UsualTimeSuggestion? {
        guard !UsualTimeSuggestion.isQuiet(since: timeSuggestionDismissed, today: today) else {
            return nil
        }
        return UsualTimeSuggestion.suggest(
            for: schedule, sessions: sessions, today: today, calendar: .current
        )
    }

    /// When your workouts usually start, for where a time picker opens with nothing
    /// planned yet.
    public var habitualStartTime: ClockTime? {
        UsualTimeSuggestion.habit(in: sessions, today: today, calendar: .current)?.time
    }

    /// "Not now": the suggestion stays away for ``UsualTimeSuggestion/quietDaysAfterDismissal``.
    public func dismissUsualTimeSuggestion() {
        timeSuggestionDismissed = today
        guard usesInstallSchedule else { return }
        ScheduleStorage.timeSuggestionDismissed = today
    }

    private func updateSchedule(_ change: (inout TrainingSchedule) -> Void) {
        var updated = profile
        var schedule = updated.schedule ?? TrainingSchedule()
        change(&schedule)
        schedule.prune(before: today)
        updated.schedule = schedule
        apply(updated)
    }

    /// Planning today or tomorrow in the app answers that day's question too, so it is
    /// not asked again an hour later. Days further ahead still get their quick check.
    private func noteAnswered(_ day: CalendarDay) {
        guard usesInstallSchedule, (0...1).contains(today.days(until: day)) else { return }
        ScheduleStorage.markAnswered(day, today: today)
    }

    // MARK: Reminders

    /// Screenshot profiles have their own store, but reminder settings, queued
    /// answers and notifications belong to the normal simulator installation.
    private var usesInstallSchedule: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if ScreenshotLaunch.isEnabled { return false }
        #endif
        return true
    }

    /// Turn reminders on or off. Saved straight away, so a switch never flicks back;
    /// the notifications follow. Call ``allowReminders()`` after turning one on.
    public func setReminderSettings(_ settings: ScheduleReminderSettings) {
        saveReminderSettings(settings)
    }

    /// Whether the phone lets BodVod's reminders through, asking the first time. Called
    /// when a reminder was just turned on: once allowed, the reminders are put in place.
    @discardableResult
    public func allowReminders() async -> Bool {
        guard usesInstallSchedule,
              await NotificationPermission.isAllowed(asking: true) else { return false }
        await syncReminders()
        return true
    }

    /// Whether reminders are on but the phone isn't letting them through, so Settings
    /// can say so. Never asks.
    public func remindersAreBlocked() async -> Bool {
        guard reminderSettings.isAnyOn else { return false }
        let allowed = await NotificationPermission.isAllowed(asking: false)
        return !allowed
    }

    private func saveReminderSettings(_ settings: ScheduleReminderSettings) {
        var updated = settings
        // Unanswered questions are counted from when asking began.
        if updated.asksDaily, !reminderSettings.asksDaily {
            updated.askingSince = Date()
        }
        reminderSettings = updated
        guard usesInstallSchedule else { return }
        ScheduleStorage.settings = updated
        remindersMayHaveChanged()
    }

    /// Whether Today should ask about keeping the daily question: it has gone
    /// unanswered ``ReminderPlanner/unansweredLimit`` times in a row.
    public var asksToKeepDailyQuestion: Bool {
        guard usesInstallSchedule, followsWallClock, reminderSettings.asksDaily else { return false }
        let now = Date()
        return reminderPlanner(now: now).unansweredQuestions(now: now) >= ReminderPlanner.unansweredLimit
    }

    /// "Keep asking": count unanswered questions from now.
    public func keepDailyQuestion() {
        var settings = reminderSettings
        settings.askingSince = Date()
        saveReminderSettings(settings)
    }

    /// "Turn off".
    public func stopDailyQuestion() {
        var settings = reminderSettings
        settings.asksDaily = false
        saveReminderSettings(settings)
    }

    /// Write in answers given while BodVod was closed and put the notifications in line.
    /// Called when the app comes back and when a reminder's button is tapped; until the
    /// first load has finished it does nothing, since `load()` does the same at its end.
    public func refreshSchedule() async {
        guard usesInstallSchedule, hasLoaded else { return }
        mergeQueuedAnswers()
        await syncReminders()
    }

    /// After loading: fold in the old reminders once, write in answers given while the
    /// app was closed, and put the notifications in line.
    func finishLoadingSchedule() async {
        guard usesInstallSchedule else { return }
        migrateOldReminders()
        mergeQueuedAnswers()
        await syncReminders()
    }

    /// Answers from notification buttons, into the plan. Kept waiting when the saved
    /// profile couldn't be read, since they could not be saved over it.
    func mergeQueuedAnswers() {
        guard usesInstallSchedule else { return }
        if let day = ScheduleStorage.takeDayToPlan(), day >= today {
            dayToPlan = day
        }
        guard !isProfileUnreadable else { return }
        let answers = ScheduleStorage.takeAnswers()
        guard !answers.isEmpty else { return }
        updateSchedule { schedule in
            for answer in answers {
                schedule.apply(answer)
            }
        }
    }

    /// The old "Remind me to train" becomes the daily question, once: asked on its days
    /// at its time, which become your usual week. See ``LegacyWorkoutReminders``.
    func migrateOldReminders() {
        guard usesInstallSchedule, followsWallClock, !isProfileUnreadable,
              let old = LegacyWorkoutReminders.take()
        else { return }
        let moved = ScheduleReminderSettings.migrating(old, now: Date())
        if !ScheduleStorage.hasSettings {
            reminderSettings = moved.settings
            ScheduleStorage.settings = moved.settings
        }
        if let weekdays = moved.usualWeekdays, !schedule.hasUsualWeek {
            updateSchedule { $0.usualWeekdays = weekdays }
        }
    }

    /// Whether the phone's notifications are BodVod's to change: only on the phone, only
    /// once what is saved has been read, and not over a saved profile that couldn't be,
    /// whose plan the waiting reminders still follow.
    private var canSyncReminders: Bool {
        usesInstallSchedule && followsWallClock && hasLoaded && !isProfileUnreadable
    }

    /// Put the waiting notifications in line with the plan. Each sync waits for the one
    /// before it, so two close together can't finish out of order.
    public func syncReminders() async {
        guard canSyncReminders else { return }
        let now = Date()
        let planner = reminderPlanner(now: now)
        lastReminderSignature = Self.signature(of: planner.reminders(now: now))
        let previous = reminderSync
        let sync = Task {
            await previous?.value
            await ScheduleNotificationCenter.sync(planner, now: now)
        }
        reminderSync = sync
        await sync.value
    }

    /// Called whenever something the reminders depend on may have changed. Syncs only
    /// when what should be waiting differs from the last sync.
    func remindersMayHaveChanged() {
        guard canSyncReminders else { return }
        let now = Date()
        let signature = Self.signature(of: reminderPlanner(now: now).reminders(now: now))
        guard signature != lastReminderSignature else { return }
        Task { await syncReminders() }
    }

    /// The planner, with what has been logged and decided so far.
    func reminderPlanner(now: Date) -> ReminderPlanner {
        let calendar = Calendar.current
        var trained = Set(sessions.map { CalendarDay($0.startedAt, calendar: calendar) })
        if let active = activeSession {
            trained.insert(CalendarDay(active.startedAt, calendar: calendar))
        }
        let rest = profile.readinessReports.filter(\.isRestDay).map {
            CalendarDay($0.day, calendar: calendar)
        }
        return ReminderPlanner(
            schedule: schedule,
            settings: reminderSettings,
            calendar: calendar,
            trainedDays: trained,
            restDays: Set(rest),
            answeredDays: ScheduleStorage.answeredDays
        )
    }

    private static func signature(of reminders: [ScheduledReminder]) -> Set<String> {
        Set(reminders.map {
            "\($0.id.string) \($0.fireDate.timeIntervalSinceReferenceDate) \($0.time?.isoString ?? "-")"
        })
    }
}
