import BodVodCore
import Foundation

// Apple Health: optional, read-only, and never saved. Readings go into
// `healthReading`, which puts them on the profile in memory for the engine; the
// switch itself is this phone's setting in `HealthPreferences`.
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
        return asksForNewHealthAccess || (!usesAppleHealth && !sessions.isEmpty)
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

    /// Whether finished workouts are saved to Apple Health.
    public var savesWorkoutsToHealth: Bool {
        HealthPreferences.savesWorkouts
    }

    /// Turn saving finished workouts to Apple Health on or off. Turning it on shows
    /// Health's own sheet, from the switch you tapped. Returns whether it is now on.
    @discardableResult
    public func setSavesWorkoutsToHealth(_ on: Bool) async -> Bool {
        guard on else {
            HealthPreferences.savesWorkouts = false
            return false
        }
        guard isAppleHealthAvailable else { return false }
        do {
            try await HealthWriter.requestAccess()
        } catch {
            return false
        }
        HealthPreferences.savesWorkouts = true
        return true
    }

    /// Stop reading, and drop what was read. Access granted in Health stays until it
    /// is removed there: no app can withdraw its own.
    public func disconnectAppleHealth() {
        HealthPreferences.isEnabled = false
        healthRefreshID = nil
        healthReading = nil
        stepsForCoins = 0
        stepsToday = nil
        walkingTrailReading = nil
        walkingTrailReadAt = nil
    }

    /// Read Health again, if it is on. Called when the app opens or comes back.
    public func refreshHealth() async {
        guard usesAppleHealth, isAppleHealthAvailable else {
            if healthReading != nil { healthReading = nil }
            if stepsForCoins != 0 { stepsForCoins = 0 }
            if stepsToday != nil { stepsToday = nil }
            walkingTrailReading = nil
            return
        }
        let refreshID = UUID()
        healthRefreshID = refreshID
        let now = Date()
        let snapshot = await HealthReader.read(now: now)
        let steps = await HealthReader.stepsForCoins(now: now)
        let today = await HealthReader.stepsToday(now: now)
        // A time change or manual refresh can start another read while this one runs.
        guard usesAppleHealth, refreshID == healthRefreshID else { return }
        healthRefreshID = nil
        if snapshot != healthReading {
            healthReading = snapshot
        }
        applyWalkingSteps(total: steps, today: today, readAt: now)
    }

    /// Step-only refresh for the visible trail. It deliberately does not reread
    /// sleep, HRV or other health metrics and does not recompute workout plans.
    func refreshWalkingTrail() async {
        guard usesAppleHealth, isAppleHealthAvailable else {
            walkingTrailReading = nil
            return
        }
        let now = Date()
        let total = await HealthReader.stepsForCoins(now: now)
        let today = await HealthReader.stepsToday(now: now)
        guard usesAppleHealth, !Task.isCancelled else { return }
        applyWalkingSteps(total: total, today: today, readAt: now)
    }

    private func applyWalkingSteps(total: Double?, today: Double?, readAt: Date) {
        // An older overlapping read must not overwrite a newer journey snapshot.
        guard walkingTrailReadAt.map({ $0 <= readAt }) ?? true else { return }
        walkingTrailReadAt = readAt
        // Failed reads keep the old count for coins, as previously; the journey
        // deliberately shows unavailable rather than claiming stale steps today.
        if let total, total.isFinite, total >= 0, total != stepsForCoins {
            stepsForCoins = total
        }
        // Main clears unavailable daily counts; never display a stale day.
        let validToday = today.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let currentToday = Calendar.current.isDate(readAt, inSameDayAs: Date()) ? validToday : nil
        if currentToday != stepsToday {
            stepsToday = currentToday
        }
        walkingTrailReading = WalkingTrail(total: total, today: today,
            goal: WalkingTrail.defaultGoal, readAt: readAt, asOf: Date())
    }

    /// The suggestion from today's sleep and heart readings, shown with the check-in.
    public var todayHealthReadiness: HealthReadiness? {
        profile.healthReadiness(on: asOf)
    }

    /// A very short sleep reading that has not yet been answered in today's
    /// check-in. Today uses it to offer a rest day, while leaving the choice to you.
    public var todayVeryShortSleepHours: Double? {
        guard profile.readiness(on: asOf) == nil,
              let health = profile.readinessInputs(on: asOf),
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
        guard canStartWorkout, let health = healthReading,
              !HealthPreferences.outsideWorkoutAnswered(on: asOf) else { return nil }
        return health.strengthWorkoutToAsk(
            about: asOf, sessions: sessions, answered: answeredHealthWorkouts
        )
    }

    /// Hide the prompt for the rest of the day. Only the day is kept on this phone,
    /// never the Health identifier.
    public func dismissOutsideWorkout(_ workout: OutsideWorkout) {
        answeredHealthWorkouts.insert(workout.id)
        HealthPreferences.markOutsideWorkoutAnswered(on: asOf)
    }

    /// A workout was opened from the prompt to log by hand, so today's is answered,
    /// whatever start time it was given.
    public func outsideWorkoutLoggedManually() {
        HealthPreferences.markOutsideWorkoutAnswered(on: asOf)
    }
}
