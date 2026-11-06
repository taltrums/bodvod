import BodVodCore
import Foundation

// Apple Health: optional, read-only, and never saved. Readings go into
// `healthReading`, which puts them on the profile in memory for the engine; the
// switch itself and the workouts already asked about are this phone's settings,
// in `HealthPreferences`.
extension AppModel {
    /// Whether this device has Apple Health at all. iPad and Mac do not.
    public var isAppleHealthAvailable: Bool {
        HealthReader.isAvailable
    }

    /// Whether you have turned Apple Health on in BodVod.
    public var usesAppleHealth: Bool {
        HealthPreferences.isEnabled
    }

    /// Whether access was granted before BodVod read steps, so there is something new
    /// to ask Health for.
    public var asksForNewHealthAccess: Bool {
        usesAppleHealth && HealthPreferences.accessVersion < HealthPreferences.currentAccessVersion
    }

    /// Whether to show the one-time invitation to use Apple Health: on a phone with
    /// Health, not shown before, and either Health is off or it is on without steps.
    public var isHealthInviteDue: Bool {
        guard isAppleHealthAvailable, !HealthPreferences.inviteShown else { return false }
        return !usesAppleHealth || asksForNewHealthAccess
    }

    /// Recorded as it is shown, like the tip prompt, so it never comes back however
    /// it is closed.
    public func markHealthInviteShown() {
        HealthPreferences.inviteShown = true
    }

    /// Ask Health for read access, then read. Only ever called from a button you
    /// tapped (Use Apple Health, or the invitation), so Health's permission sheet
    /// never appears on its own.
    public func connectAppleHealth() async {
        guard isAppleHealthAvailable else { return }
        do {
            try await HealthReader.requestAccess()
        } catch {
            // Health could not show the sheet. Nothing is turned on, so nothing is
            // read; Settings says it is still off.
            return
        }
        HealthPreferences.isEnabled = true
        await refreshHealth()
    }

    /// Stop reading, and drop what was read. Access granted in Health stays until it
    /// is removed there: no app can withdraw its own.
    public func disconnectAppleHealth() {
        HealthPreferences.isEnabled = false
        healthReading = nil
        stepsForCoins = 0
        stepsToday = nil
    }

    /// Read Health again, if it is on. Called when the app opens or comes back.
    public func refreshHealth() async {
        guard usesAppleHealth, isAppleHealthAvailable else {
            if healthReading != nil { healthReading = nil }
            if stepsForCoins != 0 { stepsForCoins = 0 }
            if stepsToday != nil { stepsToday = nil }
            return
        }
        let now = Date()
        let snapshot = await HealthReader.read(now: now)
        let steps = await HealthReader.stepsForCoins(now: now)
        let today = await HealthReader.stepsToday(now: now)
        // Switched off while the read was running: keep nothing.
        guard usesAppleHealth else { return }
        if snapshot != healthReading {
            healthReading = snapshot
        }
        // A failed read keeps the last count rather than taking coins away.
        if let steps, steps != stepsForCoins {
            stepsForCoins = steps
        }
        if let today, today != stepsToday {
            stepsToday = today
        }
    }

    /// The suggestion from today's sleep and heart readings, shown with the check-in.
    public var todayHealthReadiness: HealthReadiness? {
        profile.healthReadiness(on: asOf)
    }

    /// A very short sleep reading that has not yet been answered in today's
    /// check-in. Today uses it to offer a rest day, while leaving the choice to you.
    public var todayVeryShortSleepHours: Double? {
        guard profile.readiness(on: asOf) == nil,
              let health = profile.health,
              Calendar.current.isDate(health.readAt, inSameDayAs: asOf),
              health.hasVeryShortSleep
        else { return nil }
        return health.sleepHours
    }

    /// The runs, rides and other workouts from Health that recovery is counting.
    /// Extra walking from steps is counted too, but shown as steps instead.
    public var countedOutsideWorkouts: [OutsideWorkout] {
        profile.outsideWorkouts(given: sessions).filter { $0.kind != .extraWalking }
    }

    // MARK: A strength workout BodVod did not log

    /// A strength workout from today in Health (Apple Watch, Fitbit, Garmin, WHOOP)
    /// that is not in BodVod, for Today to ask about once. `nil` while a workout is open.
    public var outsideStrengthWorkoutToAsk: OutsideWorkout? {
        guard activeSession == nil, let health = healthReading else { return nil }
        return health.strengthWorkoutToAsk(
            about: asOf, sessions: sessions, answered: Set(answeredHealthWorkouts)
        )
    }

    /// "Yes, that was today's workout": open it as a past workout at the time Health
    /// recorded, with today's plan already ticked off at the planned numbers, to
    /// correct before saving. Health does not say which exercises or sets were done,
    /// so nothing is saved until you finish it yourself.
    public func logOutsideWorkout(_ workout: OutsideWorkout) {
        guard activeSession == nil else { return }
        markAnswered(workout)
        let planned = plan
        startPastWorkout(
            at: workout.start,
            minutes: Int(workout.minutes.rounded()),
            title: generated?.title ?? "Workout"
        )
        guard var session = activeSession, !planned.isEmpty else { return }

        // Sets stamped evenly across the recorded time, so rest and recovery read it
        // as one workout rather than everything at the same second.
        let setCount = planned.reduce(0) { $0 + $1.prescription.sets }
        let step = setCount > 0 ? workout.end.timeIntervalSince(workout.start) / Double(setCount) : 0
        var index = 0
        session.entries = planned.enumerated().map { order, item in
            ExerciseEntry(
                exerciseID: item.exercise.id,
                order: order,
                sets: (0..<item.prescription.sets).map { _ in
                    index += 1
                    return SetRecord(
                        kind: .working,
                        reps: item.prescription.reps,
                        weightKg: item.prescription.weightKg ?? 0,
                        isCompleted: true,
                        completedAt: min(
                            workout.start.addingTimeInterval(step * Double(index)), workout.end
                        )
                    )
                },
                targetRestSeconds: item.prescription.restSeconds
            )
        }
        // It was today's generated plan, so it counts as one.
        session.origin = .generated
        activeSession = session
    }

    /// "Not this one": stop asking about it.
    public func dismissOutsideWorkout(_ workout: OutsideWorkout) {
        markAnswered(workout)
    }

    private func markAnswered(_ workout: OutsideWorkout) {
        guard !answeredHealthWorkouts.contains(workout.id) else { return }
        answeredHealthWorkouts.append(workout.id)
        HealthPreferences.save(answered: answeredHealthWorkouts)
    }
}
