import Foundation

/// One exercise the generator chose, with the prescription and the reasoning.
public struct WorkoutPick: Sendable, Identifiable {
    public var id: String { exercise.id }
    public let exercise: Exercise
    public let prescription: Prescription
    public let score: CandidateScore
    public let estimatedMinutes: Double
}

/// A generated session.
public struct GeneratedWorkout: Sendable {
    public let generatedAt: Date
    public let picks: [WorkoutPick]
    public let estimatedMinutes: Double
    public let budgetMinutes: Int

    /// Muscles still short of their weekly minimum that would not fit in the budget.
    ///
    /// Reported rather than dropped in silence. A generator that quietly omits work
    /// reads as "you are covered" when you are not, and the honest version — "your
    /// calves are still 5 sets short, there was no room" — is what lets you decide
    /// whether to train longer.
    public let unmetDeficits: [(muscle: Muscle, setsShort: Double)]

    /// Anything the user should know about how this was built.
    public let notes: [String]

    /// What the session was asked to concentrate on. `.auto` when nothing was.
    public let focus: WorkoutFocus

    public var isEmpty: Bool { picks.isEmpty }

    /// The session's name: the focus when one was chosen ("Push", "Chest"),
    /// otherwise worked out from what the picks train.
    public var title: String {
        focus == .auto ? Self.title(for: picks) : focus.displayName
    }

    /// Turn the plan into a loggable session: prescribed sets, none completed.
    ///
    /// The same `WorkoutSession` type as history, per `SetRecord`'s contract — a
    /// generated workout is sets with `isCompleted == false` holding the prescribed
    /// values, and logging fills in what happened.
    public func session(bodyweightKg: Double? = nil, title: String = "") -> WorkoutSession {
        WorkoutSession(
            startedAt: generatedAt,
            title: title.isEmpty ? self.title : title,
            entries: picks.enumerated().map { index, pick in
                ExerciseEntry(
                    exerciseID: pick.exercise.id,
                    order: index,
                    sets: (0..<pick.prescription.sets).map { _ in
                        SetRecord(
                            kind: .working,
                            reps: pick.prescription.reps,
                            weightKg: pick.prescription.weightKg ?? 0,
                            isCompleted: false
                        )
                    },
                    targetRestSeconds: pick.prescription.restSeconds
                )
            },
            bodyweightKg: bodyweightKg,
            origin: .generated
        )
    }

    /// A name from what the session actually trains, rather than "Workout".
    ///
    /// Counts **primary** muscles only. Counting every region an exercise touches
    /// named a session of deadlifts, squats and presses "Arms & Shoulders", because
    /// triceps and front delts appear as secondaries in nearly every push and pull —
    /// so the two regions the session barely trained outvoted the ones it was built on.
    public static func title(for picks: [WorkoutPick]) -> String {
        let regions = picks
            .flatMap { $0.exercise.primaryMuscles.map(\.region) }
            .reduce(into: [BodyRegion: Int]()) { counts, region in
                counts[region, default: 0] += 1
            }
            .sorted { ($0.value, $0.key.rawValue) > ($1.value, $1.key.rawValue) }
            .prefix(2)
            .map(\.key.displayName)

        return regions.isEmpty ? "Workout" : regions.joined(separator: " & ")
    }
}

/// Builds a session from what you have recovered from and what you owe.
///
/// **Greedy selection with the state updated after every pick.** Score every legal
/// candidate, take the best, then decrement the volume owed to the muscles it trains
/// and record its movement pattern — so the next pick is scored against a world where
/// the first one already happened. Scoring once and taking the top five would hand you
/// five exercises for the same lagging muscle, which is the failure mode that makes
/// naive generators useless.
///
/// This is the same reasoning as `PlateMath`: a single greedy pass over a static score
/// strands itself, and the fix is to let earlier decisions change later ones.
public enum WorkoutGenerator {
    /// Most exercises in one session, regardless of budget. Past this a session stops
    /// being a workout and becomes a list.
    public static let maximumExercises = 8
    /// Fewest exercises worth calling a session, when the budget allows.
    public static let minimumExercises = 3

    /// Fraction of the time budget that may be exceeded by the final pick.
    ///
    /// A pick is accepted if it fits, and the loop stops when nothing does. Without
    /// a little slack a 61-minute plan against a 60-minute budget would drop a whole
    /// exercise for one minute.
    public static let budgetTolerance = 0.08

    /// A small tie-break preference from the optional on-device assistant. It can
    /// help choose among otherwise suitable exercises, but cannot rewrite a
    /// prescription or bypass any of the generator's constraints.
    private static let localAIPreferenceBonus = 0.08

    /// How many logged workouts it takes to settle into a set of lifts.
    ///
    /// Until then a lift you have never done scores lower on novelty, so plans come
    /// back to lifts you have done. See ``neverDoneNovelty(loggedWorkouts:)``.
    public static let settlingInWorkouts = 8

    /// Novelty for a lift never done, given how many workouts are logged: nothing at
    /// first, rising to neutral — 0.5, the same as a lift done a week ago — at
    /// ``settlingInWorkouts``.
    ///
    /// With a never-done lift always neutral, a new person's plans kept reaching for
    /// lifts they had never done, because anything done a few days earlier scores
    /// below neutral. Their first fortnight was mostly "First time": a new lift to
    /// learn and a weight to guess, over and over, and nothing repeated often enough
    /// to progress on. Early on the point is a small set of lifts done again and
    /// again; variety can wait until there is something to vary from.
    public static func neverDoneNovelty(loggedWorkouts: Int) -> Double {
        let settled = min(max(Double(loggedWorkouts), 0) / Double(settlingInWorkouts), 1)
        return 0.5 * settled
    }

    /// Workouts logged before `date`, counting no further than ``settlingInWorkouts``.
    static func loggedWorkouts(in history: [WorkoutSession], before date: Date) -> Int {
        var count = 0
        for session in history where session.startedAt < date && !session.completedSets.isEmpty {
            count += 1
            if count >= settlingInWorkouts { break }
        }
        return count
    }

    /// Most direct sets one muscle gets in a single focused session.
    ///
    /// Only applies when a focus narrows the pool. An unfocused session spreads
    /// itself across the body on its own, but an arms day has nothing else to spend
    /// the budget on, and without a ceiling a long one hands you twenty sets of
    /// curls. Around ten hard sets per muscle per session is where extra sets mostly
    /// buy fatigue rather than growth, so the generator stops there and says so.
    public static let focusedSessionSetCap = 10.0

    /// Full-body balance: a strong pull toward a half of the body not yet trained
    /// this session, and a light one toward the half that is behind.
    private static let fullBodyMissingHalfBonus = 0.3
    private static let fullBodyTrailingHalfBonus = 0.1

    /// The shortfall, in sets below a muscle's weekly minimum, at which its claim on
    /// an exercise's score stops growing. Ten sets short is a badly neglected muscle;
    /// past that the volume axis saturates rather than running away.
    public static let deficitSaturationSets = 10.0
    /// The same ceiling for a muscle you asked to prioritise. Lower, so the same
    /// shortfall reads as more urgent.
    public static let priorityDeficitSaturationSets = 6.0
    /// How much more a priority muscle's shortfall counts toward an exercise's score.
    public static let priorityDeficitMultiplier = 2.0
    /// A priority's pull once it has reached its weekly minimum, per effective set,
    /// easing to nothing at MAV.
    ///
    /// Half a saturated shortfall: once a session has covered its share of every
    /// minimum, a priority that has just reached its own pulls like an ordinary muscle
    /// five sets under its minimum. Before that it pulls at half this
    /// (``priorityTargetWeightBeforeMinimums``).
    public static let priorityTargetWeight = 0.5

    /// A priority's pull above its minimum while the session is still covering its
    /// share of other muscles' minimums: half of ``priorityTargetWeight``.
    ///
    /// On Auto a session rarely covers every muscle's share — twenty-one muscles, at
    /// most eight exercises — so a priority kept out until then almost never got its
    /// extra work, and priority went back to meaning nothing for anyone who trains
    /// regularly. At half strength it competes: it loses to any muscle more than 2.5
    /// sets under its minimum that is still owed part of today's share, so it mostly
    /// takes time from muscles close to their minimum — the way specialising in one
    /// muscle does. A muscle whose share is done for today has no pull until the time
    /// left, where a priority competes like a muscle five sets short, so there it can
    /// cost another muscle a whole exercise.
    public static let priorityTargetWeightBeforeMinimums = priorityTargetWeight / 2

    /// Most sessions a week each muscle's minimum is spread across.
    ///
    /// Training a muscle two or three times a week beats burying it once, which is
    /// what paying off the whole weekly shortfall in one session did: a muscle got its
    /// week's work in one go and was then covered for seven days. Past three a week,
    /// the per-session dose gets too small to be worth the setup.
    public static let maximumSpread = 3

    /// How much of a muscle's weekly shortfall one session should cover before the
    /// generator moves on to other muscles.
    ///
    /// The weekly target — the minimum, or MAV for a priority — divided by how many
    /// sessions it is spread across — `daysPerWeek`, up to ``maximumSpread`` — in whole
    /// sets, at least one, and never more than is actually owed. Once a session has
    /// covered every share it can reach, it goes back for more of the week's target
    /// with whatever time is left.
    public static func sessionShare(
        deficit: Double, weeklyTarget: Double, daysPerWeek: Int
    ) -> Double {
        guard deficit.isFinite, deficit > 0 else { return 0 }
        let spread = min(max(daysPerWeek, 1), maximumSpread)
        guard spread > 1, weeklyTarget.isFinite, weeklyTarget > 0 else { return deficit }
        let dose = max(1, (weeklyTarget / Double(spread)).rounded())
        return min(deficit, dose)
    }

    /// Each muscle's shortfall against its weekly target, and how much of that target
    /// sits above its minimum.
    ///
    /// The target is the minimum — MEV — for most muscles and MAV for a priority
    /// (``VolumeAccounting/targetSets(for:profile:)``): a priority is chased to its
    /// minimum first, like everything else, and then on up the productive band where
    /// an ordinary muscle stops. `band` is zero for everything but a priority, and is
    /// what splits a shortfall back into the part under the minimum and the part only
    /// a priority has, wherever the two are reported differently.
    public static func weeklyShortfalls(
        profile: UserProfile,
        weeklyVolume: [Muscle: Double]
    ) -> (owed: [Muscle: Double], band: [Muscle: Double]) {
        var owed: [Muscle: Double] = [:]
        var band: [Muscle: Double] = [:]
        for muscle in Muscle.allCases where !profile.excludedMuscles.contains(muscle) {
            let landmarks = VolumeLandmarks.landmarks(
                for: muscle, experience: profile.experience
            )
            let target = VolumeAccounting.targetSets(for: muscle, profile: profile)
            let sets = weeklyVolume[muscle] ?? 0
            owed[muscle] = sets.isFinite ? max(0, target - sets) : target
            band[muscle] = max(0, target - landmarks.mev)
        }
        return (owed, band)
    }

    /// How hard one muscle's shortfall pulls an exercise toward it, per effective set
    /// the exercise gives that muscle. Zero when nothing is owed.
    ///
    /// Under the weekly minimum the pull grows with the shortfall until it saturates,
    /// at ``deficitSaturationSets`` sets short — or ``priorityDeficitSaturationSets``
    /// for a priority, whose shortfall also counts ``priorityDeficitMultiplier`` times.
    /// A priority keeps a pull of its own above its minimum: `targetWeight` —
    /// ``priorityTargetWeight`` unless the session is still covering other muscles'
    /// minimums — while the whole band to MAV is still owed, easing to nothing at
    /// MAV. The two parts add, so the pull never drops as a priority crosses its
    /// minimum.
    public static func deficitPull(
        owed: Double,
        band: Double,
        isPriority: Bool,
        targetWeight: Double = priorityTargetWeight
    ) -> Double {
        guard owed.isFinite, owed > 0 else { return 0 }
        let band = isPriority && band.isFinite ? max(0, band) : 0
        let above = min(owed, band)
        let below = owed - above
        let saturation = isPriority ? priorityDeficitSaturationSets : deficitSaturationSets
        var pull = min(below / saturation, 1) * (isPriority ? priorityDeficitMultiplier : 1)
        if band > 0, targetWeight.isFinite {
            pull += (above / band) * max(0, targetWeight)
        }
        return pull
    }

    /// Today's share of each muscle's weekly target, and of its minimum.
    ///
    /// The two are the same for every muscle but a priority, whose target is MAV.
    /// Scoring works through today's share of every minimum before the time left (see
    /// ``scoringShortfalls(owed:band:targetShareLeft:minimumShareLeft:reachable:)``),
    /// and a priority's larger share of MAV caps how much of its way up there one
    /// session takes, so that is spread across the week too.
    public static func sessionShares(
        owed: [Muscle: Double],
        band: [Muscle: Double],
        profile: UserProfile
    ) -> (target: [Muscle: Double], minimum: [Muscle: Double]) {
        var target: [Muscle: Double] = [:]
        var minimum: [Muscle: Double] = [:]
        for (muscle, deficit) in owed {
            target[muscle] = sessionShare(
                deficit: deficit,
                weeklyTarget: VolumeAccounting.targetSets(for: muscle, profile: profile),
                daysPerWeek: profile.daysPerWeek
            )
            minimum[muscle] = sessionShare(
                deficit: max(0, deficit - (band[muscle] ?? 0)),
                weeklyTarget: VolumeLandmarks.landmarks(
                    for: muscle, experience: profile.experience
                ).mev,
                daysPerWeek: profile.daysPerWeek
            )
        }
        return (target, minimum)
    }

    /// What the next pick is scored against: the shortfalls that count, the band
    /// above a minimum that counts, and how hard each band pulls.
    ///
    /// Two steps. While any muscle in `reachable` still has today's share of its
    /// minimum outstanding, those muscles count with their shortfall under the
    /// minimum — urgency ranking by the whole week, a muscle dropping out once today
    /// has done its part — and a priority already at its weekly minimum keeps a pull
    /// at ``priorityTargetWeightBeforeMinimums`` while its share of MAV lasts. Once
    /// every such share is covered, the time left scores what the week still owes:
    /// more of the minimums, and each priority on up to MAV at full strength while its
    /// share of MAV lasts.
    public static func scoringShortfalls(
        owed: [Muscle: Double],
        band: [Muscle: Double],
        targetShareLeft: [Muscle: Double],
        minimumShareLeft: [Muscle: Double],
        reachable: Set<Muscle>
    ) -> (owed: [Muscle: Double], band: [Muscle: Double], bandWeight: [Muscle: Double]) {
        let minimumSharesOutstanding = reachable.contains { (minimumShareLeft[$0] ?? 0) > 0 }
        var scoringOwed: [Muscle: Double] = [:]
        var scoringBand: [Muscle: Double] = [:]
        var bandWeight: [Muscle: Double] = [:]
        for (muscle, short) in owed {
            let aboveMinimum = band[muscle] ?? 0
            let underMinimum = max(0, short - aboveMinimum)
            let targetShareOutstanding = (targetShareLeft[muscle] ?? 0) > 0
            if minimumSharesOutstanding {
                if (minimumShareLeft[muscle] ?? 0) > 0 {
                    scoringOwed[muscle] = underMinimum
                } else if aboveMinimum > 0, underMinimum == 0, targetShareOutstanding {
                    scoringOwed[muscle] = short
                    scoringBand[muscle] = aboveMinimum
                    bandWeight[muscle] = priorityTargetWeightBeforeMinimums
                }
            } else if aboveMinimum > 0, targetShareOutstanding {
                scoringOwed[muscle] = short
                scoringBand[muscle] = aboveMinimum
                bandWeight[muscle] = priorityTargetWeight
            } else {
                scoringOwed[muscle] = underMinimum
            }
        }
        return (scoringOwed, scoringBand, bandWeight)
    }

    /// The split days ``suggestedFocus(profile:history:catalog:recovery:asOf:)``
    /// chooses between, for how often you train: full body at up to three sessions a
    /// week, upper/lower at four, push/pull/legs at five or more. Each trains every
    /// muscle about twice a week at that frequency.
    public static func suggestableFoci(daysPerWeek: Int) -> [WorkoutFocus] {
        switch daysPerWeek {
        case ...3: [.fullBody]
        case 4: [.upper, .lower]
        default: [.push, .pull, .legs]
        }
    }

    // MARK: Generate

    public static func generate(
        profile: UserProfile,
        history: [WorkoutSession],
        catalog: ExerciseCatalog,
        recovery: RecoveryProfile = .default,
        asOf date: Date,
        focus: WorkoutFocus = .auto,
        aiPreferredExerciseIDs: Set<String> = []
    ) -> GeneratedWorkout {
        let readiness = profile.readiness(on: date)
        // A check-in is the user's answer and always wins. When there is no check-in,
        // use today's Health inference for both exercise selection and prescriptions.
        let healthReadiness = readiness == nil ? profile.healthReadiness(on: date) : nil
        let workingSetReduction = readiness?.workingSetReduction
            ?? healthReadiness?.workingSetReduction ?? 0
        let rirIncrease = readiness?.rirIncrease ?? healthReadiness?.rirIncrease ?? 0

        // A declared rest day is honoured outright, not scored around.
        //
        // The whole point of the setting is that you have decided, and a generator that
        // answered "here are eight exercises anyway" would be ignoring the one explicit
        // instruction it was given. Returned as an empty workout with the reason stated,
        // rather than as a failure.
        if readiness?.isRestDay == true {
            var restNotes = ["You marked today as a rest day."]
            if let report = readiness, let note = report.note,
               !note.isEmpty {
                restNotes.append(note)
            }
            return GeneratedWorkout(
                generatedAt: date, picks: [], estimatedMinutes: 0,
                budgetMinutes: profile.sessionMinutes,
                unmetDeficits: [], notes: restNotes, focus: focus
            )
        }

        let fatigue = FatigueModel.state(
            at: date, sessions: history, catalog: catalog, recovery: recovery,
            // The self-report feeds selection: say you feel wrecked and every muscle
            // reads as more fatigued, so the freshness axis steers toward lighter,
            // less taxing work rather than the app insisting you are fine.
            selfReportedMultiplier: profile.fatigueMultiplier(on: date),
            recentTraining: profile.recentTraining,
            outsideWorkouts: profile.outsideWorkouts(given: history)
        )
        let weeklyVolume = VolumeAccounting.trailingWeek(
            sessions: history, catalog: catalog, endingAt: date
        )

        // Volume still owed per muscle against its weekly target, mutated as picks are
        // made. `band` does not change: it is how much of each target is above the
        // minimum, which only a priority has.
        let shortfalls = weeklyShortfalls(profile: profile, weeklyVolume: weeklyVolume)
        var owed = shortfalls.owed
        let band = shortfalls.band

        // This session's share of each shortfall, mutated as picks are made. `owed`
        // stays the whole week's shortfall — it is what the notes report — while the
        // shares decide when a muscle has had enough for today: `minimumShareLeft` of
        // its minimum, and `shareLeft` of its target, which differ only for a priority.
        let shares = sessionShares(owed: owed, band: band, profile: profile)
        var shareLeft = shares.target
        var minimumShareLeft = shares.minimum
        // The muscles today's candidates can train at all, for deciding when every
        // reachable share has been covered.
        let shareMuscles = focus.muscles ?? Set(owed.keys)

        // Pattern usage over the trailing week, mutated as picks are made.
        var axisCounts = axisUsage(in: history, catalog: catalog, endingAt: date)

        let permitted = catalog.exercises.filter {
            $0.supportsRepLogging && profile.permits($0, on: date)
        }
        let candidates = permitted.filter { focus.includes($0) }
        var notes: [String] = []

        if focus != .auto {
            notes.append("Focus: \(focus.displayName) — \(focus.summary.lowercased()).")
        }

        if candidates.isEmpty {
            notes.append(
                permitted.isEmpty || !focus.narrowsSelection
                    ? "No exercises match your equipment, exclusions, and experience level."
                    : "No \(focus.displayName.lowercased()) exercises match your equipment, "
                        + "exclusions, and experience level. Try another focus, or Auto."
            )
            return GeneratedWorkout(
                generatedAt: date, picks: [], estimatedMinutes: 0,
                budgetMinutes: profile.sessionMinutes,
                unmetDeficits: sortedDeficits(owed, band: band, within: focus), notes: notes,
                focus: focus
            )
        }

        let budgetSeconds = Double(profile.sessionMinutes) * 60
        let allowance = budgetSeconds * (1 + budgetTolerance)

        var picks: [WorkoutPick] = []
        var usedSeconds: Double = 0
        var chosen = Set<String>()
        var chosenPatterns: [MovementPattern: Int] = [:]
        // Direct sets per primary muscle this session, for the focused-session cap.
        var sessionPrimarySets: [Muscle: Double] = [:]
        // Picks per half of the body, for full-body balance.
        var upperPicks = 0
        var lowerPicks = 0
        // True when the loop ended because nothing eligible was left, rather than
        // because nothing left would fit in the time.
        var ranOutOfCandidates = false

        while picks.count < maximumExercises {
            var best: (pick: WorkoutPick, seconds: Double, selectionScore: Double)?
            var skippedForTime = false

            // Today's share of every minimum first, with a priority at its minimum
            // already pulling at half strength toward MAV; then the time left, with
            // priorities at full strength. See `scoringShortfalls`.
            let scoring = scoringShortfalls(
                owed: owed,
                band: band,
                targetShareLeft: shareLeft,
                minimumShareLeft: minimumShareLeft,
                reachable: shareMuscles
            )

            // Full body is a promise, so once the session has started, a half of the
            // body with nothing in it yet takes the next pick outright whenever
            // anything from it fits. A score bonus alone cannot keep that promise:
            // the day after a heavy leg session, fresh and owed upper-body work
            // outscores tired, paid-off legs by more than any sensible bonus.
            let needsUpper = focus == .fullBody && !picks.isEmpty && upperPicks == 0
            let needsLower = focus == .fullBody && !picks.isEmpty && lowerPicks == 0
            var bestFillingHalf: (pick: WorkoutPick, seconds: Double, selectionScore: Double)?

            for exercise in candidates where !chosen.contains(exercise.id) {
                let score = score(
                    exercise,
                    owed: scoring.owed,
                    band: scoring.band,
                    bandWeight: scoring.bandWeight,
                    fatigue: fatigue,
                    axisCounts: axisCounts,
                    chosenPatterns: chosenPatterns,
                    history: history,
                    profile: profile,
                    asOf: date
                )

                let basePrescription = ProgressionEngine.prescribe(
                    exercise: exercise, history: history, profile: profile,
                    catalog: catalog, recovery: recovery, asOf: date
                )
                let prescription = readinessAdjusted(
                    basePrescription,
                    workingSetReduction: workingSetReduction,
                    rirIncrease: rirIncrease
                )

                // A narrow focus has nowhere else to spend the budget, so stop a
                // muscle at the per-session ceiling instead of stacking more of it.
                if focus.narrowsSelection,
                   exercise.primaryMuscles.contains(where: {
                       (sessionPrimarySets[$0] ?? 0) + Double(prescription.sets)
                           > focusedSessionSetCap
                   })
                {
                    continue
                }

                let seconds = TimeBudget.seconds(for: prescription, exercise: exercise)

                // Must fit, unless nothing has been picked yet — one exercise that
                // overruns beats handing back an empty session.
                let fits = usedSeconds + seconds <= allowance
                guard fits || picks.isEmpty else {
                    skippedForTime = true
                    continue
                }

                let candidate = WorkoutPick(
                    exercise: exercise,
                    prescription: prescription,
                    score: score,
                    estimatedMinutes: seconds / 60
                )

                let selectionScore = score.total
                    + (aiPreferredExerciseIDs.contains(exercise.id)
                        ? localAIPreferenceBonus : 0)
                    + (focus == .fullBody
                        ? fullBodyBalanceBonus(
                            for: exercise, upperPicks: upperPicks, lowerPicks: lowerPicks
                        )
                        : 0)

                if best == nil || selectionScore > best!.selectionScore {
                    best = (pick: candidate, seconds: seconds, selectionScore: selectionScore)
                }

                if needsUpper || needsLower {
                    let isUpper = WorkoutFocus.isUpperBody(exercise)
                    let isLower = WorkoutFocus.isLowerBody(exercise)
                    let fillsHalf = (needsUpper && isUpper && !isLower)
                        || (needsLower && isLower && !isUpper)
                    if fillsHalf,
                       bestFillingHalf == nil || selectionScore > bestFillingHalf!.selectionScore
                    {
                        bestFillingHalf = (
                            pick: candidate, seconds: seconds, selectionScore: selectionScore
                        )
                    }
                }
            }

            guard let winner = bestFillingHalf ?? best else {
                ranOutOfCandidates = !skippedForTime
                break
            }

            picks.append(winner.pick)
            chosen.insert(winner.pick.exercise.id)
            usedSeconds += winner.seconds

            // Update the world so the next pick sees this one as done.
            let credited = Double(winner.pick.prescription.sets)
            for contribution in winner.pick.exercise.contributions
                where contribution.role != .stabiliser
            {
                let credit = winner.pick.exercise.setCredit(for: contribution.muscle) * credited
                owed[contribution.muscle] = max(0, (owed[contribution.muscle] ?? 0) - credit)
                shareLeft[contribution.muscle] = max(
                    0, (shareLeft[contribution.muscle] ?? 0) - credit
                )
                minimumShareLeft[contribution.muscle] = max(
                    0, (minimumShareLeft[contribution.muscle] ?? 0) - credit
                )
            }
            axisCounts[winner.pick.exercise.pattern.axis, default: 0] += credited
            chosenPatterns[winner.pick.exercise.pattern, default: 0] += 1
            for muscle in winner.pick.exercise.primaryMuscles {
                sessionPrimarySets[muscle, default: 0] += credited
            }
            let isUpper = WorkoutFocus.isUpperBody(winner.pick.exercise)
            let isLower = WorkoutFocus.isLowerBody(winner.pick.exercise)
            if isUpper, !isLower { upperPicks += 1 }
            if isLower, !isUpper { lowerPicks += 1 }

            // Stop once the budget is genuinely full.
            if usedSeconds >= budgetSeconds { break }
        }

        let focusExhausted = focus.narrowsSelection && ranOutOfCandidates
        if picks.count < minimumExercises, !picks.isEmpty, !focusExhausted {
            notes.append(
                "Only \(picks.count) exercise\(picks.count == 1 ? "" : "s") fit in "
                    + "\(profile.sessionMinutes) minutes. A longer session would cover more."
            )
        }
        if focusExhausted, !picks.isEmpty, usedSeconds < budgetSeconds {
            notes.append(
                "Stopped at \(picks.count) exercise\(picks.count == 1 ? "" : "s"): more "
                    + "\(focus.displayName.lowercased()) work would only stack sets onto "
                    + "muscles that already have plenty today."
            )
        }
        if picks.count == maximumExercises {
            notes.append(
                "Capped at \(maximumExercises) exercises to keep the session "
                    + "manageable."
            )
        }

        if let report = readiness, report.workingSetReduction > 0 {
            let count = report.workingSetReduction
            let reserve = report.rirIncrease > 0
                ? ", and leaves \(Int(report.rirIncrease)) more rep in reserve on every set."
                : "."
            notes.append(
                "You reported feeling \(report.displayName.lowercased()), so today's plan "
                    + "removes up to \(count) working set\(count == 1 ? "" : "s") per "
                    + "exercise, keeping at least one" + reserve
            )
        }

        if let report = readiness, !report.isNeutral {
            notes.append(
                "You reported feeling \(report.displayName.lowercased()), so this session "
                    + (report.fatigueMultiplier > 1
                        ? "is built around what is freshest."
                        : "leans into how recovered you are.")
            )
        }

        if let healthReadiness, healthReadiness.workingSetReduction > 0 {
            let reasons = healthReadiness.reasons.joined(separator: ", ")
            let sets = healthReadiness.workingSetReduction
            notes.append(
                "Apple Health suggests a \(healthReadiness.displayName.lowercased()) day "
                    + "from \(reasons). Today's plan removes up to \(sets) working "
                    + "set\(sets == 1 ? "" : "s") per lift and leaves one more rep in reserve."
            )
        }

        if picks.contains(where: { aiPreferredExerciseIDs.contains($0.exercise.id) }) {
            notes.append(
                "On-device AI lightly influenced exercise selection; the workout engine "
                    + "still controls eligibility, recovery, time, and prescriptions."
            )
        }

        let remaining = sortedDeficits(owed, band: band, within: focus)
        if !remaining.isEmpty {
            let worst = remaining.prefix(3)
                .map { "\($0.muscle.displayName) (\($0.setsShort.rounded(.up).formatted(.number.precision(.fractionLength(0)))) short)" }
                .joined(separator: ", ")
            notes.append("Still under the weekly minimum after this session: \(worst).")
        }

        // Priorities past their minimum but short of MAV, so it is visible that the
        // setting is still doing something. One under its minimum is in the note above.
        let priorityGaps = sortedPriorityGaps(owed, band: band, within: focus)
        if !priorityGaps.isEmpty {
            let gaps = priorityGaps.prefix(3)
                .map { "\($0.muscle.displayName) (\($0.setsShort.rounded(.up).formatted(.number.precision(.fractionLength(0)))) to go)" }
                .joined(separator: ", ")
            notes.append("Priorities still short of MAV after this session: \(gaps).")
        }

        return GeneratedWorkout(
            generatedAt: date,
            picks: picks,
            estimatedMinutes: usedSeconds / 60,
            budgetMinutes: profile.sessionMinutes,
            unmetDeficits: remaining,
            notes: notes,
            focus: focus
        )
    }

    /// A compact shortlist of strong, profile-permitted alternatives for the
    /// optional on-device assistant. Candidates use the same recovery, weekly-volume,
    /// and push/pull scoring inputs as the normal generator.
    public static func personalizationCandidates(
        profile: UserProfile,
        history: [WorkoutSession],
        catalog: ExerciseCatalog,
        recovery: RecoveryProfile = .default,
        asOf date: Date,
        focus: WorkoutFocus = .auto,
        excluding exerciseIDs: Set<String> = [],
        limit: Int = 32
    ) -> [Exercise] {
        guard profile.readiness(on: date)?.isRestDay != true else { return [] }

        let fatigue = FatigueModel.state(
            at: date,
            sessions: history,
            catalog: catalog,
            recovery: recovery,
            selfReportedMultiplier: profile.fatigueMultiplier(on: date),
            recentTraining: profile.recentTraining,
            outsideWorkouts: profile.outsideWorkouts(given: history)
        )
        let weeklyVolume = VolumeAccounting.trailingWeek(
            sessions: history, catalog: catalog, endingAt: date
        )

        // Scored exactly as the generator scores its first pick, so the shortlist
        // wants what the plan wants.
        let shortfalls = weeklyShortfalls(profile: profile, weeklyVolume: weeklyVolume)
        let shares = sessionShares(owed: shortfalls.owed, band: shortfalls.band, profile: profile)
        let scoring = scoringShortfalls(
            owed: shortfalls.owed,
            band: shortfalls.band,
            targetShareLeft: shares.target,
            minimumShareLeft: shares.minimum,
            reachable: focus.muscles ?? Set(shortfalls.owed.keys)
        )

        let axisCounts = axisUsage(in: history, catalog: catalog, endingAt: date)
        let candidates = catalog.exercises.filter {
            $0.supportsRepLogging && profile.permits($0, on: date) && focus.includes($0)
                && !exerciseIDs.contains($0.id)
        }

        let scored = candidates.map { exercise in
            (
                exercise: exercise,
                score: score(
                    exercise,
                    owed: scoring.owed,
                    band: scoring.band,
                    bandWeight: scoring.bandWeight,
                    fatigue: fatigue,
                    axisCounts: axisCounts,
                    chosenPatterns: [:],
                    history: history,
                    profile: profile,
                    asOf: date
                )
            )
        }

        return scored
            .sorted {
                if $0.score.total == $1.score.total {
                    return $0.exercise.id < $1.exercise.id
                }
                return $0.score.total > $1.score.total
            }
            .prefix(min(max(limit, 0), 32))
            .map(\.exercise)
    }

    // MARK: Focus suggestion

    /// Which split day to train, for someone who has not picked one.
    ///
    /// Chooses among the days that fit how often you train —
    /// ``suggestableFoci(daysPerWeek:)`` — scoring each by how recovered its muscles
    /// are *times* how much of their weekly minimum is still owed, averaged over the
    /// focus's muscles. That makes the answer rotate on its own: yesterday's pull day
    /// leaves back and biceps tired and partly paid off, which hands today to push or
    /// legs.
    ///
    /// Owed volume is measured as a fraction of each muscle's minimum rather than in
    /// sets, and the score is an average rather than a sum — otherwise the focus
    /// with the most or the largest muscles would win on size alone. Returns `nil` on
    /// a declared rest day, or when nothing is meaningfully owed or recovered.
    public static func suggestedFocus(
        profile: UserProfile,
        history: [WorkoutSession],
        catalog: ExerciseCatalog,
        recovery: RecoveryProfile = .default,
        asOf date: Date
    ) -> FocusSuggestion? {
        guard profile.readiness(on: date)?.isRestDay != true else { return nil }

        let fatigue = FatigueModel.state(
            at: date,
            sessions: history,
            catalog: catalog,
            recovery: recovery,
            selfReportedMultiplier: profile.fatigueMultiplier(on: date),
            recentTraining: profile.recentTraining,
            outsideWorkouts: profile.outsideWorkouts(given: history)
        )
        let weeklyVolume = VolumeAccounting.trailingWeek(
            sessions: history, catalog: catalog, endingAt: date
        )

        var best: (
            focus: WorkoutFocus, score: Double,
            muscle: Muscle, short: Double, readiness: Double
        )?

        for focus in suggestableFoci(daysPerWeek: profile.daysPerWeek) {
            // Full Body has no muscle list of its own: it is every muscle.
            let muscles = (focus.muscles ?? Set(Muscle.allCases))
                .subtracting(profile.excludedMuscles)
            guard !muscles.isEmpty else { continue }

            var total = 0.0
            var lead: (muscle: Muscle, value: Double, short: Double, readiness: Double)?
            // Display order, so ties resolve the same way every time.
            for muscle in Muscle.displayOrdered where muscles.contains(muscle) {
                let landmarks = VolumeLandmarks.landmarks(
                    for: muscle, experience: profile.experience
                )
                let short = landmarks.deficit(sets: weeklyVolume[muscle] ?? 0)
                let owedFraction = landmarks.mev > 0 ? min(short / landmarks.mev, 1) : 0
                let readiness = fatigue.readiness(for: muscle)
                let value = readiness * owedFraction
                total += value
                if value > (lead?.value ?? 0) {
                    lead = (muscle: muscle, value: value, short: short, readiness: readiness)
                }
            }

            let score = total / Double(muscles.count)
            if let lead, score > (best?.score ?? 0) {
                best = (
                    focus: focus, score: score,
                    muscle: lead.muscle, short: lead.short, readiness: lead.readiness
                )
            }
        }

        guard let winner = best, winner.score >= 0.05 else { return nil }

        let percent = Int((winner.readiness * 100).rounded())
        let sets = winner.short.rounded(.up).formatted(.number.precision(.fractionLength(0)))
        let lead = "\(winner.muscle.displayName) is \(percent)% recovered and "
            + "\(sets) sets under this week's minimum."
        guard winner.focus == .fullBody else {
            return FocusSuggestion(focus: winner.focus, reason: lead)
        }
        let days = profile.daysPerWeek
        return FocusSuggestion(
            focus: .fullBody,
            reason: "At \(days) session\(days == 1 ? "" : "s") a week, a full-body session "
                + "keeps every muscle in the rotation. " + lead
        )
    }

    /// Apply the explicit low-readiness volume adjustment after progression has
    /// chosen its normal prescription. At least one set remains so a report changes
    /// the plan without silently dropping an exercise.
    private static func readinessAdjusted(
        _ prescription: Prescription,
        workingSetReduction: Int,
        rirIncrease: Double
    ) -> Prescription {
        guard workingSetReduction > 0 || rirIncrease > 0 else {
            return prescription
        }
        let sets = max(1, prescription.sets - workingSetReduction)
        let targetRIR = prescription.targetRIR + rirIncrease
        guard sets != prescription.sets || targetRIR != prescription.targetRIR else {
            return prescription
        }

        return Prescription(
            exerciseID: prescription.exerciseID,
            sets: sets,
            reps: prescription.reps,
            repRange: prescription.repRange,
            weightKg: prescription.weightKg,
            targetRIR: targetRIR,
            restSeconds: prescription.restSeconds,
            reason: prescription.reason,
            changeFromLastKg: prescription.changeFromLastKg
        )
    }

    // MARK: Scoring

    static func score(
        _ exercise: Exercise,
        owed: [Muscle: Double],
        band: [Muscle: Double],
        bandWeight: [Muscle: Double],
        fatigue: FatigueState,
        axisCounts: [PushPullAxis: Double],
        chosenPatterns: [MovementPattern: Int],
        history: [WorkoutSession],
        profile: UserProfile,
        asOf date: Date
    ) -> CandidateScore {
        // MARK: Volume deficit
        //
        // Weighted by set credit, so an exercise that trains a starved muscle
        // *directly* outscores one that brushes it as a secondary.
        var deficitScore: Double = 0
        // The muscle furthest under its minimum, and the priority furthest short of
        // MAV, for the rationale.
        var hungriest: (muscle: Muscle, short: Double)?
        var priorityGap: (muscle: Muscle, short: Double)?

        for contribution in exercise.contributions where contribution.role != .stabiliser {
            let credit = exercise.setCredit(for: contribution.muscle)
            guard credit > 0 else { continue }
            let short = owed[contribution.muscle] ?? 0
            let extra = min(short, band[contribution.muscle] ?? 0)
            let isPriority = profile.priorityMuscles.contains(contribution.muscle)
            // Normalised against a 10-set shortfall, which is a badly neglected
            // muscle; beyond that the axis saturates rather than running away.
            //
            // A muscle the user asked to prioritise saturates sooner, so the same
            // shortfall reads as more urgent. Deliberately *not* a multiplier on
            // `weight`: that would land in both the numerator and the denominator of
            // the weighted average below and cancel out — entirely, for a
            // single-muscle isolation exercise, which is precisely the kind that
            // trains a lagging small muscle.
            //
            // A priority muscle's shortfall also counts double, on top of saturating
            // sooner. Saturating alone was not enough once the deficit axis started
            // summing for coverage: a calf raise trains one muscle, a squat trains
            // four, so no amount of urgency on a single muscle made an isolation
            // exercise competitive. "Prioritise my calves" measurably bought zero
            // extra calf work — which is worse than not offering the setting. Doubling
            // inside the *sum* works where the earlier attempt failed for the opposite
            // reason: a multiplier inside a weighted average cancelled out, whereas
            // here it genuinely raises the total.
            //
            // And past its minimum a priority keeps pulling, up to MAV. Without that
            // the setting did nothing at all for anyone who trains regularly, since
            // every muscle reaches its minimum and the deficit axis falls silent.
            deficitScore += Self.deficitPull(
                owed: short,
                band: band[contribution.muscle] ?? 0,
                isPriority: isPriority,
                targetWeight: bandWeight[contribution.muscle] ?? Self.priorityTargetWeight
            ) * credit

            let underMinimum = short - extra
            if underMinimum > (hungriest?.short ?? 0) {
                hungriest = (muscle: contribution.muscle, short: underMinimum)
            }
            if extra > 0, short > (priorityGap?.short ?? 0) {
                priorityGap = (muscle: contribution.muscle, short: short)
            }
        }

        // Summed across muscles, not averaged.
        //
        // An average scores how *urgent* an exercise's muscles are; a sum scores how
        // much owed volume it actually retires. That difference decides whether a
        // compound or an isolation exercise wins, and averaging gets it wrong: with
        // deficits broad — a cold start, or a first session of the week — every
        // exercise has a similarly urgent average, so the tiebreak falls to
        // efficiency and duration, both of which favour short machine work. The
        // observed result was an eight-exercise session of cable flyes and leg
        // extensions with no compound lift in it, which is precisely the failure mode
        // `Exercise.stimulusToFatigue` warns about.
        //
        // Summing rewards coverage: a bench press retiring chest, front delt, and
        // triceps deficits at once beats a cable fly retiring one. Normalised against
        // 2.0 — roughly a compound at full deficit across its primaries and
        // secondaries — and capped, so a five-muscle lift does not run away with it.
        let volumeDeficit = min(deficitScore / 2.0, 1)

        // MARK: Freshness
        //
        // Muscle recovery, then knocked down by the worst-affected joint. A shoulder
        // that has been pressed for six weeks should suppress more pressing even when
        // the muscles read as recovered — that is the whole reason joints are tracked.
        var freshnessSum: Double = 0
        var freshnessWeight: Double = 0
        for contribution in exercise.contributions where contribution.role != .stabiliser {
            let credit = exercise.setCredit(for: contribution.muscle)
            guard credit > 0 else { continue }
            freshnessSum += fatigue.readiness(for: contribution.muscle) * credit
            freshnessWeight += credit
        }
        let muscleFreshness = freshnessWeight > 0 ? freshnessSum / freshnessWeight : 1

        // Weighted up from 50, when you gave your age: see `AgeBand.jointCare`.
        let jointCare = profile.jointCare(on: date)
        let jointStress = exercise.jointStress
            .map { fatigue.fatigue(for: $0.key) * $0.value }
            .max() ?? 0
        let freshness = muscleFreshness * (1 - min(jointStress * jointCare, 0.9))

        // MARK: Pattern balance
        //
        // Push and pull should stay roughly matched. Neutral patterns (squats, core)
        // are never penalised — there is nothing to balance them against.
        let axis = exercise.pattern.axis
        var patternBalance: Double
        switch axis {
        case .neutral:
            patternBalance = 0.6
        case .push, .pull:
            let mine = axisCounts[axis] ?? 0
            let other = axisCounts[axis == .push ? .pull : .push] ?? 0
            let total = mine + other
            // Under-represented side scores high; the over-represented side low.
            patternBalance = total > 0 ? min(max(1 - (mine / total) * 2 + 0.5, 0), 1) : 0.7
        }

        // Repeating a pattern already in this session is heavily discounted.
        //
        // The push/pull axis alone is too coarse to catch it: a conventional deadlift,
        // a sumo deadlift, and a trap-bar deadlift are all `.hinge`, all `.neutral`,
        // and all score identically — so rewarding muscle coverage (above) happily
        // stacked three variants of the same movement into one session. Halving per
        // repeat keeps a deliberate second exercise in a pattern possible while making
        // a third almost impossible.
        if let already = chosenPatterns[exercise.pattern], already > 0 {
            patternBalance *= pow(0.5, Double(already))
        }

        // MARK: Novelty
        let novelty: Double
        if let last = ProgressionEngine.lastPerformance(
            of: exercise.id, in: history, before: date
        ) {
            let days = date.timeIntervalSince(last.date) / (24 * 3600)
            // Saturating at a fortnight: past that it is simply "not recently".
            novelty = min(max(days / 14, 0), 1)
        } else if profile.familiarExerciseIDs.contains(exercise.id) {
            // A lift you said you already do: neutral, like one done a week ago, so
            // early plans start from lifts you know rather than ones to learn.
            novelty = 0.5
        } else {
            // Never done is never a reward: at most *neutral*, and less than that for
            // someone still settling in.
            //
            // Two reasons it must not score highly. Progressive overload needs lifts
            // repeated, so systematically favouring the unfamiliar means never
            // progressing on anything. And the progression engine refuses to guess a
            // starting load, so a never-done exercise yields a prescription with a
            // blank weight — less actionable than one carrying a real number. Both
            // matter most at the start, when nearly everything is never done.
            novelty = neverDoneNovelty(
                loggedWorkouts: loggedWorkouts(in: history, before: date)
            )
        }

        // MARK: Goal fit
        //
        // Distance between what the exercise is and what the goal wants. A strength
        // goal at 0.85 scores a barbell squat (~1.0) highly and a cable fly (~0.1)
        // poorly; an endurance goal at 0.35 does close to the reverse.
        //
        // With joint care above 1, the lift's own joint load costs a little goal fit
        // too, so between two lifts that suit the goal equally the gentler one wins.
        // Capped at a fifth of the axis: a nudge, never a ban on squats.
        let inherentJointLoad = exercise.jointStress.values.max() ?? 0
        let goalFit = 1 - abs(exercise.compoundness - profile.goal.compoundPreference)
            - min((jointCare - 1) * inherentJointLoad * 0.4, 0.2)

        // MARK: Efficiency
        let efficiency = exercise.stimulusToFatigue

        return CandidateScore(
            volumeDeficit: volumeDeficit,
            freshness: freshness,
            patternBalance: patternBalance,
            novelty: novelty,
            goalFit: goalFit,
            efficiency: efficiency,
            rationale: rationale(
                exercise: exercise,
                hungriest: hungriest,
                priorityGap: priorityGap,
                freshness: freshness,
                axis: axis,
                patternBalance: patternBalance,
                novelty: novelty,
                familiar: profile.familiarExerciseIDs.contains(exercise.id),
                history: history,
                date: date
            )
        )
    }

    /// One sentence a person would accept as a reason.
    ///
    /// Built from whichever axes actually drove the pick rather than reciting all
    /// five, because a rationale that lists everything explains nothing.
    private static func rationale(
        exercise: Exercise,
        hungriest: (muscle: Muscle, short: Double)?,
        priorityGap: (muscle: Muscle, short: Double)?,
        freshness: Double,
        axis: PushPullAxis,
        patternBalance: Double,
        novelty: Double,
        familiar: Bool,
        history: [WorkoutSession],
        date: Date
    ) -> String {
        var clauses: [String] = []

        if let hungriest, hungriest.short >= 1 {
            let short = hungriest.short.rounded(.up)
                .formatted(.number.precision(.fractionLength(0)))
            clauses.append(
                "\(hungriest.muscle.displayName) \(short) sets under the weekly minimum"
            )
        } else if let priorityGap, priorityGap.short >= 1 {
            let short = priorityGap.short.rounded(.up)
                .formatted(.number.precision(.fractionLength(0)))
            clauses.append(
                "\(priorityGap.muscle.displayName) \(short) sets short of MAV (a priority)"
            )
        }

        let freshnessPercent = Int((freshness * 100).rounded())
        if freshness >= 0.7 {
            clauses.append("\(freshnessPercent)% recovered")
        } else if freshness < 0.45 {
            clauses.append("only \(freshnessPercent)% recovered")
        }

        if patternBalance >= 0.75, axis != .neutral {
            clauses.append("you are short on \(axis == .push ? "pushing" : "pulling")")
        }

        if novelty >= 0.95 {
            clauses.append("not done in a fortnight")
        } else if ProgressionEngine.lastPerformance(
            of: exercise.id, in: history, before: date
        ) == nil {
            clauses.append(
                familiar
                    ? "a lift you already do, not logged here yet"
                    : "never logged, so no load history yet"
            )
        }

        guard !clauses.isEmpty else {
            return "Rounds out the session."
        }
        return clauses.joined(separator: "; ") + "."
    }

    // MARK: Helpers

    /// Effective sets by push/pull/neutral axis over the trailing week.
    static func axisUsage(
        in history: [WorkoutSession],
        catalog: ExerciseCatalog,
        endingAt date: Date
    ) -> [PushPullAxis: Double] {
        var counts: [PushPullAxis: Double] = [:]
        let start = date.addingTimeInterval(-7 * 24 * 3600)

        for session in history {
            for (entry, set) in session.completedSets {
                let performed = set.completedAt ?? session.endedAt ?? session.startedAt
                guard performed >= start, performed <= date else { continue }
                guard let exercise = catalog.exercise(id: entry.exerciseID) else { continue }
                counts[exercise.pattern.axis, default: 0] += 1
            }
        }
        return counts
    }

    /// Selection bonus that keeps a full-body session from drifting into one half.
    private static func fullBodyBalanceBonus(
        for exercise: Exercise, upperPicks: Int, lowerPicks: Int
    ) -> Double {
        let isUpper = WorkoutFocus.isUpperBody(exercise)
        let isLower = WorkoutFocus.isLowerBody(exercise)
        // Core work, mixed lifts, and exercises that count as both balance nothing.
        guard isUpper != isLower else { return 0 }
        let mine = isUpper ? upperPicks : lowerPicks
        let other = isUpper ? lowerPicks : upperPicks
        if mine == 0 { return fullBodyMissingHalfBonus }
        return mine < other ? fullBodyTrailingHalfBonus : 0
    }

    /// Muscles still at least a set under their weekly minimum, worst first. A
    /// narrowing focus reports only its own muscles: legs going untrained on a push
    /// day is the plan, not a shortfall of this session. A priority short only of MAV
    /// is not under its minimum, and is not listed.
    private static func sortedDeficits(
        _ owed: [Muscle: Double],
        band: [Muscle: Double],
        within focus: WorkoutFocus = .auto
    ) -> [(muscle: Muscle, setsShort: Double)] {
        owed
            .map { (muscle: $0.key, setsShort: max(0, $0.value - (band[$0.key] ?? 0))) }
            .filter { $0.setsShort >= 1 && (focus.muscles?.contains($0.muscle) ?? true) }
            .sorted { ($0.setsShort, $0.muscle.rawValue) > ($1.setsShort, $1.muscle.rawValue) }
    }

    /// Priorities at or past their minimum but still at least a set short of MAV,
    /// furthest first, within the focus as above.
    private static func sortedPriorityGaps(
        _ owed: [Muscle: Double],
        band: [Muscle: Double],
        within focus: WorkoutFocus = .auto
    ) -> [(muscle: Muscle, setsShort: Double)] {
        owed
            .filter { entry in
                let aboveMinimum = band[entry.key] ?? 0
                return aboveMinimum > 0
                    && entry.value - aboveMinimum < 1
                    && entry.value >= 1
                    && (focus.muscles?.contains(entry.key) ?? true)
            }
            .map { (muscle: $0.key, setsShort: $0.value) }
            .sorted { ($0.setsShort, $0.muscle.rawValue) > ($1.setsShort, $1.muscle.rawValue) }
    }
}
