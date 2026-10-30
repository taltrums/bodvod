import Foundation

/// Finds personal records in training history.
///
/// **Records are derived, never stored.** They are a pure function of the logged
/// sets, so a saved copy is a cache that can disagree with the log it came from —
/// and a PR list that contradicts your own history is worse than no PR list. Editing
/// a mis-logged set correspondingly un-sets any record it wrongly earned, which is
/// the behaviour you want and the behaviour a stored table would get wrong.
///
/// Four kinds rather than one, because "personal record" is ambiguous and the
/// ambiguity hides progress: adding a rep at the same weight *is* progress even
/// though the weight did not move, and grinding out a heavier single while your
/// estimated max falls is getting worse at a flattering number.
public enum RecordDetector {
    /// Identity of a record slot. `repsAtWeight` is per weight — a rep record at
    /// 80 kg says nothing about one at 100 kg — so the weight is part of the key.
    private struct Key: Hashable {
        let exerciseID: String
        let kind: PRKind
        /// Weight in whole grams, and only for `repsAtWeight`. Integer so float
        /// noise cannot split one weight into two record slots.
        let weightGrams: Int

        init(exerciseID: String, kind: PRKind, weightKg: Double) {
            self.exerciseID = exerciseID
            self.kind = kind
            weightGrams = kind == .repsAtWeight ? RecordDetector.grams(weightKg) : 0
        }
    }

    /// Kilograms as whole grams, saturating instead of trapping.
    ///
    /// `Int(Double)` traps on non-finite input and on anything outside `Int`'s range.
    /// Record keys are built from `SetRecord.weightKg`, which decodes with no clamp,
    /// so a single absurd stored value would crash the app on launch — records are
    /// recomputed inside `recompute()` the moment history loads. Saturating is right
    /// here rather than refusing: the value is only a dictionary key, so collapsing
    /// two absurd weights into one bucket is harmless, while trapping is not.
    public static func grams(_ kg: Double) -> Int {
        let scaled = (kg * 1000).rounded()
        guard scaled.isFinite else { return 0 }
        guard scaled.magnitude < Double(Int.max) else {
            return scaled > 0 ? Int.max : Int.min
        }
        return Int(scaled)
    }

    // MARK: All-time bests

    /// Every all-time best in `sessions`.
    ///
    /// Sets that cannot establish a record are skipped by
    /// ``SetKind/eligibleForPR``: warmups obviously, but also drop sets, which are
    /// performed pre-fatigued so a "PR" there reflects the set before it rather than
    /// a genuine gain.
    public static func records(
        in sessions: [WorkoutSession],
        catalog: ExerciseCatalog,
        bodyweightKg: Double? = nil
    ) -> [PersonalRecord] {
        var best: [Key: PersonalRecord] = [:]

        // Chronological so that ties resolve to the *earliest* achievement: you set
        // that record the first time you did it, not the last time you matched it.
        for session in sessions.sorted(by: { $0.startedAt < $1.startedAt }) {
            for (entry, set) in eligibleSets(in: session) {
                guard let exercise = catalog.exercise(id: entry.exerciseID) else { continue }
                let weight = session.bodyweightKg ?? bodyweightKg

                for candidate in candidates(
                    for: set, exercise: exercise, session: session, bodyweightKg: weight
                ) {
                    let key = Key(
                        exerciseID: candidate.exerciseID,
                        kind: candidate.kind,
                        weightKg: candidate.weightKg
                    )
                    if let existing = best[key] {
                        if existing.isBeaten(by: candidate) { best[key] = candidate }
                    } else {
                        best[key] = candidate
                    }
                }
            }
        }

        return best.values.sorted {
            ($0.exerciseID, $0.kind.rawValue, $0.weightKg)
                < ($1.exerciseID, $1.kind.rawValue, $1.weightKg)
        }
    }

    /// All-time bests for one exercise.
    public static func records(
        forExercise exerciseID: String,
        in sessions: [WorkoutSession],
        catalog: ExerciseCatalog,
        bodyweightKg: Double? = nil
    ) -> [PersonalRecord] {
        records(in: sessions, catalog: catalog, bodyweightKg: bodyweightKg)
            .filter { $0.exerciseID == exerciseID }
    }

    // MARK: First times

    /// The exercises with at least one set that could set a record, in a session that
    /// started before `date` — other than `sessionID`, when given.
    ///
    /// A lift's first session sets every kind of record at once, because there is
    /// nothing before it to beat. They are still all-time bests and listed as such,
    /// but the places that celebrate records leave them out: a first workout that
    /// announces thirty personal records celebrates nothing.
    public static func exercisesWithHistory(
        in sessions: [WorkoutSession],
        before date: Date,
        excluding sessionID: UUID? = nil
    ) -> Set<String> {
        var done = Set<String>()
        for session in sessions where session.id != sessionID && session.startedAt < date {
            for (entry, _) in eligibleSets(in: session) {
                done.insert(entry.exerciseID)
            }
        }
        return done
    }

    // MARK: New records

    /// Records that `session` sets, measured against everything logged before it.
    ///
    /// "Before it" is by date, not by position in the array, and `session` is
    /// excluded from its own baseline by id — otherwise every set would be compared
    /// against itself and nothing would ever be a record.
    ///
    /// Matching a record is not beating it: ``PersonalRecord/isBeaten(by:)`` requires
    /// strictly greater, so equalling your best does not report a PR.
    public static func newRecords(
        in session: WorkoutSession,
        history: [WorkoutSession],
        catalog: ExerciseCatalog,
        bodyweightKg: Double? = nil
    ) -> [PersonalRecord] {
        let priorSessions = history.filter {
            $0.id != session.id && $0.startedAt < session.startedAt
        }
        let previous = records(
            in: priorSessions, catalog: catalog, bodyweightKg: bodyweightKg
        )

        var baseline: [Key: PersonalRecord] = [:]
        for record in previous {
            baseline[
                Key(exerciseID: record.exerciseID, kind: record.kind, weightKg: record.weightKg)
            ] = record
        }

        // Only the best of each slot within this session is reported: logging three
        // progressively heavier sets should say "heaviest weight: 105 kg" once, not
        // announce a PR three times.
        var achieved: [Key: PersonalRecord] = [:]

        for (entry, set) in eligibleSets(in: session) {
            guard let exercise = catalog.exercise(id: entry.exerciseID) else { continue }
            let weight = session.bodyweightKg ?? bodyweightKg

            for candidate in candidates(
                for: set, exercise: exercise, session: session, bodyweightKg: weight
            ) {
                let key = Key(
                    exerciseID: candidate.exerciseID,
                    kind: candidate.kind,
                    weightKg: candidate.weightKg
                )

                // Must beat what came before…
                if let existing = baseline[key], !existing.isBeaten(by: candidate) { continue }
                // …and be the best of its slot in this session.
                if let alreadyToday = achieved[key], !alreadyToday.isBeaten(by: candidate) {
                    continue
                }
                achieved[key] = candidate
            }
        }

        return achieved.values.sorted { $0.value > $1.value }
    }

    /// Whether this session set any records at all. Cheaper to read at a call site
    /// than counting the array.
    public static func hasNewRecords(
        in session: WorkoutSession,
        history: [WorkoutSession],
        catalog: ExerciseCatalog,
        bodyweightKg: Double? = nil
    ) -> Bool {
        !newRecords(
            in: session, history: history, catalog: catalog, bodyweightKg: bodyweightKg
        ).isEmpty
    }

    /// The sessions that beat a record on a lift you had done before: the ones the
    /// finish screen celebrates. One pass in date order, so it stays cheap over a long
    /// log, and each session is measured only against the sessions before it.
    public static func sessionsWithCelebratedRecords(
        in sessions: [WorkoutSession],
        catalog: ExerciseCatalog,
        bodyweightKg: Double? = nil
    ) -> Set<UUID> {
        var best: [Key: PersonalRecord] = [:]
        var done = Set<String>()
        var found = Set<UUID>()

        for session in sessions.sorted(by: { $0.startedAt < $1.startedAt }) {
            let weight = session.bodyweightKg ?? bodyweightKg
            var achieved: [(key: Key, record: PersonalRecord)] = []
            for (entry, set) in eligibleSets(in: session) {
                guard let exercise = catalog.exercise(id: entry.exerciseID) else { continue }
                for candidate in candidates(
                    for: set, exercise: exercise, session: session, bodyweightKg: weight
                ) {
                    let key = Key(
                        exerciseID: candidate.exerciseID,
                        kind: candidate.kind,
                        weightKg: candidate.weightKg
                    )
                    achieved.append((key, candidate))
                    guard done.contains(entry.exerciseID) else { continue }
                    if let existing = best[key], !existing.isBeaten(by: candidate) { continue }
                    found.insert(session.id)
                }
            }
            // Only now, so a set is never measured against others from its own session.
            for (key, candidate) in achieved {
                if let existing = best[key], !existing.isBeaten(by: candidate) { continue }
                best[key] = candidate
            }
            for (entry, _) in eligibleSets(in: session) {
                done.insert(entry.exerciseID)
            }
        }
        return found
    }

    // MARK: Candidates

    private static func eligibleSets(
        in session: WorkoutSession
    ) -> [(entry: ExerciseEntry, set: SetRecord)] {
        session.entries.flatMap { entry in
            entry.sets
                .filter { $0.isCompleted && $0.kind.eligibleForPR && $0.reps > 0 }
                .map { (entry: entry, set: $0) }
        }
    }

    /// Every record one set could establish.
    ///
    /// Weight-based kinds use the **logged** `weightKg` rather than the interpreted
    /// total load, deliberately: a record is something you recognise and repeat, and
    /// "30 kg dumbbells" or "+40 kg pull-up" is what you would say out loud. The
    /// comparison stays consistent because the same convention applies to every
    /// entry for that exercise. The estimated-1RM kind is the exception — it goes
    /// through ``OneRepMax``, which interprets per-hand and bodyweight load properly,
    /// because a strength *estimate* has to be comparable across exercises.
    private static func candidates(
        for set: SetRecord,
        exercise: Exercise,
        session: WorkoutSession,
        bodyweightKg: Double?
    ) -> [PersonalRecord] {
        let achievedAt = set.completedAt ?? session.endedAt ?? session.startedAt
        var found: [PersonalRecord] = []

        func record(_ kind: PRKind, value: Double, weightKg: Double) {
            guard value.isFinite, value > 0 else { return }
            found.append(
                PersonalRecord(
                    exerciseID: exercise.id,
                    kind: kind,
                    value: value,
                    reps: set.reps,
                    weightKg: weightKg,
                    achievedAt: achievedAt,
                    sessionID: session.id
                )
            )
        }

        let tracksWeight = exercise.loadStyle.tracksWeight
        let logged = set.weightKg

        if tracksWeight, logged > 0 {
            record(.heaviestWeight, value: logged, weightKg: logged)
            record(.setVolume, value: Double(set.reps) * logged, weightKg: logged)
        }

        // Rep records apply to loaded *and* unloaded work: "most push-ups" is a
        // record at bodyweight, and slotting it at weight 0 needs no special case.
        record(.repsAtWeight, value: Double(set.reps), weightKg: max(0, logged))

        if let estimate = OneRepMax.estimate(
            set: set, exercise: exercise, bodyweightKg: bodyweightKg
        ) {
            record(.estimatedOneRepMax, value: estimate.valueKg, weightKg: logged)
        }

        return found
    }
}

extension PersonalRecord {
    /// Stable identity for a record *slot*, for use as a SwiftUI list key.
    ///
    /// Needed because records are recomputed rather than stored, so `id` is a fresh
    /// `UUID` on every pass and would make every row look new to a diffing list.
    public var slotID: String {
        let grams = kind == .repsAtWeight ? RecordDetector.grams(weightKg) : 0
        return "\(exerciseID)|\(kind.rawValue)|\(grams)"
    }

    /// The record formatted for display, in the user's units.
    public func formattedValue(in units: UnitSystem) -> String {
        switch kind {
        case .heaviestWeight, .estimatedOneRepMax:
            Mass.formatted(value, in: units)
        case .repsAtWeight:
            value == 1 ? "1 rep" : "\(Int(value.rounded())) reps"
        case .setVolume:
            Mass.formatted(value, in: units)
        }
    }

    /// Context that makes the value mean something, e.g. `"at 80 kg"`.
    public func formattedContext(in units: UnitSystem) -> String? {
        switch kind {
        case .repsAtWeight:
            weightKg > 0 ? "at \(Mass.formatted(weightKg, in: units))" : "bodyweight"
        case .setVolume:
            "\(reps) × \(Mass.formatted(weightKg, in: units))"
        case .estimatedOneRepMax:
            "from \(reps) × \(Mass.formatted(weightKg, in: units))"
        case .heaviestWeight:
            reps == 1 ? "single" : "for \(reps) reps"
        }
    }
}
