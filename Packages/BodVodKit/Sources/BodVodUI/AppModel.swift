import BodVodCore
import Foundation
import Observation

/// One muscle's row in the recovery grid.
public struct MuscleReadout: Identifiable, Sendable {
    public var id: Muscle { muscle }
    public let muscle: Muscle
    /// 0…1, saturated.
    public let fatigue: Double
    /// Effective sets over the trailing week.
    public let weeklySets: Double
    public let landmarks: VolumeLandmarks
    public let status: VolumeStatus
    public let isPriority: Bool
    /// Ruled out in Settings, for an injury. Its volume is still shown, since past
    /// work still happened, but nothing asks for more of it.
    public let isExcluded: Bool
}

/// One exercise's row in the day's plan.
public struct PlannedExercise: Identifiable, Sendable {
    public var id: String { exercise.id }
    public let exercise: Exercise
    public let prescription: Prescription
    public let lastPerformed: Date?
    /// Best estimated 1RM from history, when the lift supports one.
    public let estimate: StrengthEstimate?
    /// How to load the bar, when the lift takes plates.
    public let plates: PlateSolution?
    /// Why the generator chose this. `nil` only if a plan is ever built without it.
    public let score: CandidateScore?
    public let estimatedMinutes: Double
}

/// Recovery at one instant: whole-body and joint fatigue, and one row per muscle.
public struct RecoveryReading {
    public let asOf: Date
    public let fatigue: FatigueState
    public let readouts: [MuscleReadout]

    /// Joints under any stress worth showing, most stressed first.
    public var joints: [(joint: Joint, stress: Double)] {
        fatigue.jointsByStress.filter { $0.stress > 0.01 }
    }
}

/// The root view state.
///
/// This is the translation layer `ARCHITECTURE.md` calls for: the engine returns
/// plain values and knows nothing about observation, so something has to hold the
/// inputs and recompute the derived views when they change. Keeping that here
/// means the engine stays a set of pure functions and this stays the only place
/// that caches anything.
@Observable
@MainActor
public final class AppModel {
    public let garmin = GarminLink()
    var garminUnits: UnitSystem? {
        didSet { draftChanged() }
    }

    // MARK: Inputs

    public var profile: UserProfile {
        didSet {
            // Health readings are never saved, so a profile loaded or imported from
            // disk arrives without them. Put back the ones read this session.
            if profile.health != healthReading {
                profile.health = healthReading
            }
            // Habits and notes leave the plan alone. Today's manual sleep can
            // change readiness, including when a correction is removed.
            let scheduleChanged = oldValue.schedule != profile.schedule
            if scheduleChanged || oldValue.lifestyleEntries != profile.lifestyleEntries {
                var previous = oldValue
                previous.schedule = profile.schedule
                if previous.lifestyleEntries.entry(on: asOf)?.manualSleep
                    == profile.lifestyleEntries.entry(on: asOf)?.manualSleep {
                    previous.lifestyleEntries = profile.lifestyleEntries
                }
                if previous == profile {
                    if scheduleChanged { remindersMayHaveChanged() }
                    return
                }
            }
            recompute()
        }
    }
    /// What Apple Health said when last read, in memory only. See
    /// `AppModel+Health.swift`.
    public internal(set) var healthReading: HealthSnapshot? {
        didSet { profile.health = healthReading }
    }
    @ObservationIgnored var healthRefreshID: UUID?
    /// Health identifiers dismissed during this launch. Kept in memory only.
    var answeredHealthWorkouts: Set<UUID> = []
    /// Which of the schedule's reminders are on: this phone's setting, not the
    /// profile's. See `AppModel+Schedule.swift`.
    public internal(set) var reminderSettings: ScheduleReminderSettings = ScheduleStorage.settings
    /// When "Not now" was last tapped on the usual time suggestion: this phone's, like
    /// the reminders.
    var timeSuggestionDismissed: CalendarDay? = ScheduleStorage.timeSuggestionDismissed
    /// A day to open the time picker for, from a reminder's "Other time…".
    public var dayToPlan: CalendarDay?
    public var recovery: RecoveryProfile {
        didSet { recompute() }
    }
    public var sessions: [WorkoutSession] {
        didSet { recompute() }
    }
    /// The instant everything is computed as of. Adjustable so the UI can show
    /// what recovery looks like tomorrow or in three days without waiting.
    public var asOf: Date {
        didSet { recompute() }
    }
    /// What today's generated session concentrates on. `.auto` leaves it to
    /// recovery and weekly volume. Chosen per session rather than saved: a push
    /// day today says nothing about tomorrow.
    public var focus: WorkoutFocus = .auto {
        didSet { recompute() }
    }
    /// Where you are training today, when it is not your usual place: the park, the
    /// beach. Planned for with that place's equipment instead of yours. Like the
    /// focus it is not saved, and it is only for the day it was picked on, so
    /// tomorrow's plan starts from your usual place again.
    public var todaysPlace: EquipmentPreset? {
        get {
            guard let pick = placePick,
                  Calendar.current.isDate(pick.day, inSameDayAs: asOf)
            else { return nil }
            return pick.place
        }
        set {
            placePick = newValue.map { (place: $0, day: asOf) }
            recompute()
        }
    }
    private var placePick: (place: EquipmentPreset, day: Date)?

    /// The profile today's workout is planned with: yours, with today's place's
    /// equipment when you are training somewhere else.
    public var planningProfile: UserProfile {
        profile.training(at: todaysPlace)
    }

    public let catalog: ExerciseCatalog
    /// Why the catalog failed to load, when it did. Surfaced rather than swallowed:
    /// an app that launches with no exercises and no explanation is far worse to
    /// debug than one that can say why.
    public let catalogError: String?

    /// Why the on-disk store could not be opened, when the host had to fall back to
    /// memory. Shown on every screen that logs work, because in this state nothing
    /// logged will survive quitting — the one thing a training log must never do
    /// quietly.
    public let storageUnavailableReason: String?

    /// Where history lives. `any WorkoutStore` rather than a concrete type so this
    /// target never learns whether that is SQLite, memory, or something later —
    /// which is also why `BodVodUI` does not depend on `BodVodStore`.
    public let store: any WorkoutStore

    /// Where the workout in progress is kept between launches, so iOS quitting the
    /// app mid-workout loses nothing. See ``WorkoutDraft``.
    public let draftStore: any WorkoutDraftStore

    /// The workout in progress, if there is one.
    ///
    /// The same `WorkoutSession` type as history: a generated workout is sets with
    /// `isCompleted == false` holding prescribed values, and logging fills in what
    /// actually happened. One type means the UI never reconciles a "planned" model
    /// against an "actual" one.
    public internal(set) var activeSession: WorkoutSession? {
        didSet {
            // Starting or ending one decides whether today's reminders still apply.
            if (oldValue == nil) != (activeSession == nil) {
                remindersMayHaveChanged()
            }
            // A rest belongs to an exercise; with the exercise gone, so is the rest.
            if let entryID = activeRest?.entryID,
               activeSession?.entries.contains(where: { $0.id == entryID }) != true
            {
                activeRest = nil
            }
            if activeSession == nil {
                garminUnits = nil
                leftAt = nil
                finishError = nil
            }
            draftChanged()
        }
    }

    /// The rest running between sets, if one is: when it ends, how long it was, and
    /// the exercise whose set started it. Held here rather than on the workout screen
    /// so it outlives the screen, and the app, going away.
    public private(set) var activeRest: RestPeriod? {
        didSet { draftChanged() }
    }

    /// When the workout in progress was left, if it was left longer than
    /// ``WorkoutDraft/longBreak`` and you have not yet said whether you are carrying
    /// on. The workout screen asks; see ``carryOn()`` and ``saveAsItStood()``.
    public private(set) var leftAt: Date? {
        didSet { draftChanged() }
    }

    /// Why finishing the workout in progress just failed, in words for the screen. The
    /// workout is still open and saved, so this says it can be tried again. Cleared by
    /// the next attempt and when the workout closes.
    public private(set) var finishError: String?

    /// Gear you said is not there during this workout. Every swap after that leaves it
    /// out too, so you are not offered the dumbbells you just said you do not have.
    /// Only for this workout: your equipment in Settings stays as it is.
    public private(set) var missingGear: Set<Equipment> = [] {
        didSet { draftChanged() }
    }

    /// Exercises swapped out of this workout, so asking for another stand-in offers
    /// something new instead of the one you just moved away from.
    private var swappedOut: Set<String> = [] {
        didSet { draftChanged() }
    }

    /// Set when a save fails, so the UI can say so instead of pretending it worked.
    public private(set) var storeError: String?

    /// Why the training history could not be read, if it could not. Unlike
    /// ``storeError`` it stays until a load succeeds: a later save that works does not
    /// make the history readable, and an app that looks empty needs to say why.
    public private(set) var historyLoadError: String?

    /// Why some settings or routines could not be read, if any could not.
    public var settingsLoadError: String? {
        unreadable.isEmpty ? nil : unreadable.values.sorted().joined(separator: "\n")
    }

    /// Whether the profile or recovery settings on disk could not be read, so the
    /// ones in use are stand-ins that are not being saved.
    public var settingsUnreadable: Bool {
        unreadable[.profile] != nil || unreadable[.recovery] != nil
    }

    /// Whether the saved profile could not be read, so the one in use is a stand-in.
    var isProfileUnreadable: Bool {
        unreadable[.profile] != nil
    }

    var isRecoveryUnreadable: Bool {
        unreadable[.recovery] != nil
    }

    /// Set once ``load()`` has read what is saved. Until then the profile is the
    /// default one, and nothing may replace the phone's reminders from it.
    private(set) var hasLoaded = false
    private(set) var isRestoringArchive = false
    private(set) var isDeletingWorkouts = false
    private var settingsWritesInFlight = 0
    /// What the reminders looked like at the last sync, so a recompute that changes
    /// nothing about them leaves the notification centre alone.
    @ObservationIgnored var lastReminderSignature: Set<String>?
    /// The last sync of the reminders still running. Each waits for the one before it.
    @ObservationIgnored var reminderSync: Task<Void, Never>?

    /// What could not be read at launch, in words for a banner. The details are in
    /// ``historyLoadError`` and ``settingsLoadError``.
    public var loadProblemSummary: String? {
        var parts: [String] = []
        if historyLoadError != nil {
            parts.append(
                "Your saved workouts could not be read, so today's plan is built without "
                    + "them. BodVod has not changed or deleted them. Workouts you log now "
                    + "are saved too, but will not show after a restart until this is fixed."
            )
        }
        if settingsUnreadable {
            parts.append(
                "Some of your saved settings could not be read, so BodVod is using "
                    + "defaults for them. The saved ones are untouched and will not be "
                    + "written over, so changes to them are used now but not kept after a "
                    + "restart — unless you choose to replace the saved ones in Settings."
            )
        }
        if unreadable[.templates] != nil {
            parts.append(
                "Your routines could not be read, so none are shown and new ones cannot "
                    + "be saved. They are untouched."
            )
        }
        guard !parts.isEmpty else { return nil }
        return (parts + ["Details are in Settings."]).joined(separator: " ")
    }

    /// Stored settings that are there but could not be read, with the reason.
    ///
    /// None of them is written over from the defaults the app fell back to: the next
    /// save from Settings, a readiness check-in, or one "never suggest this" would
    /// otherwise replace a profile that a fixed update could still read. Only a
    /// deliberate replacement clears one: ``replaceUnreadableSettings()``, an import,
    /// or deleting everything.
    /// Routines need no guard here: the store reads them before every change, and
    /// refuses the change if it cannot.
    private var unreadable: [StoredSetting: String] = [:]

    private enum StoredSetting {
        case profile, recovery, templates
    }

    /// How long the workout in progress lasted, when it is one that already happened
    /// and is being logged after the fact. `nil` for a workout happening now.
    public private(set) var pastWorkoutMinutes: Int? {
        didSet { draftChanged() }
    }

    /// Whether the workout in progress is being logged after the fact.
    public var isLoggingPastWorkout: Bool { pastWorkoutMinutes != nil }

    // MARK: Derived

    public private(set) var fatigue: FatigueState
    public private(set) var readouts: [MuscleReadout] = []
    public private(set) var plan: [PlannedExercise] = []
    /// Recovery profile retuned against reported session RPE, for comparison with
    /// the one actually in use.
    public private(set) var recalibrated: RecoveryProfile

    /// All-time bests, derived from history rather than stored — see
    /// ``RecordDetector``. Recomputed with everything else, so editing a mis-logged
    /// set correctly un-sets any record it wrongly earned.
    public private(set) var records: [PersonalRecord] = []

    /// The coins the log has earned, for unlocking characters — see ``CoinRules``.
    /// Derived like the records, and recomputed with them.
    private var logCoins: CoinTally = .zero

    /// Steps walked since step coins began, read from Apple Health with the rest of
    /// it. 0 with Health off.
    public internal(set) var stepsForCoins: Double = 0

    /// Steps so far today, read from Apple Health with the rest of it, for Today.
    /// `nil` with Health off or when Health has no steps for today.
    public internal(set) var stepsToday: Double?

    /// Fresh, date-tagged Health reading for the walking adventure; memory only.
    var walkingTrailReading: WalkingTrail?
    @ObservationIgnored var walkingTrailReadAt: Date?

    /// The log's coins, plus walking when Apple Health is on.
    public var coins: CoinTally {
        var coins = logCoins
        coins.steps = stepsForCoins
        return coins
    }

    /// Whether an optional on-device pass is currently personalizing exercise
    /// selection. The deterministic plan is already available while it runs.
    public private(set) var isPersonalizingPlan = false
    /// True only when a valid local-AI preference changed today's selected exercises.
    public private(set) var didPersonalizePlan = false
    /// Plain status text; model output itself is never shown as advice.
    public private(set) var localAIMessage: String?

    private var planRevision = 0

    /// The generated plan behind ``plan`` — notes, unmet deficits, and the time
    /// estimate. Kept so the UI can show what was left out rather than implying the
    /// session covers everything.
    public private(set) var generated: GeneratedWorkout?

    /// The split day the engine would pick right now, offered while the focus is
    /// Auto. Only ever a suggestion; nothing changes until it is chosen.
    public private(set) var focusSuggestion: FocusSuggestion?

    /// Saved templates, most recently used first.
    public private(set) var templates: [WorkoutTemplate] = []

    /// A reason the optional local model is unavailable, or `nil` when it is ready.
    /// The existing workout engine remains active in either case.
    public var localAIUnavailableReason: String? {
        LocalWorkoutAI.unavailableReason
    }

    /// Whether ``asOf`` keeps up with the real clock. The phone app's does; the
    /// macOS demo's stays at the sample data's fixed instant.
    public let followsWallClock: Bool

    /// Whether an empty log is filled with sample history. The macOS demo and an
    /// explicitly requested simulator screenshot run use it. Someone new starts
    /// with nothing, because every number the app shows — records, recovery, weekly
    /// volume, the loads it suggests — is worked out from the log, and six weeks of
    /// workouts they never did would make all of it wrong.
    public let seedsSampleHistory: Bool

    public init(
        store: any WorkoutStore = InMemoryWorkoutStore(),
        draftStore: any WorkoutDraftStore = InMemoryWorkoutDraftStore(),
        profile: UserProfile = UserProfile(),
        asOf: Date = SampleData.reference,
        followsWallClock: Bool = false,
        seedsSampleHistory: Bool = false,
        storageUnavailableReason: String? = nil,
        draftStorageUnavailable: Bool = false
    ) {
        let result = ExerciseCatalog.bundledResult
        catalog = result.catalog
        catalogError = result.error
        self.store = store
        self.draftStore = draftStore
        self.storageUnavailableReason = storageUnavailableReason
        self.draftStorageUnavailable = draftStorageUnavailable
        HealthPreferences.removeLegacyWorkoutIdentifiers()
        self.followsWallClock = followsWallClock
        self.seedsSampleHistory = seedsSampleHistory

        self.profile = profile
        self.asOf = asOf
        recovery = RecoveryProfile(profile: profile)
        sessions = []

        fatigue = .fresh(asOf: asOf)
        recalibrated = RecoveryProfile(profile: profile)
        recompute()
    }

    // MARK: Loading

    /// Load everything from the store — and, in the demo, seed sample history the
    /// first time. On the phone, sample workouts left by an older build are removed.
    ///
    /// Seeding writes the sample sessions to the store rather than holding them in
    /// memory, so persistence is genuinely exercised from the first launch: quit,
    /// reopen, and it is the same data because it was really saved.
    public func load() async {
        var history: [WorkoutSession] = []
        var historyRead = false
        var writeProblem: String?
        do {
            var stored = try await store.loadSessions()
            historyRead = true

            if stored.isEmpty, seedsSampleHistory {
                let seed = SampleData.history(catalog: catalog, endingAt: asOf)
                try await store.save(sessions: seed)
                stored = seed
            }

            history = stored

            // Builds from before 1.0 seeded the phone with sample workouts too. They
            // would skew every record, recovery reading and suggested load, so they go.
            if !seedsSampleHistory {
                let samples = stored.filter(SampleData.isSample)
                if !samples.isEmpty {
                    history = stored.filter { !SampleData.isSample($0) }
                    do {
                        for sample in samples {
                            try await store.deleteSession(id: sample.id)
                        }
                    } catch {
                        // Hidden for now either way; the next launch tries again.
                        writeProblem = String(describing: error)
                    }
                }
            }
        } catch {
            // Only a failed read is the history's fault; a failed first save is a
            // write problem like any other.
            if historyRead {
                writeProblem = String(describing: error)
            } else {
                historyLoadError = String(describing: error)
            }
        }
        if historyRead {
            historyLoadError = nil
        }

        // The settings, each read on its own. They live apart from the history, so an
        // unreadable workout is no reason to run on defaults, and one setting that
        // cannot be read neither hides the others nor gets written over.
        unreadable = [:]
        var neverSaved: [StoredSetting] = []
        do {
            if let stored = try await store.loadProfile() {
                profile = stored
            } else {
                neverSaved.append(.profile)
            }
        } catch {
            unreadable[.profile] = String(describing: error)
        }
        do {
            if let stored = try await store.loadRecoveryProfile() {
                recovery = stored
            } else {
                neverSaved.append(.recovery)
            }
        } catch {
            unreadable[.recovery] = String(describing: error)
        }
        do {
            templates = try await store.loadTemplates()
        } catch {
            unreadable[.templates] = String(describing: error)
        }

        // First launch: save the defaults, so the next launch reads what this one used.
        do {
            if neverSaved.contains(.profile) {
                try await store.save(profile: profile)
            }
            if neverSaved.contains(.recovery) {
                try await store.save(recovery: recovery)
            }
        } catch {
            writeProblem = writeProblem ?? String(describing: error)
        }

        // Assigned last: `sessions` has a `didSet` that recomputes everything,
        // so setting it after the profile avoids computing twice with a stale one.
        sessions = history
        storeError = writeProblem
        hasLoaded = true
        await finishLoadingSchedule()

        // A workout that was in progress when the app last went away. After the
        // schedule, since picking it up decides whether today's reminders still apply.
        await restoreDraft()
    }

    // MARK: The workout in progress, between launches

    /// The write waiting to happen, so a run of taps becomes one write.
    private var draftWrite: Task<Void, Never>?
    private var draftSave: Task<Void, Never>?
    private var draftLoaded = false
    private var isReadingDraft = false
    let draftStorageUnavailable: Bool
    public private(set) var draftError: String?
    public var canRetryDraftPersistence: Bool { !draftStorageUnavailable && !isReadingDraft }
    public var canStartWorkout: Bool { activeSession == nil && draftLoaded }

    /// Called whenever anything that belongs in the draft changes. A moment later the
    /// draft is written, or removed when there is no workout any more.
    private func draftChanged() {
        draftWrite?.cancel()
        draftWrite = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await self.writeDraft()
        }
    }

    /// Write the draft now rather than in a moment. For the way out of the app, when
    /// there may not be a moment.
    public func flushDraft() async {
        draftWrite?.cancel()
        draftWrite = nil
        await writeDraft()
    }

    private func writeDraft() async {
        guard draftLoaded, !draftStorageUnavailable else { return }
        let previous = draftSave
        let next = Task {
            await previous?.value
            await persistDraft()
        }
        draftSave = next
        await next.value
    }

    private func persistDraft() async {
        do {
            if let session = activeSession {
                try await draftStore.save(WorkoutDraft(
                    session: session,
                    garminUnits: garminUnits,
                    pastWorkoutMinutes: pastWorkoutMinutes,
                    missingGear: missingGear,
                    swappedOut: swappedOut,
                    rest: activeRest,
                    leftAt: leftAt,
                    savedAt: Date()
                ))
            } else {
                try await draftStore.clear()
            }
            draftError = nil
        } catch {
            draftError = activeSession == nil
                ? "The previous workout draft could not be cleared. Try again."
                : "The current workout could not be saved for resuming. Finish it or retry before closing BodVod."
        }
    }

    public func retryDraftPersistence() async {
        if draftLoaded {
            await flushDraft()
        } else {
            await restoreDraft()
        }
    }

    /// Pick up the workout left in progress, if there is one, however long ago it was
    /// left. Only you end a workout. See ``WorkoutDraft/restored(history:now:)``.
    ///
    /// Keep a draft through temporary read errors. Clear malformed drafts and drafts
    /// that already appear in saved history.
    private func restoreDraft() async {
        guard !draftLoaded, !isReadingDraft else { return }
        isReadingDraft = true
        defer { isReadingDraft = false }
        if draftStorageUnavailable {
            draftLoaded = true
            draftError = "Workout drafts are unavailable. Finish the workout before closing BodVod."
            return
        }
        do {
            let saved: WorkoutDraft?
            do {
                saved = try await draftStore.load()
            } catch StoreError.corruptRecord {
                try await draftStore.clear()
                draftLoaded = true
                draftError = "A damaged workout draft could not be recovered."
                return
            }
            draftLoaded = true
            draftError = nil
            guard let saved else { return }
            guard let draft = saved.restored(history: sessions, now: Date()) else {
                await writeDraft()
                return
            }
            // The rest first, so the session's check on it finds it in place.
            activeRest = draft.rest
            activeSession = draft.session
            garminUnits = draft.garminUnits
            pastWorkoutMinutes = draft.pastWorkoutMinutes
            missingGear = draft.missingGear
            swappedOut = draft.swappedOut
            leftAt = draft.leftAt
        } catch {
            draftError = "Your saved workout draft could not be opened. Unlock your device and retry."
        }
    }

    // MARK: Coming back after a long break

    /// "Carry on": the answer to coming back to a workout after a long break.
    public func carryOn() {
        leftAt = nil
    }

    /// "Save it as it was": the other answer to coming back after a long break. The
    /// workout goes into history ending when its last set was logged rather than now,
    /// so one from yesterday does not last until today.
    ///
    /// Returns the workout as saved, for the finish screen, or `nil` when there was no
    /// working set to save or saving failed (then ``finishError`` says so).
    @discardableResult
    public func saveAsItStood() async -> WorkoutSession? {
        guard let active = activeSession else { return nil }
        let left = WorkoutDraft(
            session: active, pastWorkoutMinutes: pastWorkoutMinutes, leftAt: leftAt, savedAt: Date()
        )
        return await finish(endingAt: left.endedAt, sessionRPE: nil)
    }

    // MARK: Rest

    /// Start resting for `seconds`, from the real clock: this is the one thing on
    /// screen that must run in real time, whatever the app's own clock says.
    ///
    /// `entryID` is the exercise whose set started it, so the timer sits in its card.
    public func startRest(after entryID: UUID? = nil, seconds: Int, note: String? = nil) {
        activeRest = RestPeriod(
            endsAt: Date().addingTimeInterval(TimeInterval(seconds)),
            seconds: seconds, note: note, entryID: entryID
        )
    }

    /// Lengthen the rest running by `seconds`, or shorten it with a negative number.
    /// Shortening it past now ends it.
    public func adjustRest(by seconds: Int) {
        guard var rest = activeRest else { return }
        rest.endsAt = rest.endsAt.addingTimeInterval(TimeInterval(seconds))
        rest.seconds = max(0, rest.seconds + seconds)
        activeRest = rest
    }

    public func stopRest() {
        activeRest = nil
    }

    /// Save the settings in use over saved ones that could not be read.
    ///
    /// Asked for in Settings, by someone who would rather keep what they have set up
    /// now than wait for an update that might read the old ones.
    ///
    /// Each one counts as readable again only once its own save has worked, so a failed
    /// write leaves the warning up rather than claiming the change is kept.
    public func replaceUnreadableSettings() async {
        guard !isRestoringArchive else { return }
        settingsWritesInFlight += 1
        defer { settingsWritesInFlight -= 1 }
        do {
            try await store.save(profile: profile)
            unreadable[.profile] = nil
            try await store.save(recovery: recovery)
            unreadable[.recovery] = nil
            storeError = nil
        } catch {
            storeError = String(describing: error)
        }
    }

    /// Persist the profile and recovery settings. Called from the settings screen.
    /// A setting that could not be read at launch is skipped — see ``unreadable``.
    public func saveSettings() async {
        guard !isRestoringArchive else { return }
        settingsWritesInFlight += 1
        defer { settingsWritesInFlight -= 1 }
        do {
            if unreadable[.profile] == nil {
                try await store.save(profile: profile)
            }
            if unreadable[.recovery] == nil {
                try await store.save(recovery: recovery)
            }
            storeError = nil
        } catch {
            storeError = String(describing: error)
        }
    }

    // MARK: The active workout

    /// Turn today's plan into a workout of prescribed, uncompleted sets.
    public func startWorkout() {
        guard canStartWorkout, !plan.isEmpty else { return }

        let entries = plan.enumerated().map { index, planned in
            ExerciseEntry(
                exerciseID: planned.exercise.id,
                order: index,
                sets: (0..<planned.prescription.sets).map { _ in
                    SetRecord(
                        kind: .working,
                        reps: planned.prescription.reps,
                        weightKg: planned.prescription.weightKg ?? 0,
                        isCompleted: false
                    )
                },
                targetRestSeconds: planned.prescription.restSeconds
            )
        }

        var session = WorkoutSession(
            startedAt: now,
            // Named after the focus when one was chosen, otherwise from what it
            // trains, which the generator works out.
            title: generated?.title ?? "Workout",
            entries: entries,
            bodyweightKg: profile.bodyweightKg,
            origin: .generated
        )
        if profile.warmUpSets {
            session.addWarmUps(catalog: catalog, equipment: planningProfile.equipment)
        }
        activeSession = session
    }

    // MARK: Templates

    /// Templates ordered for display: most recently used first, then newest.
    public var templatesForDisplay: [WorkoutTemplate] {
        templates.sorted {
            ($0.lastUsedAt ?? $0.createdAt) > ($1.lastUsedAt ?? $1.createdAt)
        }
    }

    /// Save the workout in progress as a reusable template.
    ///
    /// Captures the shape only — which exercises, in what order, for how many sets.
    /// Loads are deliberately not stored; see ``WorkoutTemplate``.
    @discardableResult
    public func saveActiveWorkoutAsTemplate(named name: String) async -> Bool {
        guard let session = activeSession, !session.entries.isEmpty else { return false }
        return await saveAsTemplate(session, named: name)
    }

    /// Save any workout as a routine — including one from history, which is how a
    /// session worth repeating gets repeated. Same capture rules: the exercises and
    /// the sets actually done, never the loads.
    @discardableResult
    public func saveAsTemplate(_ session: WorkoutSession, named name: String) async -> Bool {
        let template = WorkoutTemplate.capturing(session, name: name, createdAt: asOf)
        guard !template.isEmpty else { return false }
        return await save(template: template)
    }

    @discardableResult
    public func save(template: WorkoutTemplate) async -> Bool {
        do {
            try await store.save(template: template)
            templates = try await store.loadTemplates()
            storeError = nil
            return true
        } catch {
            storeError = String(describing: error)
            return false
        }
    }

    public func deleteTemplate(id: UUID) async {
        do {
            try await store.deleteTemplate(id: id)
            templates = try await store.loadTemplates()
            storeError = nil
        } catch {
            storeError = String(describing: error)
        }
    }

    /// Start a workout from a template.
    ///
    /// Loads come from the progression engine as it stands today, not from whatever they
    /// were when the template was written — so the same template gets harder as you do.
    public func startWorkout(from template: WorkoutTemplate) async {
        guard canStartWorkout else { return }

        var session = template.instantiate(
            profile: planningProfile, history: sessions, catalog: catalog,
            recovery: recovery, asOf: asOf
        )
        session.startedAt = now
        if profile.warmUpSets {
            session.addWarmUps(catalog: catalog, equipment: planningProfile.equipment)
        }
        guard !session.entries.isEmpty else {
            storeError = "None of the exercises in \"\(template.name)\" can be logged right now."
            return
        }
        activeSession = session

        // Record the use so the list can lead with what is actually used.
        var touched = template
        touched.lastUsedAt = asOf
        await save(template: touched)
    }

    /// How many of a template's exercises are currently unavailable — equipment sold,
    /// muscle excluded, exercise gone from the catalog. Surfaced so a template that has
    /// quietly rotted says so.
    public func unavailableCount(in template: WorkoutTemplate) -> Int {
        template.items.count { item in
            guard let exercise = catalog.exercise(id: item.exerciseID) else { return true }
            return !exercise.supportsRepLogging || !profile.permits(exercise, on: asOf)
        }
    }

    /// Start an empty workout you build yourself.
    ///
    /// `SessionOrigin.freestyle` rather than `.generated`, and the distinction is not
    /// cosmetic: `WorkoutSession.origin` exists so analytics can eventually answer
    /// whether generated sessions actually produce better results *for you* than the
    /// ones you write yourself. Recording a hand-built session as generated would make
    /// that question unanswerable.
    public func startFreestyleWorkout() {
        guard canStartWorkout else { return }
        activeSession = WorkoutSession(
            startedAt: now,
            title: "My workout",
            entries: [],
            bodyweightKg: profile.bodyweightKg,
            origin: .freestyle
        )
    }

    /// How long, in minutes, a logged past workout can be said to have lasted.
    public static let pastWorkoutMinutesRange = 5...300

    /// Start logging a workout that already happened — for the day you trained
    /// without your phone.
    ///
    /// Built by hand like Build my own, but dated when it happened: suggested loads
    /// come from what you had logged before then, every set is stamped then, and it is
    /// saved as lasting `minutes`. No rest timer and no warm-ups are added — this is
    /// writing down what you did, not doing it.
    public func startPastWorkout(at startedAt: Date, minutes: Int, title: String) {
        guard canStartWorkout else { return }
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        activeSession = WorkoutSession(
            // Never in the future: that is not a past workout.
            startedAt: min(startedAt, now),
            title: trimmed.isEmpty ? "Past workout" : trimmed,
            entries: [],
            bodyweightKg: profile.bodyweightKg,
            origin: .freestyle
        )
        let range = Self.pastWorkoutMinutesRange
        pastWorkoutMinutes = min(max(minutes, range.lowerBound), range.upperBound)
    }

    /// Now, for anything that happens now — starting a workout, ticking off a set,
    /// finishing. On the phone that is the real time, so a workout is dated when it
    /// happened and lasts as long as it took; in the demo it is the fixed instant the
    /// sample history is laid out around. Never behind `asOf`, so looking ahead on the
    /// Recovery screen and then training stays consistent.
    private var now: Date {
        followsWallClock ? max(Date(), asOf) : asOf
    }

    /// The instant the workout in progress is happening at: now, or when a past
    /// workout started. Prescriptions and set timestamps use it, so a past workout is
    /// planned from what came before it and recorded when it happened.
    var workoutClock: Date {
        guard isLoggingPastWorkout, let started = activeSession?.startedAt else { return now }
        return started
    }

    /// What you did the last time you did an exercise, before the workout in progress.
    /// Shown above its sets, so the numbers from last time are there while you log.
    public func lastTime(of exerciseID: String) -> LastPerformance? {
        ProgressionEngine.lastPerformance(of: exerciseID, in: sessions, before: workoutClock)
    }

    /// Add an exercise to the workout in progress.
    ///
    /// Sets, reps, and load come from ``ProgressionEngine`` rather than blank fields, so
    /// choosing an exercise you have done before arrives already calibrated to your
    /// history — the same prescription the generator would have made. Building your own
    /// session should mean choosing the *movements*, not re-deriving your working weight
    /// from memory.
    public func addExercise(_ exercise: Exercise) {
        guard garminUnits == nil, exercise.supportsRepLogging, var session = activeSession else { return }
        guard !session.entries.contains(where: { $0.exerciseID == exercise.id }) else { return }

        let entry = prescribedEntry(
            for: exercise, order: (session.entries.map(\.order).max() ?? -1) + 1
        )
        session.entries.append(entry)
        if profile.warmUpSets, !isLoggingPastWorkout {
            session.addWarmUps(toEntry: entry.id, catalog: catalog, equipment: planningProfile.equipment)
        }
        activeSession = session
    }

    /// A new exercise for the workout in progress, with sets, reps, and load from
    /// ``ProgressionEngine`` as of the workout's own clock. `sets` overrides how many.
    private func prescribedEntry(for exercise: Exercise, order: Int, sets: Int? = nil) -> ExerciseEntry {
        let prescription = ProgressionEngine.prescribe(
            exercise: exercise, history: sessions, profile: planningProfile,
            catalog: catalog, recovery: recovery, asOf: workoutClock
        )
        return ExerciseEntry(
            exerciseID: exercise.id,
            order: order,
            sets: (0..<max(1, sets ?? prescription.sets)).map { _ in
                SetRecord(
                    kind: .working,
                    reps: prescription.reps,
                    weightKg: prescription.weightKg ?? 0,
                    isCompleted: false
                )
            },
            targetRestSeconds: prescription.restSeconds
        )
    }

    // MARK: Swapping an exercise

    /// The closest stand-ins for an exercise in the workout — same main muscles, your
    /// equipment and exclusions — leaving out what is already in the workout, what was
    /// swapped out of it, and anything that needs gear in `missing`.
    public func alternatives(
        forEntry entryID: UUID,
        missing: Set<Equipment> = [],
        limit: Int = 3
    ) -> [Exercise] {
        guard let session = activeSession,
              let entry = session.entries.first(where: { $0.id == entryID }),
              let exercise = catalog.exercise(id: entry.exerciseID)
        else { return [] }
        return ExerciseAlternatives.alternatives(
            to: exercise, profile: planningProfile, catalog: catalog,
            excluding: Set(session.entries.map(\.exerciseID)).union(swappedOut),
            missing: missing,
            limit: limit
        )
    }

    /// Swap an exercise in the workout for another — the rack is taken, the gear is not
    /// there, or it does not feel right today.
    ///
    /// Sets already logged stay where they are; the sets still to do move to the new
    /// exercise, prescribed from your history of it, with warm-ups if it needs them.
    /// `missing` becomes the gear left out of later swaps in this workout.
    public func swapExercise(
        entryID: UUID,
        to exercise: Exercise,
        missing: Set<Equipment>? = nil
    ) {
        guard garminUnits == nil, exercise.supportsRepLogging, var session = activeSession,
              let entry = session.entries.first(where: { $0.id == entryID })
        else { return }
        if let missing { missingGear = missing }
        swappedOut.insert(entry.exerciseID)

        let remaining = entry.sets.count { !$0.isCompleted && $0.kind != .warmup }
        let replacement = prescribedEntry(for: exercise, order: entry.order, sets: remaining)
        guard session.swapEntry(id: entryID, with: replacement) else { return }
        if profile.warmUpSets, !isLoggingPastWorkout {
            session.addWarmUps(
                toEntry: replacement.id, catalog: catalog, equipment: planningProfile.equipment
            )
        }
        activeSession = session
    }

    /// Swaps are remembered for one workout only.
    private func forgetSwaps() {
        missingGear = []
        swappedOut = []
    }

    // MARK: Supersets

    /// Pair an exercise with the one after it, to do back to back.
    public func linkWithNext(entryID: UUID) {
        guard garminUnits == nil, var session = activeSession else { return }
        guard session.linkWithNext(entryID) else { return }
        activeSession = session
    }

    /// Take an exercise out of its superset.
    public func unlinkSuperset(entryID: UUID) {
        guard garminUnits == nil, var session = activeSession else { return }
        session.unlinkSuperset(entryID)
        activeSession = session
    }

    /// Remove an exercise from the workout in progress.
    ///
    /// Refuses once anything in it has been logged: silently discarding completed sets
    /// is data loss, and the user has to uncomplete them first so the decision is
    /// explicit.
    @discardableResult
    public func removeExercise(entryID: UUID) -> Bool {
        guard garminUnits == nil, var session = activeSession,
              let index = session.entries.firstIndex(where: { $0.id == entryID })
        else { return false }
        guard session.entries[index].completedSetCount == 0 else { return false }

        session.entries.remove(at: index)
        // Renumber so `order` stays dense and the list cannot develop gaps.
        for position in session.entries.indices {
            session.entries[position].order = position
        }
        // Its superset partner, if it had one, is on its own now.
        session.dissolveLoneSupersets()
        activeSession = session
        return true
    }

    /// Exercises this user can do that are not already in the workout, for the picker.
    public func addableExercises(matching query: String) -> [Exercise] {
        let taken = Set(activeSession?.entries.map(\.exerciseID) ?? [])
        let pool = query.isEmpty ? catalog.exercises : catalog.search(query)
        return pool
            .filter {
                $0.supportsRepLogging && profile.permits($0, on: asOf)
                    && !taken.contains($0.id)
            }
            .sorted { $0.name < $1.name }
    }

    /// Whether the workout in progress was built by hand.
    public var isFreestyle: Bool {
        activeSession?.origin == .freestyle
    }

    /// Edit a set that has not been logged yet.
    public func update(
        setID: UUID,
        inEntry entryID: UUID,
        reps: Int? = nil,
        weightKg: Double? = nil,
        rir: Double? = nil
    ) {
        mutate(setID: setID, inEntry: entryID) { record in
            if let reps { record.reps = max(0, reps) }
            if let weightKg { record.weightKg = max(0, weightKg) }
            if let rir { record.rir = rir }
        }
    }

    /// Mark a set done, stamping when it happened: the real time on the phone, the
    /// demo's fixed instant — its sample history is laid out around one, and the wall
    /// clock would put today's sets years after it — or, for a past workout, when that
    /// workout was.
    public func completeSet(setID: UUID, inEntry entryID: UUID) {
        let stamp = workoutClock
        mutate(setID: setID, inEntry: entryID) { record in
            record.isCompleted = true
            record.completedAt = stamp
        }
    }

    /// Undo a logged set.
    public func uncompleteSet(setID: UUID, inEntry entryID: UUID) {
        mutate(setID: setID, inEntry: entryID) { record in
            record.isCompleted = false
            record.completedAt = nil
        }
    }

    /// Add another set to an exercise, copying the last one's prescription.
    public func addSet(toEntry entryID: UUID) {
        guard garminUnits == nil, var session = activeSession,
              let entryIndex = session.entries.firstIndex(where: { $0.id == entryID })
        else { return }

        let template = session.entries[entryIndex].sets.last
        session.entries[entryIndex].sets.append(
            SetRecord(
                kind: .working,
                reps: template?.reps ?? 8,
                weightKg: template?.weightKg ?? 0,
                isCompleted: false
            )
        )
        activeSession = session
    }

    private func mutate(
        setID: UUID,
        inEntry entryID: UUID,
        _ change: (inout SetRecord) -> Void
    ) {
        guard garminUnits == nil, var session = activeSession,
              let entryIndex = session.entries.firstIndex(where: { $0.id == entryID }),
              let setIndex = session.entries[entryIndex].sets.firstIndex(where: { $0.id == setID })
        else { return }

        change(&session.entries[entryIndex].sets[setIndex])
        activeSession = session
    }

    /// Finish and save. Sessions with nothing logged are discarded rather than
    /// saved empty — an abandoned workout is not training history.
    ///
    /// Returns the workout as saved, for the finish screen to show, or `nil` when
    /// there was nothing to save.
    @discardableResult
    public func finishWorkout(sessionRPE: Double?) async -> WorkoutSession? {
        guard garminUnits == nil, let active = activeSession else { return nil }
        let endedAt = pastWorkoutMinutes.map {
            active.startedAt.addingTimeInterval(TimeInterval($0 * 60))
        } ?? now
        return await finish(endingAt: endedAt, sessionRPE: sessionRPE)
    }

    /// Save the workout in progress to history, ending at `endedAt`, and close it.
    ///
    /// History first, the draft second. If saving to history fails nothing is closed:
    /// the workout stays on screen and in its draft with every set, ``finishError``
    /// says what happened, and it can be tried again. A retry saves the same session
    /// by its id, which replaces rather than adds, so it is never in history twice.
    private func finish(endingAt endedAt: Date, sessionRPE: Double?) async -> WorkoutSession? {
        guard garminUnits == nil, let active = activeSession else { return nil }

        // Warm-ups alone are not a workout: without a working set it is discarded,
        // the same as a session with nothing logged.
        guard !active.completedSets.isEmpty else {
            activeSession = nil
            pastWorkoutMinutes = nil
            activeRest = nil
            forgetSwaps()
            return nil
        }

        // With storage unavailable the store is the in-memory one, so this still
        // closes the workout for this launch; Today's banner already says nothing
        // will be kept. Refusing would leave a workout that can never end.
        let session = active.finished(at: endedAt, sessionRPE: sessionRPE)
        finishError = nil
        do {
            try await store.save(session: session)
            storeError = nil
        } catch {
            finishError = "Your workout could not be saved to your history. It is still "
                + "here, with every set you logged. Try again; it will not be saved twice."
            return nil
        }

        activeSession = nil
        pastWorkoutMinutes = nil
        activeRest = nil
        forgetSwaps()
        // Cleared now rather than in a moment: it is in history, and a draft left
        // behind would only be let go on the next launch.
        await flushDraft()
        // The clock catches up first, so recovery and volume count the workout just
        // finished rather than treating it as still to come.
        if followsWallClock, let ended = session.endedAt, ended > asOf {
            asOf = ended
        }
        // A failed attempt that did reach the store is replaced, never doubled.
        sessions.removeAll { $0.id == session.id }
        sessions.append(session)
        // A copy in Apple Health, if that is turned on. History is already safe, so
        // this never holds up the finish screen.
        if HealthPreferences.savesWorkouts {
            Task.detached(priority: .utility) { await HealthWriter.save(session) }
        }
        return session
    }

    /// Throw the workout away without saving.
    public func cancelWorkout() {
        activeSession = nil
        pastWorkoutMinutes = nil
        activeRest = nil
        forgetSwaps()
    }

    // MARK: History

    /// Every logged workout, newest first.
    public var history: [WorkoutSession] {
        WorkoutHistory.newestFirst(sessions)
    }

    /// A logged workout, if it still exists.
    public func session(id: UUID) -> WorkoutSession? {
        sessions.first { $0.id == id }
    }

    /// Records that still stand from one workout.
    public func records(fromSession sessionID: UUID) -> [PersonalRecord] {
        records.filter { $0.sessionID == sessionID }
    }

    /// Records from a workout worth celebrating: the ones that beat something.
    ///
    /// A lift's first session sets every kind of record at once, with nothing before
    /// it to beat, so a new person's first workout would announce dozens of "personal
    /// records". Those stay all-time bests, listed in History; the finish screen, the
    /// share card, and the badges while you log leave them out.
    public func celebratedRecords(fromSession sessionID: UUID) -> [PersonalRecord] {
        guard let session = session(id: sessionID) else { return [] }
        let known = RecordDetector.exercisesWithHistory(
            in: sessions, before: session.startedAt, excluding: sessionID
        )
        return records(fromSession: sessionID).filter { known.contains($0.exerciseID) }
    }

    /// The exercises a workout did for the first time.
    public func firstTimeExerciseIDs(inSession sessionID: UUID) -> Set<String> {
        guard let session = session(id: sessionID) else { return [] }
        let known = RecordDetector.exercisesWithHistory(
            in: sessions, before: session.startedAt, excluding: sessionID
        )
        let done = session.entries
            .filter { !$0.completedWorkingSets.isEmpty }
            .map(\.exerciseID)
        return Set(done).subtracting(known)
    }

    /// Replace a logged workout with a corrected copy, and persist it.
    ///
    /// The whole corrected session is saved at once rather than set by set: the
    /// editor works on a draft, so a half-made change never reaches the store and a
    /// cancelled edit leaves nothing behind. Everything derived — records, recovery,
    /// volume, the next plan — recomputes from the corrected log.
    ///
    /// A workout left with no working set is deleted instead, the same rule finishing
    /// one applies: warm-ups alone, or nothing at all, is not training history.
    @discardableResult
    public func saveEdits(to edited: WorkoutSession) async -> Bool {
        guard sessions.contains(where: { $0.id == edited.id }) else { return false }
        guard !edited.completedSets.isEmpty else {
            return await deleteSession(id: edited.id)
        }

        do {
            try await store.save(session: edited)
            storeError = nil
        } catch {
            storeError = String(describing: error)
            return false
        }

        // Looked up again after the await: the list can change while the save runs.
        if let index = sessions.firstIndex(where: { $0.id == edited.id }) {
            sessions[index] = edited
        }
        return true
    }

    /// Delete a logged workout for good. Anything it earned — records, fatigue, weekly
    /// volume — goes with it on the recompute.
    @discardableResult
    public func deleteSession(id: UUID) async -> Bool {
        do {
            try await store.deleteSession(id: id)
            storeError = nil
        } catch {
            storeError = String(describing: error)
            return false
        }
        sessions.removeAll { $0.id == id }
        // So do any picture or clip made to share it. Every share makes its files
        // afresh, so nothing else in that folder is worth keeping.
        ShareFiles.removeAll()
        return true
    }

    /// Today's self-report, if one has been filed.
    public var todayReadiness: ReadinessReport? {
        profile.readiness(on: asOf)
    }

    /// File or replace today's self-report, and persist it.
    ///
    /// Assigning to `profile` recomputes the whole engine, so the plan and the heatmap
    /// respond the moment the slider moves.
    public func recordReadiness(feeling: Int, isRestDay: Bool, note: String? = nil) async {
        let report = ReadinessReport(
            day: asOf, feeling: feeling, isRestDay: isRestDay, note: note
        )
        profile.readinessReports = profile.readinessReports.upserting(report)
        await saveSettings()
    }

    /// Withdraw today's report, returning to "no information".
    public func clearReadiness() async {
        let day = Calendar.current.startOfDay(for: asOf)
        profile.readinessReports = profile.readinessReports.filter { $0.day != day }
        await saveSettings()
    }

    public func lifestyleEntry(on date: Date) -> LifestyleEntry? {
        profile.lifestyleEntries.entry(on: date)
    }

    /// An empty edit deletes the day. Keep the editor open on failure, and roll
    /// back only this change so an unrelated settings update is never lost.
    @discardableResult
    public func saveLifestyleEntry(_ entry: LifestyleEntry) async -> Bool {
        let currentTime = followsWallClock ? Date() : asOf
        guard hasLoaded, !isRestoringArchive, !isProfileUnreadable,
              storageUnavailableReason == nil, entry.day <= currentTime,
              (entry.manualSleep?.end ?? entry.day) <= currentTime,
              let entries = profile.lifestyleEntries.upserting(entry)
        else { return false }
        let previous = profile.lifestyleEntries
        guard entries != previous else { return true }
        settingsWritesInFlight += 1
        defer { settingsWritesInFlight -= 1 }
        profile.lifestyleEntries = entries
        do {
            try await store.save(profile: profile)
            storeError = nil
            return true
        } catch {
            if profile.lifestyleEntries == entries {
                profile.lifestyleEntries = previous
            }
            storeError = String(describing: error)
            return false
        }
    }

    // MARK: Profile edits
    //
    // Synchronous, so the profile — and with it the plan — changes the instant the
    // control does, and two quick taps can never both start from the same stale copy.
    // Saving follows on its own: "never suggest this" is also offered on Today and in
    // every form guide, where no Settings screen is around to write it down.

    /// Whether an exercise has been ruled out by name.
    public func isExcluded(exerciseID: String) -> Bool {
        profile.excludedExerciseIDs.contains(exerciseID)
    }

    /// Never suggest an exercise again, or allow it back.
    public func setExercise(_ exerciseID: String, excluded: Bool) {
        var updated = profile
        updated.setExercise(exerciseID, excluded: excluded)
        apply(updated)
    }

    /// Rule a muscle out for an injury, or back in.
    public func setMuscle(_ muscle: Muscle, excluded: Bool) {
        var updated = profile
        updated.setMuscle(muscle, excluded: excluded)
        apply(updated)
    }

    /// Ask for more of a muscle, or stop.
    public func setMuscle(_ muscle: Muscle, prioritised: Bool) {
        var updated = profile
        guard updated.setMuscle(muscle, prioritised: prioritised) else { return }
        apply(updated)
    }

    /// Change the equipment you have.
    public func setAvailableEquipment(_ available: Set<Equipment>) {
        var updated = profile
        updated.setAvailableEquipment(available)
        apply(updated)
    }

    /// Change where you usually train, and with it your equipment.
    public func setPlace(_ place: EquipmentPreset) {
        var updated = profile
        updated.setPlace(place)
        apply(updated)
    }

    /// Change how the bar, plates, or dumbbells load. Which equipment is available
    /// goes through ``setAvailableEquipment(_:)`` instead, which keeps the loading
    /// usable.
    public func setEquipment(_ equipment: EquipmentProfile) {
        var updated = profile
        updated.equipment = equipment
        apply(updated)
    }

    /// Set or clear your bodyweight. Returns `false`, changing nothing, for a value
    /// outside ``UserProfile/bodyweightRangeKg``.
    @discardableResult
    public func setBodyweight(_ kg: Double?) -> Bool {
        var updated = profile
        if let kg {
            // Noted against today, so the weigh-ins build a trend.
            guard updated.recordBodyweight(kg, on: followsWallClock ? Date() : asOf) else {
                return false
            }
        } else {
            guard updated.setBodyweight(nil) else { return false }
        }
        apply(updated)
        return true
    }

    /// Start heavy lifts with warm-up sets, or not. Applies to workouts started from
    /// now on.
    public func setWarmUpSets(_ enabled: Bool) {
        var updated = profile
        updated.warmUpSets = enabled
        apply(updated)
    }

    /// Set or clear your age. Returns `false`, changing nothing, for an age outside
    /// ``UserProfile/ageRange``.
    @discardableResult
    public func setAge(_ age: Int?) -> Bool {
        var updated = profile
        guard updated.setAge(age, on: asOf) else { return false }
        apply(updated)
        return true
    }

    /// Set your gender, or clear it.
    public func setGender(_ gender: Gender?) {
        var updated = profile
        updated.gender = gender
        apply(updated)
    }

    /// Write in what the first-launch questions collected.
    /// Set or clear your note on an exercise.
    public func setNote(_ text: String, for exerciseID: String) {
        var updated = profile
        updated.setNote(text, for: exerciseID)
        apply(updated)
    }

    /// Mark a lift as one you already do, or not.
    public func setFamiliar(_ exerciseID: String, _ isFamiliar: Bool) {
        var updated = profile
        if isFamiliar {
            updated.familiarExerciseIDs.insert(exerciseID)
        } else {
            updated.familiarExerciseIDs.remove(exerciseID)
            updated.startingWeightsKg[exerciseID] = nil
        }
        apply(updated)
    }

    public func adopt(_ answers: OnboardingAnswers) {
        apply(answers.applied(to: profile, on: asOf))
    }

    /// Adopt an edited profile, if anything changed, and save it.
    func apply(_ updated: UserProfile) {
        guard updated != profile else { return }
        profile = updated
        Task { await self.saveSettings() }
    }

    /// Fold deferred writes into the main database. Called when the app backgrounds.
    public func flush() async {
        await flushDraft()
        do {
            try await store.flush()
        } catch {
            // Deliberately not surfaced: a missed checkpoint costs tidiness, not data,
            // and an error banner on the way out of the app helps nobody.
            storeError = nil
        }
    }

    /// Merge an imported archive into local history and persist it.
    ///
    /// Merge, never replace: restoring an old backup must not delete last week. The
    /// profile and recovery settings from the file are adopted too, since importing on
    /// a fresh device is meant to restore your setup and not just your logs.
    ///
    /// Returns the number of sessions that actually changed, so the UI can report what
    /// happened rather than a vague "done".
    @discardableResult
    public func importArchive(_ archive: ExportArchive) async throws -> Int {
        guard hasLoaded, historyLoadError == nil, storageUnavailableReason == nil else {
            throw StoreError.operationFailed("workout storage is unavailable")
        }
        guard !isRestoringArchive, !garmin.saving, settingsWritesInFlight == 0 else {
            throw StoreError.operationFailed("another data operation is in progress")
        }
        isRestoringArchive = true
        defer { isRestoringArchive = false }
        let archive = archive.mergingLifestyle(from: profile)
        try await store.save(archive: archive)
        let plan = DataTransfer.plan(importing: archive, into: sessions)
        let merged = DataTransfer.merged(importing: archive, into: sessions)
        storeError = nil
        profile = archive.profile
        recovery = archive.recovery
        // Both were just written over on purpose, so neither is unreadable any more.
        unreadable[.profile] = nil
        unreadable[.recovery] = nil
        // Assigned last: its `didSet` recomputes everything, so the profile is already
        // in place when the engine runs.
        sessions = merged
        return plan.changeCount
    }

    /// Delete every workout and routine and start again: empty on the phone, from
    /// sample history in the demo. Settings stay — equipment, priorities, the lock —
    /// since they describe you, not your training so far.
    public func deleteAllWorkouts() async {
        guard !garmin.saving else { return }
        isDeletingWorkouts = true
        defer { isDeletingWorkouts = false }
        // The demo's history is laid out around its fixed instant, and the phone's
        // around now.
        let resetAt = followsWallClock ? Date() : SampleData.reference
        // Pictures and clips made for sharing go too, and so does a rest alert for a
        // workout that is about to stop existing.
        ShareFiles.removeAll()
        RestAlerts.cancel()
        do {
            try await store.deleteEverything()
            let seed = seedsSampleHistory
                ? SampleData.history(catalog: catalog, endingAt: resetAt)
                : []
            if !seed.isEmpty {
                try await store.save(sessions: seed)
            }
            try await store.save(profile: profile)
            try await store.save(recovery: recovery)
            activeSession = nil
            pastWorkoutMinutes = nil
            activeRest = nil
            forgetSwaps()
            // The store dropped the routines with everything else.
            templates = []
            asOf = resetAt
            sessions = seed
            storeError = nil
            // Everything that could not be read has just been deleted.
            historyLoadError = nil
            unreadable = [:]
        } catch {
            // Read back what is actually there: the delete may have gone through with
            // only a later save failing, and then nothing is "untouched" any more.
            await load()
            storeError = String(describing: error)
        }
    }

    // MARK: On-device personalization

    /// Let Apple's on-device model add a small preference signal to exercise
    /// selection. The deterministic workout is built first and remains the fallback
    /// if the model is unavailable, returns unusable data, or fails.
    public func personalizePlanWithLocalAI() async {
        guard !isPersonalizingPlan else { return }
        guard localAIUnavailableReason == nil else {
            localAIMessage = localAIUnavailableReason
            return
        }
        guard !plan.isEmpty else { return }

        isPersonalizingPlan = true
        didPersonalizePlan = false
        localAIMessage = "Considering your training on this device…"
        let revision = planRevision
        defer { isPersonalizingPlan = false }

        let currentIDs = Set(plan.map(\.exercise.id))
        let alternatives = WorkoutGenerator.personalizationCandidates(
            profile: planningProfile,
            history: sessions,
            catalog: catalog,
            recovery: recovery,
            asOf: asOf,
            focus: focus,
            excluding: currentIDs
        )

        guard !alternatives.isEmpty else {
            localAIMessage = "Your standard workout already uses the available exercises."
            return
        }

        let currentPlanContext = plan.map { planned in
            "\(planned.exercise.id) | \(planned.exercise.name) | "
                + planned.exercise.primaryMuscles.map(\.displayName).joined(separator: ", ")
        }.joined(separator: "\n")
        let alternativesContext = alternatives.map { exercise in
            "\(exercise.id) | \(exercise.name) | \(exercise.pattern.displayName) | "
                + exercise.primaryMuscles.map(\.displayName).joined(separator: ", ")
        }.joined(separator: "\n")
        let shortfalls = (generated?.unmetDeficits ?? [])
            .prefix(5)
            .map { "\($0.muscle.displayName): \($0.setsShort.rounded(.up).formatted(.number.precision(.fractionLength(0)))) short" }
            .joined(separator: ", ")
        let recentNames = sessions
            .sorted { $0.startedAt > $1.startedAt }
            .prefix(5)
            .flatMap { session in
                session.orderedEntries.compactMap { entry in
                    catalog.exercise(id: entry.exerciseID)?.name
                }
            }
            .prefix(12)
            .joined(separator: ", ")

        do {
            let ids = try await LocalWorkoutAI.preferredExerciseIDs(
                goal: profile.goal.rawValue,
                experience: profile.experience.displayName,
                ageRange: profile.ageBand(on: asOf)?.displayName ?? "Not given",
                readiness: profile.readiness(on: asOf)?.displayName ?? "Normal",
                readinessNote: profile.readiness(on: asOf)?.note,
                weeklyShortfalls: shortfalls.isEmpty ? "None reported" : shortfalls,
                recentExercises: recentNames.isEmpty ? "No recent exercise history" : recentNames,
                currentPlan: currentPlanContext,
                alternatives: alternativesContext
            )

            guard revision == planRevision else {
                localAIMessage = "Your workout details changed. Run the on-device suggestions again."
                return
            }

            let allowedIDs = Set(alternatives.map(\.id))
            var seen = Set<String>()
            let preferredIDs = ids.filter {
                allowedIDs.contains($0) && seen.insert($0).inserted
            }

            guard !preferredIDs.isEmpty else {
                localAIMessage = "The on-device model kept your standard workout unchanged."
                return
            }

            let baselineIDs = Set((generated?.picks ?? []).map(\.exercise.id))
            let refinedPlan = buildPlan(aiPreferredExerciseIDs: Set(preferredIDs))
            let personalizedIDs = Set((generated?.picks ?? []).map(\.exercise.id))
            guard !personalizedIDs.isDisjoint(with: preferredIDs),
                  personalizedIDs != baselineIDs
            else {
                plan = buildPlan()
                localAIMessage = "The standard workout rules kept your original plan."
                return
            }

            plan = refinedPlan
            didPersonalizePlan = true
            localAIMessage = "Exercise choices were gently personalized on this device. "
                + "The workout engine still applies equipment, recovery, time, and progression rules."
        } catch {
            localAIMessage = "On-device suggestions did not complete. Your standard workout is still active."
        }
    }

    // MARK: Recomputation

    /// Recompute everything derived. Cheap enough to do wholesale — the whole
    /// engine is pure functions over a few dozen sessions — and wholesale means
    /// there is no cache-invalidation bug to have.
    private func recompute() {
        planRevision += 1
        didPersonalizePlan = false
        localAIMessage = nil
        fatigue = FatigueModel.state(
            at: asOf, sessions: sessions, catalog: catalog, recovery: recovery,
            selfReportedMultiplier: profile.fatigueMultiplier(on: asOf),
            recentTraining: profile.recentTraining,
            outsideWorkouts: profile.outsideWorkouts(given: sessions)
        )
        readouts = muscleReadouts(for: fatigue, endingAt: asOf)

        plan = buildPlan()
        focusSuggestion = WorkoutGenerator.suggestedFocus(
            profile: planningProfile, history: sessions, catalog: catalog,
            recovery: recovery, asOf: asOf
        )
        recalibrated = FatigueModel.recalibrate(
            recovery, sessions: sessions, catalog: catalog
        )
        records = RecordDetector.records(
            in: sessions, catalog: catalog, bodyweightKg: profile.bodyweightKg
        )
        logCoins = CoinRules.tally(
            sessions: sessions,
            recordSessions: RecordDetector.sessionsWithCelebratedRecords(
                in: sessions, catalog: catalog, bodyweightKg: profile.bodyweightKg
            ),
            daysPerWeek: profile.daysPerWeek,
            asOf: asOf
        )
        // A workout logged, a rest day, a plan moved: any of them can change which
        // reminders should be waiting.
        remindersMayHaveChanged()
    }

    /// One row per muscle: its fatigue in `fatigue`, and its sets over the week
    /// ending at `date` against its landmarks.
    private func muscleReadouts(for fatigue: FatigueState, endingAt date: Date) -> [MuscleReadout] {
        let weekly = VolumeAccounting.trailingWeek(
            sessions: sessions, catalog: catalog, endingAt: date
        )
        return Muscle.displayOrdered.map { muscle in
            let landmarks = VolumeLandmarks.landmarks(
                for: muscle, experience: profile.experience
            )
            let sets = weekly[muscle] ?? 0
            return MuscleReadout(
                muscle: muscle,
                fatigue: fatigue.fatigue(for: muscle),
                weeklySets: sets,
                landmarks: landmarks,
                status: landmarks.status(sets: sets),
                isPriority: profile.priorityMuscles.contains(muscle),
                isExcluded: profile.excludedMuscles.contains(muscle)
            )
        }
    }

    /// Recovery as it stands now, or as it would read at a later `date` with nothing
    /// new logged. For looking ahead on the Recovery screen: the app's own clock,
    /// and so Today's plan and the date a workout is stamped with, stay where they
    /// are.
    public func recoveryReading(asOf date: Date? = nil) -> RecoveryReading {
        guard let date, date > asOf else {
            return RecoveryReading(asOf: asOf, fatigue: fatigue, readouts: readouts)
        }
        let state = FatigueModel.state(
            at: date, sessions: sessions, catalog: catalog, recovery: recovery,
            selfReportedMultiplier: profile.fatigueMultiplier(on: date),
            recentTraining: profile.recentTraining,
            outsideWorkouts: profile.outsideWorkouts(given: sessions)
        )
        return RecoveryReading(
            asOf: date, fatigue: state, readouts: muscleReadouts(for: state, endingAt: date)
        )
    }

    /// Build the day's deterministic workout, with optional local-AI preferences.
    /// The generator owns selection constraints and the progression engine owns all
    /// loads and rep targets; this layer only derives presentation details.
    private func buildPlan(aiPreferredExerciseIDs: Set<String> = []) -> [PlannedExercise] {
        let workout = WorkoutGenerator.generate(
            profile: planningProfile, history: sessions, catalog: catalog,
            recovery: recovery, asOf: asOf,
            focus: focus,
            aiPreferredExerciseIDs: aiPreferredExerciseIDs
        )
        generated = workout

        return workout.picks.map { pick in
            let exercise = pick.exercise
            let last = ProgressionEngine.lastPerformance(
                of: exercise.id, in: sessions, before: asOf
            )

            let estimate = last.flatMap { performance in
                OneRepMax.best(
                    sets: performance.sets.map { (set: $0, exercise: exercise) },
                    bodyweightKg: profile.bodyweightKg
                )
            }

            let plates: PlateSolution? = {
                guard exercise.loadStyle.usesPlatesPerSide,
                      let weight = pick.prescription.weightKg
                else { return nil }
                let bar = exercise.loadStyle == .barbell ? planningProfile.equipment.barbellKg : 0
                return PlateMath.solve(
                    targetKg: weight, barKg: bar, plates: planningProfile.equipment.plates
                )
            }()

            return PlannedExercise(
                exercise: exercise,
                prescription: pick.prescription,
                lastPerformed: last?.date,
                estimate: estimate,
                plates: plates,
                score: pick.score,
                estimatedMinutes: pick.estimatedMinutes
            )
        }
    }

    // MARK: Summary figures

    /// The reps in reserve every set is aiming for today: the goal's target, plus the
    /// extra rep a rough or wrecked self-report adds. The rest timer compares logged
    /// sets against this.
    public var todaysTargetRIR: Double {
        profile.goal.targetRIR
            + (profile.readiness(on: asOf)?.rirIncrease
                ?? profile.healthReadiness(on: asOf)?.rirIncrease ?? 0)
    }

    /// Muscles below their minimum effective volume, worst deficit first. The
    /// generator's hunger signal, shown directly. Ruled-out muscles are left out, as
    /// the generator leaves them out: nagging someone to train an injury is the
    /// opposite of what excluding it asked for.
    public var underTrained: [MuscleReadout] {
        readouts
            .filter { $0.status == .underMinimum && !$0.isExcluded }
            .sorted { $0.landmarks.deficit(sets: $0.weeklySets) > $1.landmarks.deficit(sets: $1.weeklySets) }
    }

    public var overreaching: [MuscleReadout] {
        readouts.filter { $0.status == .overreaching }
    }

    /// Total effective sets across every muscle this week.
    public var weeklySetTotal: Double {
        readouts.reduce(0) { $0 + $1.weeklySets }
    }

    public var sessionsThisWeek: Int {
        let weekAgo = asOf.addingTimeInterval(-7 * 24 * 3600)
        return sessions.count { $0.startedAt > weekAgo && $0.startedAt <= asOf }
    }

    /// The joints carrying the most accumulated stress, worst first.
    public var joints: [(joint: Joint, stress: Double)] {
        recoveryReading().joints
    }

    /// Records set most recently first. What the Today screen shows.
    public var recentRecords: [PersonalRecord] {
        records.sorted { $0.achievedAt > $1.achievedAt }
    }

    /// Records the in-progress workout has earned so far.
    ///
    /// Computed live rather than at the end, so a PR is visible the moment the set
    /// is logged — which is the only moment it actually feels like one.
    ///
    /// Only for lifts done before: a first time sets every record at once, which is a
    /// starting point, not something to celebrate set by set.
    public var activeRecords: [PersonalRecord] {
        guard let activeSession else { return [] }
        let known = RecordDetector.exercisesWithHistory(
            in: sessions, before: activeSession.startedAt, excluding: activeSession.id
        )
        return RecordDetector.newRecords(
            in: activeSession,
            history: sessions + [activeSession],
            catalog: catalog,
            bodyweightKg: profile.bodyweightKg
        )
        .filter { known.contains($0.exerciseID) }
    }

    /// Records earned so far by one exercise in the current workout.
    public func activeRecords(forExercise exerciseID: String) -> [PersonalRecord] {
        activeRecords.filter { $0.exerciseID == exerciseID }
    }

    /// All-time bests for one exercise.
    public func records(forExercise exerciseID: String) -> [PersonalRecord] {
        records.filter { $0.exerciseID == exerciseID }
    }

    /// Display name for a record's exercise, falling back to the slug so a record
    /// for a deleted custom exercise is still legible rather than blank.
    public func exerciseName(for record: PersonalRecord) -> String {
        catalog.exercise(id: record.exerciseID)?.name ?? record.exerciseID
    }

    /// Shift the clock, so recovery can be inspected into the future.
    public func advance(days: Double) {
        asOf = asOf.addingTimeInterval(days * 24 * 3600)
    }

    public func resetClock() {
        asOf = followsWallClock ? Date() : SampleData.reference
    }

    /// How long the app can be away before coming back moves the clock — unless the
    /// day has changed, which always does, since today's readiness belongs to today.
    public static let clockSyncInterval: TimeInterval = 3600

    /// Bring the clock up to now, when coming back to the app.
    ///
    /// A phone app can sit suspended for days without being relaunched, and without
    /// this, recovery and today's plan thought no time had passed. Not on every return:
    /// moving the clock rebuilds the plan, which would throw away on-device
    /// personalization after a glance at another app. Only ever forward, so looking
    /// ahead on the Recovery screen is not undone by switching apps.
    public func syncClock(to now: Date = Date()) {
        guard followsWallClock, now > asOf else { return }
        let isNewDay = !Calendar.current.isDate(now, inSameDayAs: asOf)
        guard isNewDay || now.timeIntervalSince(asOf) >= Self.clockSyncInterval else { return }
        if isNewDay { stepsToday = nil }
        asOf = now
    }
}
