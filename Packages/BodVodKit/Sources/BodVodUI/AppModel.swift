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
    // MARK: Inputs

    public var profile: UserProfile {
        didSet { recompute() }
    }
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

    public let catalog: ExerciseCatalog
    /// Why the catalog failed to load, when it did. Surfaced rather than swallowed:
    /// an app that launches with no exercises and no explanation is far worse to
    /// debug than one that can say why.
    public let catalogError: String?

    /// Where history lives. `any WorkoutStore` rather than a concrete type so this
    /// target never learns whether that is SQLite, memory, or something later —
    /// which is also why `BodVodUI` does not depend on `BodVodStore`.
    public let store: any WorkoutStore

    /// The workout in progress, if there is one.
    ///
    /// The same `WorkoutSession` type as history: a generated workout is sets with
    /// `isCompleted == false` holding prescribed values, and logging fills in what
    /// actually happened. One type means the UI never reconciles a "planned" model
    /// against an "actual" one.
    public private(set) var activeSession: WorkoutSession?

    /// Set when a save fails, so the UI can say so instead of pretending it worked.
    public private(set) var storeError: String?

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

    /// The generated plan behind ``plan`` — notes, unmet deficits, and the time
    /// estimate. Kept so the UI can show what was left out rather than implying the
    /// session covers everything.
    public private(set) var generated: GeneratedWorkout?

    /// Saved templates, most recently used first.
    public private(set) var templates: [WorkoutTemplate] = []

    public init(
        store: any WorkoutStore = InMemoryWorkoutStore(),
        profile: UserProfile = UserProfile(goal: .hypertrophy, experience: .intermediate,
                                           bodyweightKg: 78),
        asOf: Date = SampleData.reference
    ) {
        let result = ExerciseCatalog.bundledResult
        catalog = result.catalog
        catalogError = result.error
        self.store = store

        self.profile = profile
        self.asOf = asOf
        recovery = RecoveryProfile(profile: profile)
        sessions = []

        fatigue = .fresh(asOf: asOf)
        recalibrated = RecoveryProfile(profile: profile)
        recompute()
    }

    // MARK: Loading

    /// Load everything from the store, seeding sample history the first time.
    ///
    /// Seeding writes the sample sessions to the store rather than holding them in
    /// memory, so persistence is genuinely exercised from the first launch: quit,
    /// reopen, and it is the same data because it was really saved.
    public func load() async {
        do {
            var stored = try await store.loadSessions()

            if stored.isEmpty {
                let seed = SampleData.history(catalog: catalog, endingAt: asOf)
                try await store.save(sessions: seed)
                stored = seed
            }

            if let storedProfile = try await store.loadProfile() {
                profile = storedProfile
            } else {
                try await store.save(profile: profile)
            }

            if let storedRecovery = try await store.loadRecoveryProfile() {
                recovery = storedRecovery
            } else {
                try await store.save(recovery: recovery)
            }

            templates = try await store.loadTemplates()

            // Assigned last: `sessions` has a `didSet` that recomputes everything,
            // so setting it after the profile avoids computing twice with a stale one.
            sessions = stored
            storeError = nil
        } catch {
            storeError = String(describing: error)
        }
    }

    /// Persist the profile and recovery settings. Called from the settings screen.
    public func saveSettings() async {
        do {
            try await store.save(profile: profile)
            try await store.save(recovery: recovery)
            storeError = nil
        } catch {
            storeError = String(describing: error)
        }
    }

    // MARK: The active workout

    /// Turn today's plan into a workout of prescribed, uncompleted sets.
    public func startWorkout() {
        guard activeSession == nil, !plan.isEmpty else { return }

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

        activeSession = WorkoutSession(
            startedAt: asOf,
            // Named from what it trains, which the generator works out.
            title: generated.map { GeneratedWorkout.title(for: $0.picks) } ?? "Workout",
            entries: entries,
            bodyweightKg: profile.bodyweightKg,
            origin: .generated
        )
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
        guard activeSession == nil else { return }

        let session = template.instantiate(
            profile: profile, history: sessions, catalog: catalog,
            recovery: recovery, asOf: asOf
        )
        guard !session.entries.isEmpty else {
            storeError = "Nothing in \"\(template.name)\" is available with your current "
                + "equipment and exclusions."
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
            return !profile.permits(exercise)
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
        guard activeSession == nil else { return }
        activeSession = WorkoutSession(
            startedAt: asOf,
            title: "My workout",
            entries: [],
            bodyweightKg: profile.bodyweightKg,
            origin: .freestyle
        )
    }

    /// Add an exercise to the workout in progress.
    ///
    /// Sets, reps, and load come from ``ProgressionEngine`` rather than blank fields, so
    /// choosing an exercise you have done before arrives already calibrated to your
    /// history — the same prescription the generator would have made. Building your own
    /// session should mean choosing the *movements*, not re-deriving your working weight
    /// from memory.
    public func addExercise(_ exercise: Exercise) {
        guard var session = activeSession else { return }
        guard !session.entries.contains(where: { $0.exerciseID == exercise.id }) else { return }

        let prescription = ProgressionEngine.prescribe(
            exercise: exercise, history: sessions, profile: profile,
            catalog: catalog, recovery: recovery, asOf: asOf
        )

        session.entries.append(
            ExerciseEntry(
                exerciseID: exercise.id,
                order: (session.entries.map(\.order).max() ?? -1) + 1,
                sets: (0..<prescription.sets).map { _ in
                    SetRecord(
                        kind: .working,
                        reps: prescription.reps,
                        weightKg: prescription.weightKg ?? 0,
                        isCompleted: false
                    )
                },
                targetRestSeconds: prescription.restSeconds
            )
        )
        activeSession = session
    }

    /// Remove an exercise from the workout in progress.
    ///
    /// Refuses once anything in it has been logged: silently discarding completed sets
    /// is data loss, and the user has to uncomplete them first so the decision is
    /// explicit.
    @discardableResult
    public func removeExercise(entryID: UUID) -> Bool {
        guard var session = activeSession,
              let index = session.entries.firstIndex(where: { $0.id == entryID })
        else { return false }
        guard session.entries[index].completedSetCount == 0 else { return false }

        session.entries.remove(at: index)
        // Renumber so `order` stays dense and the list cannot develop gaps.
        for position in session.entries.indices {
            session.entries[position].order = position
        }
        activeSession = session
        return true
    }

    /// Exercises this user can do that are not already in the workout, for the picker.
    public func addableExercises(matching query: String) -> [Exercise] {
        let taken = Set(activeSession?.entries.map(\.exerciseID) ?? [])
        let pool = query.isEmpty ? catalog.exercises : catalog.search(query)
        return pool
            .filter { profile.permits($0) && !taken.contains($0.id) }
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

    /// Mark a set done, stamping when it happened.
    ///
    /// `asOf` is used as "now" rather than `Date()` so the demo stays coherent — the
    /// sample history is laid out relative to a fixed reference instant, and mixing
    /// in the real wall clock would put today's sets years after it.
    public func completeSet(setID: UUID, inEntry entryID: UUID) {
        mutate(setID: setID, inEntry: entryID) { record in
            record.isCompleted = true
            record.completedAt = self.asOf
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
        guard var session = activeSession,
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
        guard var session = activeSession,
              let entryIndex = session.entries.firstIndex(where: { $0.id == entryID }),
              let setIndex = session.entries[entryIndex].sets.firstIndex(where: { $0.id == setID })
        else { return }

        change(&session.entries[entryIndex].sets[setIndex])
        activeSession = session
    }

    /// Finish and save. Sessions with nothing logged are discarded rather than
    /// saved empty — an abandoned workout is not training history.
    public func finishWorkout(sessionRPE: Double?) async {
        guard var session = activeSession else { return }

        guard session.completedSetCount > 0 else {
            activeSession = nil
            return
        }

        session.endedAt = asOf
        session.sessionRPE = sessionRPE
        // Prescribed-but-never-logged sets are dropped: keeping them would leave
        // uncompleted sets in history, and every engine accessor filters on
        // `isCompleted` anyway, so they would be invisible dead weight.
        for index in session.entries.indices {
            session.entries[index].sets.removeAll { !$0.isCompleted }
        }
        session.entries.removeAll { $0.sets.isEmpty }

        do {
            try await store.save(session: session)
            storeError = nil
        } catch {
            storeError = String(describing: error)
        }

        activeSession = nil
        sessions.append(session)
    }

    /// Throw the workout away without saving.
    public func cancelWorkout() {
        activeSession = nil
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

    /// Fold deferred writes into the main database. Called when the app backgrounds.
    public func flush() async {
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
    public func importArchive(_ archive: ExportArchive) async -> Int {
        let plan = DataTransfer.plan(importing: archive, into: sessions)
        let merged = DataTransfer.merged(importing: archive, into: sessions)

        do {
            // Sessions first, then settings, so a failure part-way leaves the log
            // consistent rather than the settings pointing at history that is not there.
            try await store.save(sessions: archive.sessions)
            try await store.save(profile: archive.profile)
            try await store.save(recovery: archive.recovery)
            storeError = nil
        } catch {
            storeError = String(describing: error)
            // Nothing is applied in memory if the write failed — otherwise the UI would
            // show imported data that is not on disk and will vanish on relaunch.
            return 0
        }

        profile = archive.profile
        recovery = archive.recovery
        // Assigned last: its `didSet` recomputes everything, so the profile is already
        // in place when the engine runs.
        sessions = merged
        return plan.changeCount
    }

    /// Delete every stored session and start again from sample data.
    public func resetToSampleData() async {
        let resetAt = Date()
        do {
            try await store.deleteEverything()
            let seed = SampleData.history(catalog: catalog, endingAt: resetAt)
            try await store.save(sessions: seed)
            try await store.save(profile: profile)
            try await store.save(recovery: recovery)
            activeSession = nil
            asOf = resetAt
            sessions = seed
            storeError = nil
        } catch {
            storeError = String(describing: error)
        }
    }

    // MARK: Recomputation

    /// Recompute everything derived. Cheap enough to do wholesale — the whole
    /// engine is pure functions over a few dozen sessions — and wholesale means
    /// there is no cache-invalidation bug to have.
    private func recompute() {
        fatigue = FatigueModel.state(
            at: asOf, sessions: sessions, catalog: catalog, recovery: recovery,
            selfReportedMultiplier: profile.fatigueMultiplier(on: asOf)
        )
        let weekly = VolumeAccounting.trailingWeek(
            sessions: sessions, catalog: catalog, endingAt: asOf
        )

        readouts = Muscle.displayOrdered.map { muscle in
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
                isPriority: profile.priorityMuscles.contains(muscle)
            )
        }

        plan = buildPlan()
        recalibrated = FatigueModel.recalibrate(
            recovery, sessions: sessions, catalog: catalog
        )
        records = RecordDetector.records(
            in: sessions, catalog: catalog, bodyweightKg: profile.bodyweightKg
        )
    }

    /// The day's plan.
    ///
    /// The generator does not exist yet, so this stands in for it honestly: take
    /// the exercises the most recent session used, and prescribe each one properly
    /// through ``ProgressionEngine``. The prescriptions are real; only the exercise
    /// *selection* is a placeholder, and it is labelled as such in the UI.
    /// Today's plan, from the generator.
    ///
    /// Exercise *selection* is `WorkoutGenerator`'s; the load, reps, and rationale on
    /// each pick are `ProgressionEngine`'s, which the generator already called. The
    /// extra work here is only what the UI needs on top: the 1RM estimate and the
    /// plate breakdown.
    private func buildPlan() -> [PlannedExercise] {
        let workout = WorkoutGenerator.generate(
            profile: profile, history: sessions, catalog: catalog,
            recovery: recovery, asOf: asOf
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
                let bar = exercise.loadStyle == .barbell ? profile.equipment.barbellKg : 0
                return PlateMath.solve(
                    targetKg: weight, barKg: bar, plates: profile.equipment.plates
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

    /// Muscles below their minimum effective volume, worst deficit first. The
    /// generator's hunger signal, shown directly.
    public var underTrained: [MuscleReadout] {
        readouts
            .filter { $0.status == .underMinimum }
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
        fatigue.jointsByStress.filter { $0.stress > 0.01 }
    }

    /// Records set most recently first. What the Today screen shows.
    public var recentRecords: [PersonalRecord] {
        records.sorted { $0.achievedAt > $1.achievedAt }
    }

    /// Records the in-progress workout has earned so far.
    ///
    /// Computed live rather than at the end, so a PR is visible the moment the set
    /// is logged — which is the only moment it actually feels like one.
    public var activeRecords: [PersonalRecord] {
        guard let activeSession else { return [] }
        return RecordDetector.newRecords(
            in: activeSession,
            history: sessions + [activeSession],
            catalog: catalog,
            bodyweightKg: profile.bodyweightKg
        )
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
        asOf = SampleData.reference
    }
}
