import BodVodCore
import Foundation

// The generator is tested against the *real* catalog, not fixtures. Its whole job is
// choosing well from 177 exercises, and a three-exercise fixture cannot show whether
// it does.

private let genCatalog = ExerciseCatalog.bundled
private let genEpoch = Date(timeIntervalSince1970: 1_750_000_000)

private func genDaysAgo(_ days: Double) -> Date {
    genEpoch.addingTimeInterval(-days * 24 * 3600)
}

/// A session of hard working sets, for burying a muscle or a pattern.
private func genSession(
    _ exerciseIDs: [String],
    sets: Int = 4,
    reps: Int = 8,
    weightKg: Double = 80,
    at date: Date
) -> WorkoutSession {
    WorkoutSession(
        startedAt: date,
        endedAt: date.addingTimeInterval(3600),
        entries: exerciseIDs.enumerated().map { index, id in
            ExerciseEntry(
                exerciseID: id,
                order: index,
                sets: (0..<sets).map { _ in
                    SetRecord(
                        kind: .working, reps: reps, weightKg: weightKg, rir: 1,
                        isCompleted: true, completedAt: date
                    )
                }
            )
        },
        bodyweightKg: 78
    )
}

private func generate(
    profile: UserProfile = UserProfile(),
    history: [WorkoutSession] = [],
    asOf date: Date = genEpoch
) -> GeneratedWorkout {
    WorkoutGenerator.generate(
        profile: profile, history: history, catalog: genCatalog, asOf: date
    )
}

let generatorSuite = TestSuite(
    "Generator",
    [
        // MARK: - Basic shape

        TestCase("a cold start still produces a real session") { t in
            let workout = generate()

            t.expect(!workout.isEmpty, "no history is not a reason to hand back nothing")
            t.expectGreater(workout.picks.count, 2, "got \(workout.picks.count) exercises")
            t.expect(
                workout.picks.count <= WorkoutGenerator.maximumExercises,
                "and no more than the cap"
            )

            // No duplicates: picking the same exercise twice is the obvious bug.
            let ids = workout.picks.map(\.exercise.id)
            t.expectEqual(Set(ids).count, ids.count, "no exercise appears twice")

            for pick in workout.picks {
                t.expect(pick.prescription.sets >= 1, "\(pick.exercise.id) has sets")
                t.expect(pick.prescription.reps >= 1, "\(pick.exercise.id) has reps")
                t.expect(
                    pick.score.total > 0 && pick.score.total <= 1,
                    "\(pick.exercise.id) score out of range: \(pick.score.total)"
                )
                t.expect(
                    !pick.score.rationale.isEmpty, "\(pick.exercise.id) has no rationale"
                )
                t.expect(pick.estimatedMinutes > 0, "\(pick.exercise.id) takes time")
            }
            t.note("picked: " + ids.joined(separator: ", "))
            t.note("title: \(workout.session().title)")
        },

        TestCase("the same inputs give the same workout") { t in
            // Determinism matters: a generator that shuffles on every render is
            // impossible to reason about or to test.
            let history = [genSession(["barbell-bench-press"], at: genDaysAgo(3))]
            let first = generate(history: history)
            let second = generate(history: history)

            t.expectEqual(
                first.picks.map(\.exercise.id), second.picks.map(\.exercise.id),
                "identical inputs, identical picks"
            )
        },

        TestCase("on-device shortlist contains only permitted unseen exercises") { t in
            let profile = UserProfile(
                experience: .beginner,
                equipment: .bodyweightOnly,
                sessionMinutes: 45,
                excludedExerciseIDs: ["push-up"],
                excludedMuscles: [.lowerBack]
            )
            let currentIDs = Set(generate(profile: profile).picks.map(\.exercise.id))
            let candidates = WorkoutGenerator.personalizationCandidates(
                profile: profile,
                history: [],
                catalog: genCatalog,
                asOf: genEpoch,
                excluding: currentIDs,
                limit: 100
            )

            t.expect(!candidates.isEmpty, "a beginner still has permitted alternatives")
            t.expect(candidates.count <= 32, "shortlist is capped at 32")
            t.expect(
                candidates.allSatisfy(profile.permits),
                "every suggested exercise respects equipment, exclusions, and skill"
            )
            t.expect(
                Set(candidates.map(\.id)).isDisjoint(with: currentIDs),
                "shortlist does not repeat the current workout"
            )
            t.expect(
                !candidates.contains { profile.excludedExerciseIDs.contains($0.id) },
                "explicitly excluded exercises stay out of the shortlist"
            )
            t.expect(
                WorkoutGenerator.personalizationCandidates(
                    profile: profile, history: [], catalog: genCatalog,
                    asOf: genEpoch, limit: 0
                ).isEmpty,
                "a zero limit produces no suggestions"
            )

            let restDayProfile = UserProfile(
                readinessReports: [
                    ReadinessReport(day: genEpoch, feeling: 1, isRestDay: true)
                ]
            )
            t.expect(
                WorkoutGenerator.personalizationCandidates(
                    profile: restDayProfile, history: [], catalog: genCatalog,
                    asOf: genEpoch
                ).isEmpty,
                "the assistant receives no exercise choices on a declared rest day"
            )

            let disallowed = genCatalog.exercises.first { !profile.permits($0) }!
            let baseline = generate(profile: profile)
            let withDisallowedPreference = WorkoutGenerator.generate(
                profile: profile, history: [], catalog: genCatalog, asOf: genEpoch,
                aiPreferredExerciseIDs: [disallowed.id]
            )
            t.expectEqual(
                withDisallowedPreference.picks.map(\.exercise.id),
                baseline.picks.map(\.exercise.id),
                "an invalid preference cannot bypass profile eligibility"
            )
            t.expect(
                !withDisallowedPreference.notes.contains { $0.contains("On-device AI") },
                "an ignored preference is not reported as used"
            )
        },

        TestCase("a permitted on-device preference can influence selection safely") { t in
            let profile = UserProfile(sessionMinutes: 45)
            let baseline = generate(profile: profile)
            let baselineIDs = Set(baseline.picks.map(\.exercise.id))
            let candidates = WorkoutGenerator.personalizationCandidates(
                profile: profile,
                history: [],
                catalog: genCatalog,
                asOf: genEpoch,
                excluding: baselineIDs
            )

            var influenced: GeneratedWorkout?
            for exercise in candidates {
                let proposed = WorkoutGenerator.generate(
                    profile: profile, history: [], catalog: genCatalog, asOf: genEpoch,
                    aiPreferredExerciseIDs: [exercise.id]
                )
                if proposed.picks.contains(where: { $0.exercise.id == exercise.id }) {
                    influenced = proposed
                    break
                }
            }

            guard let influenced else {
                t.expect(false, "at least one strong permitted preference should affect selection")
                return
            }

            let selectedIDs = Set(influenced.picks.map(\.exercise.id))
            t.expect(
                selectedIDs != baselineIDs,
                "a preferred alternative changes exercise selection"
            )
            t.expect(
                influenced.notes.contains { $0.contains("On-device AI lightly influenced") },
                "the plan explains when a preference affected selection"
            )
            t.expect(
                influenced.picks.allSatisfy { profile.permits($0.exercise) },
                "all final picks still pass profile eligibility"
            )
            t.expect(
                influenced.estimatedMinutes
                    <= Double(profile.sessionMinutes) * (1 + WorkoutGenerator.budgetTolerance),
                "AI preferences do not bypass the time budget"
            )
            t.expect(
                influenced.picks.allSatisfy {
                    $0.prescription.sets > 0 && $0.prescription.reps > 0
                },
                "all final picks retain valid engine-generated prescriptions"
            )
        },

        TestCase("low readiness reduces cold-start workout sets") { t in
            func profile(feeling: Int) -> UserProfile {
                var profile = UserProfile()
                profile.readinessReports = [
                    ReadinessReport(day: genEpoch, feeling: feeling)
                ]
                return profile
            }

            let normal = generate(profile: profile(feeling: 3))
            let rough = generate(profile: profile(feeling: 2))
            let wrecked = generate(profile: profile(feeling: 1))
            func workingSets(in workout: GeneratedWorkout) -> Int {
                workout.picks.reduce(0) { $0 + $1.prescription.sets }
            }

            t.expect(!normal.isEmpty && !rough.isEmpty && !wrecked.isEmpty,
                    "all readiness levels still produce a session")
            t.expect(
                normal.picks.allSatisfy { $0.prescription.sets == 3 },
                "normal readiness preserves the cold-start prescription"
            )
            t.expect(
                rough.picks.allSatisfy { $0.prescription.sets == 2 },
                "rough readiness removes one set per exercise"
            )
            t.expect(
                wrecked.picks.allSatisfy { $0.prescription.sets == 1 },
                "wrecked readiness removes two sets per exercise"
            )
            t.expect(
                workingSets(in: rough) < workingSets(in: normal),
                "rough readiness lowers total planned work"
            )
            t.expect(
                workingSets(in: wrecked) < workingSets(in: rough),
                "wrecked readiness lowers planned work further"
            )
            t.expect(
                wrecked.session().entries.allSatisfy { $0.sets.count == 1 },
                "the adjusted plan carries through to the session that starts"
            )
            t.expect(
                wrecked.notes.contains { $0.contains("removes up to 2 working sets") },
                "the generated plan explains its readiness adjustment"
            )
        },

        // MARK: - The time budget

        TestCase("the session length is a budget, not a suggestion") { t in
            // Handing someone a 90-minute workout when they said 30 is the fastest
            // way to make a generated program useless.
            for minutes in [20, 30, 45, 60, 90] {
                let profile = UserProfile(sessionMinutes: minutes)
                let workout = generate(profile: profile)
                let ceiling = Double(minutes) * (1 + WorkoutGenerator.budgetTolerance)

                t.expect(
                    workout.estimatedMinutes <= ceiling,
                    "\(minutes) min budget produced \(workout.estimatedMinutes) min"
                )
                t.expect(!workout.isEmpty, "\(minutes) min still yields a session")
                t.expectEqual(workout.budgetMinutes, minutes, "budget reported back")
                t.note("\(minutes) min → \(workout.picks.count) exercises, "
                    + "\(String(format: "%.1f", workout.estimatedMinutes)) min")
            }
        },

        TestCase("a longer session fits more work") { t in
            let short = generate(profile: UserProfile(sessionMinutes: 25))
            let long = generate(profile: UserProfile(sessionMinutes: 90))

            t.expectGreater(
                long.picks.count, short.picks.count,
                "90 minutes should fit more than 25"
            )
            t.expectGreater(
                long.estimatedMinutes, short.estimatedMinutes, "and take longer"
            )
        },

        TestCase("a tiny budget yields one exercise rather than nothing") { t in
            // Ten minutes cannot fit a compound lift, but an empty session is worse
            // than one that overruns.
            let workout = generate(profile: UserProfile(sessionMinutes: 10))
            t.expect(!workout.isEmpty, "something is better than nothing")
            t.expect(
                workout.notes.contains { $0.contains("fit in") },
                "and it says the budget was tight: \(workout.notes)"
            )
        },

        // MARK: - Volume deficit drives selection

        TestCase("it trains what is under-trained") { t in
            // Bury chest and triceps for a week. The generator should then favour
            // everything else — legs, back, shoulders — over more pressing.
            let history = (0..<3).map { day in
                genSession(
                    ["barbell-bench-press", "dumbbell-bench-press", "cable-triceps-pushdown"],
                    sets: 5, at: genDaysAgo(Double(day) * 2 + 1)
                )
            }
            let workout = generate(history: history)
            let regions = Set(workout.picks.flatMap(\.exercise.regions))

            t.expect(!workout.isEmpty, "a session was produced")
            t.expect(
                regions.count > 1,
                "it should not pile on one region, got \(regions.map(\.rawValue))"
            )

            // Chest is well-served; it should not dominate the picks.
            let chestPicks = workout.picks.filter {
                $0.exercise.primaryMuscles.contains(.chest)
                    || $0.exercise.primaryMuscles.contains(.upperChest)
            }
            t.expect(
                chestPicks.count <= 1,
                "chest is already buried, got \(chestPicks.count) chest picks"
            )
            t.note("picked: " + workout.picks.map(\.exercise.name).joined(separator: ", "))
        },

        TestCase("the state updates after every pick") { t in
            // The failure mode of a naive generator: score once, take the top five,
            // and get five exercises for the same lagging muscle. Picks must not all
            // share one primary muscle.
            let workout = generate(profile: UserProfile(sessionMinutes: 75))
            guard workout.picks.count >= 3 else {
                t.fail("expected at least three picks")
                return
            }

            // Breadth is the property that matters, and it is what decrementing the
            // owed volume after each pick buys. Measuring the *spread* is more honest
            // than capping concentration: a cold-start full-body session legitimately
            // hits glutes twice, because a large muscle's weekly minimum is not met by
            // one exercise.
            var primaryCounts: [Muscle: Int] = [:]
            for pick in workout.picks {
                for muscle in pick.exercise.primaryMuscles {
                    primaryCounts[muscle, default: 0] += 1
                }
            }
            t.expectGreater(
                primaryCounts.count, 4,
                "only \(primaryCounts.count) distinct primaries across "
                    + "\(workout.picks.count) picks — the state is not updating"
            )
            // And no single muscle should own most of the session.
            let worst = primaryCounts.values.max() ?? 0
            t.expect(
                worst <= max(3, workout.picks.count / 2),
                "one muscle is the primary of \(worst) of \(workout.picks.count) picks"
            )
            t.note("primary spread: \(primaryCounts.count) distinct muscles, worst \(worst)")
        },

        TestCase("priority muscles get favoured") { t in
            let plain = generate(profile: UserProfile(sessionMinutes: 45))
            let prioritised = generate(
                profile: UserProfile(sessionMinutes: 45, priorityMuscles: [.calves])
            )

            func calfCredit(_ workout: GeneratedWorkout) -> Double {
                workout.picks.reduce(0) { total, pick in
                    total + pick.exercise.setCredit(for: .calves)
                        * Double(pick.prescription.sets)
                }
            }

            let plainCredit = calfCredit(plain)
            let prioritisedCredit = calfCredit(prioritised)
            t.expectGreater(
                prioritisedCredit, plainCredit,
                "prioritising calves must actually buy more calf work: "
                    + "\(prioritisedCredit) vs \(plainCredit)"
            )
            t.note("calf set credit — plain: \(plainCredit), prioritised: \(prioritisedCredit)")
        },

        // MARK: - Constraints are respected

        TestCase("it only offers what you can actually do") { t in
            let bodyweightOnly = UserProfile(equipment: .bodyweightOnly)
            let workout = generate(profile: bodyweightOnly)

            t.expect(!workout.isEmpty, "bodyweight-only still gets a session")
            for pick in workout.picks {
                t.expect(
                    pick.exercise.isAvailable(with: bodyweightOnly.equipment.available),
                    "\(pick.exercise.id) needs gear the user does not have"
                )
            }
            t.note("bodyweight session: "
                + workout.picks.map(\.exercise.name).joined(separator: ", "))
        },

        TestCase("exclusions and injuries are honoured") { t in
            let profile = UserProfile(
                sessionMinutes: 75,
                excludedExerciseIDs: ["barbell-back-squat", "barbell-bench-press"],
                excludedMuscles: [.lowerBack]
            )
            let workout = generate(profile: profile)

            for pick in workout.picks {
                t.expect(
                    !profile.excludedExerciseIDs.contains(pick.exercise.id),
                    "\(pick.exercise.id) was explicitly excluded"
                )
                t.expect(
                    !pick.exercise.trainedMuscles.contains(.lowerBack),
                    "\(pick.exercise.id) trains an injured muscle"
                )
            }
        },

        TestCase("a beginner is not handed advanced lifts") { t in
            let beginner = UserProfile(experience: .beginner, sessionMinutes: 75)
            let workout = generate(profile: beginner)

            for pick in workout.picks {
                // One level of reach is allowed — that is how you learn a lift — but
                // not two.
                t.expect(
                    pick.exercise.skill.rank <= beginner.experience.rank + 1,
                    "\(pick.exercise.id) is \(pick.exercise.skill.rawValue) for a beginner"
                )
            }
        },

        TestCase("no candidates yields an empty session that explains itself") { t in
            // Exclude every muscle: nothing is permitted, and the generator must say
            // so rather than returning a silently empty list.
            let impossible = UserProfile(excludedMuscles: Set(Muscle.allCases))
            let workout = generate(profile: impossible)

            t.expect(workout.isEmpty, "nothing is possible")
            t.expect(!workout.notes.isEmpty, "and it says why: \(workout.notes)")
        },

        // MARK: - Freshness and balance

        TestCase("fatigued muscles are deprioritised") { t in
            // A brutal leg session hours ago. Legs should not lead the next workout.
            let history = [
                genSession(
                    ["barbell-back-squat", "romanian-deadlift", "leg-press"],
                    sets: 6, reps: 8, weightKg: 140, at: genEpoch.addingTimeInterval(-4 * 3600)
                )
            ]
            let workout = generate(history: history)

            guard let first = workout.picks.first else {
                t.fail("expected picks")
                return
            }
            t.expect(
                !first.exercise.regions.contains(.legs),
                "leading with legs four hours after a leg session: \(first.exercise.name)"
            )
            t.note("led with: \(first.exercise.name) — \(first.score.rationale)")
        },

        TestCase("push and pull stay balanced") { t in
            // A week of nothing but pressing. The generator should reach for pulling.
            let history = (0..<4).map { day in
                genSession(
                    ["barbell-bench-press", "dumbbell-shoulder-press"],
                    sets: 5, at: genDaysAgo(Double(day) + 1)
                )
            }
            let workout = generate(profile: UserProfile(sessionMinutes: 60), history: history)

            let pulls = workout.picks.filter { $0.exercise.pattern.axis == .pull }
            let pushes = workout.picks.filter { $0.exercise.pattern.axis == .push }
            t.expect(
                pulls.count >= pushes.count,
                "after a week of pressing, expected pulling: "
                    + "\(pulls.count) pulls vs \(pushes.count) pushes"
            )
            t.note("picked: " + workout.picks.map(\.exercise.name).joined(separator: ", "))
        },

        // MARK: - Honesty

        TestCase("unmet volume is reported, never silently dropped") { t in
            // A short session cannot cover 21 muscles. The generator must say what it
            // left out — silence reads as "you are covered" when you are not.
            let workout = generate(profile: UserProfile(sessionMinutes: 30))

            t.expect(
                !workout.unmetDeficits.isEmpty,
                "30 minutes cannot cover every muscle, so something is owed"
            )
            t.expect(
                workout.notes.contains { $0.contains("under the weekly minimum") },
                "and it is stated in the notes: \(workout.notes)"
            )
            // Worst deficit first, so the UI can lead with what matters.
            let shorts = workout.unmetDeficits.map(\.setsShort)
            t.expectEqual(shorts, shorts.sorted(by: >), "deficits are worst-first")
        },

        TestCase("the score breakdown adds up to the total") { t in
            let workout = generate()
            guard let pick = workout.picks.first else {
                t.fail("expected a pick")
                return
            }

            let summed = pick.score.contributions.reduce(0) { $0 + $1.weighted }
            t.expectClose(
                summed, pick.score.total, tolerance: 1e-9,
                "the axes must explain the total, or the rationale is a lie"
            )

            // Largest contribution first, so a UI can show the top reason.
            let weights = pick.score.contributions.map(\.weighted)
            t.expectEqual(weights, weights.sorted(by: >), "contributions are ranked")

            for axis in pick.score.contributions {
                t.expect(
                    axis.value >= 0 && axis.value <= 1,
                    "\(axis.axis) out of range: \(axis.value)"
                )
            }
            t.note("top reason: \(pick.score.contributions[0].axis)")
        },

        TestCase("the training goal shifts which exercises are chosen") { t in
            // Before `goalFit` existed the goal had no effect on selection at all — a
            // powerlifter and a marathon runner got the same exercise list, differing
            // only in reps and rest. This is the test that would have caught that.
            let strength = generate(profile: UserProfile(goal: .strength, sessionMinutes: 60))
            let endurance = generate(profile: UserProfile(goal: .endurance, sessionMinutes: 60))

            func meanCompoundness(_ workout: GeneratedWorkout) -> Double {
                guard !workout.picks.isEmpty else { return 0 }
                return workout.picks.reduce(0) { $0 + $1.exercise.compoundness }
                    / Double(workout.picks.count)
            }

            let strengthScore = meanCompoundness(strength)
            let enduranceScore = meanCompoundness(endurance)
            t.expectGreater(
                strengthScore, enduranceScore,
                "a strength goal should pick more compound work: "
                    + "\(strengthScore) vs \(enduranceScore)"
            )

            // And the lists genuinely differ, not merely their average.
            t.expect(
                Set(strength.picks.map(\.exercise.id)) != Set(endurance.picks.map(\.exercise.id)),
                "the two goals should not produce identical exercise lists"
            )

            let strengthBarbell = strength.picks.count { $0.exercise.loadStyle == .barbell }
            let enduranceBarbell = endurance.picks.count { $0.exercise.loadStyle == .barbell }
            t.expect(
                strengthBarbell >= enduranceBarbell,
                "strength should not use fewer barbell lifts: "
                    + "\(strengthBarbell) vs \(enduranceBarbell)"
            )
            t.note("strength: " + strength.picks.map(\.exercise.name).joined(separator: ", "))
            t.note("endurance: " + endurance.picks.map(\.exercise.name).joined(separator: ", "))
        },

        TestCase("fat-loss goal carries into workout selection and prescriptions") { t in
            let profile = UserProfile(goal: .fatLoss, sessionMinutes: 45)
            let workout = generate(profile: profile)

            t.expect(!workout.isEmpty, "fat-loss goal still gets a workout")
            let timeCeiling = 45 * (1 + WorkoutGenerator.budgetTolerance)
            t.expect(
                workout.estimatedMinutes <= timeCeiling,
                "fat-loss workout respects its time budget: \(workout.estimatedMinutes) min"
            )

            for pick in workout.picks {
                t.expectEqual(
                    pick.prescription.repRange,
                    profile.repRange(for: pick.exercise),
                    "goal-aware exercise rep range"
                )
                t.expectClose(pick.prescription.targetRIR, profile.goal.targetRIR)
                t.expectClose(
                    pick.score.goalFit,
                    1 - abs(pick.exercise.compoundness - profile.goal.compoundPreference)
                )
            }
        },

        TestCase("compoundness ranks exercises the way a lifter would") { t in
            let catalog = ExerciseCatalog.bundled
            guard let squat = catalog.exercise(id: "barbell-back-squat"),
                  let legPress = catalog.exercise(id: "leg-press"),
                  let curl = catalog.exercise(id: "dumbbell-curl")
            else {
                t.fail("catalog is missing a fixture")
                return
            }

            t.expectGreater(
                squat.compoundness, legPress.compoundness,
                "a barbell squat is more demanding than a leg press, both being compound"
            )
            t.expectGreater(
                legPress.compoundness, curl.compoundness,
                "and a leg press more than a curl"
            )
            for exercise in catalog.exercises {
                t.expect(
                    exercise.compoundness >= 0 && exercise.compoundness <= 1,
                    "\(exercise.id) compoundness out of range: \(exercise.compoundness)"
                )
            }
        },

        TestCase("the session is named after what it actually trains") { t in
            // It once titled a session of deadlifts, squats and presses "Arms &
            // Shoulders", because counting every region an exercise touches let
            // secondary triceps and front delts outvote the primaries.
            let workout = generate(profile: UserProfile(sessionMinutes: 60))
            let title = workout.session().title
            t.expect(!title.isEmpty, "a session is named")

            // The named regions must be ones the picks primarily train.
            let primaryRegions = Set(
                workout.picks.flatMap { $0.exercise.primaryMuscles.map(\.region) }
            )
            for name in title.components(separatedBy: " & ") {
                let matches = primaryRegions.contains { $0.displayName == name }
                t.expect(matches, "\"\(name)\" is not a primary region of this session")
            }
            t.note("title: \(title) — primaries: "
                + primaryRegions.map(\.rawValue).sorted().joined(separator: ", "))
        },

        TestCase("weights sum to one, so the total stays a fraction") { t in
            let sum = CandidateScore.volumeDeficitWeight
                + CandidateScore.freshnessWeight
                + CandidateScore.patternBalanceWeight
                + CandidateScore.noveltyWeight
                + CandidateScore.goalFitWeight
                + CandidateScore.efficiencyWeight
            t.expectClose(sum, 1.0, tolerance: 1e-12, "weights must sum to 1")

            // Volume deficit must dominate — it is the point of the generator.
            t.expectGreater(
                CandidateScore.volumeDeficitWeight, CandidateScore.freshnessWeight,
                "deficit outweighs freshness"
            )
            // Efficiency stays modest, or the program becomes all cable work.
            t.expect(
                CandidateScore.efficiencyWeight <= 0.15,
                "efficiency must stay modest, got \(CandidateScore.efficiencyWeight)"
            )
            // Goal should colour the session, never outrank a starved muscle.
            t.expectGreater(
                CandidateScore.volumeDeficitWeight, CandidateScore.goalFitWeight,
                "deficit must outweigh goal fit"
            )
        },

        // MARK: - Handing off to logging

        TestCase("a generated workout converts to a loggable session") { t in
            let workout = generate()
            let session = workout.session(bodyweightKg: 78)

            t.expectEqual(session.entries.count, workout.picks.count, "one entry per pick")
            t.expectEqual(session.origin, .generated, "origin is recorded")
            t.expectClose(session.bodyweightKg ?? -1, 78, "bodyweight carried through")
            t.expect(!session.title.isEmpty, "the session is named")

            // Nothing is completed: these are prescriptions, not achievements.
            t.expectEqual(session.completedSetCount, 0, "no set starts logged")
            t.expectClose(session.totalVolumeLoadKg, 0, "and so no volume is claimed")

            for (index, entry) in session.orderedEntries.enumerated() {
                t.expectEqual(entry.order, index, "order is preserved")
                t.expect(!entry.sets.isEmpty, "\(entry.exerciseID) has sets")
                t.expect(entry.targetRestSeconds != nil, "\(entry.exerciseID) has a rest target")
            }

            // And it must not pollute the engine: an unlogged plan is not history.
            let fatigueBefore = FatigueModel.state(
                at: genEpoch, sessions: [], catalog: genCatalog
            )
            let fatigueAfter = FatigueModel.state(
                at: genEpoch, sessions: [session], catalog: genCatalog
            )
            t.expectClose(
                fatigueAfter.systemic, fatigueBefore.systemic, tolerance: 1e-12,
                "a plan adds no fatigue until it is logged"
            )
        },

        TestCase("prescribed loads are always loadable") { t in
            // Needs history, and that is the point: with none, every prescription has
            // a nil weight by design, so a cold-start version of this test asserts
            // nothing at all and passes hollowly.
            let profile = UserProfile(sessionMinutes: 75)
            let trained = [
                "barbell-bench-press", "barbell-back-squat", "barbell-row",
                "lat-pulldown", "dumbbell-shoulder-press", "romanian-deadlift",
                "leg-press", "dumbbell-curl", "cable-triceps-pushdown",
                "seated-cable-row", "dumbbell-lateral-raise", "standing-calf-raise",
            ]
            // Ten days back and further: outside the trailing week, so the weekly
            // deficits are still wide open, while the load history is on record.
            let history = (0..<3).map { block in
                genSession(
                    trained, sets: 3, reps: 8, weightKg: 60,
                    at: genDaysAgo(Double(block) * 7 + 10)
                )
            }
            // A catalog of exactly the trained exercises, so every candidate has a
            // load history. Restricting the candidates is the point: the invariant is
            // about what the generator emits, and leaving the full catalog in play
            // means it legitimately picks never-done exercises for untouched muscles,
            // whose prescriptions carry no weight by design.
            let known = genCatalog.exercises.filter { trained.contains($0.id) }
            let workout = WorkoutGenerator.generate(
                profile: profile, history: history,
                catalog: ExerciseCatalog(exercises: known), asOf: genEpoch
            )

            var checked = 0
            for pick in workout.picks {
                guard let weight = pick.prescription.weightKg else { continue }
                checked += 1
                let snapped = PlateMath.nearestLoadable(
                    targetKg: weight,
                    style: pick.exercise.loadStyle,
                    profile: profile.equipment
                )
                t.expectClose(
                    snapped ?? -1, weight, tolerance: 0.0001,
                    "\(pick.exercise.id) prescribed an unloadable \(weight)"
                )
            }
            // Guard against the hollow pass: if nothing had a weight, this test was
            // not testing anything.
            for pick in workout.picks {
                let last = ProgressionEngine.lastPerformance(
                    of: pick.exercise.id, in: history, before: genEpoch
                )
                let known: String = last == nil ? "no" : "yes"
                let weight: Double = pick.prescription.weightKg ?? -1
                let reason: String = pick.prescription.reason.rawValue
                t.note("\(pick.exercise.id) known=\(known) weight=\(weight) reason=\(reason)")
            }
            t.expectGreater(checked, 0, "no pick carried a weight, so nothing was checked")
            t.note("\(checked) of \(workout.picks.count) picks carried a load")
        },

        TestCase("a cold start prescribes no loads, and that is deliberate") { t in
            // Worth pinning explicitly, because it is surprising: with no history the
            // progression engine refuses to guess a starting weight, so a first
            // generated session is exercises and rep targets with the loads blank.
            // Inventing them from population averages is how you hand a beginner a
            // weight that hurts them.
            let workout = generate()
            let withLoads = workout.picks.filter { $0.prescription.weightKg != nil }
            t.expect(
                withLoads.isEmpty,
                "expected no loads on a cold start, got \(withLoads.count)"
            )
            for pick in workout.picks {
                t.expectEqual(
                    pick.prescription.reason, .noHistory,
                    "\(pick.exercise.id) should report no history"
                )
            }
        },

        TestCase("generation is sane across many profiles") { t in
            // A sweep: nothing here should produce a duplicate, an over-budget plan,
            // a non-finite score, or an empty session.
            for goal in TrainingGoal.allCases {
                for experience in ExperienceLevel.allCases {
                    for minutes in [30, 60] {
                        let profile = UserProfile(
                            goal: goal, experience: experience,
                            sessionMinutes: minutes, daysPerWeek: 4
                        )
                        let workout = generate(profile: profile)
                        let label = "\(goal.rawValue)/\(experience.rawValue)/\(minutes)m"

                        t.expect(!workout.isEmpty, "\(label) produced nothing")
                        let ids = workout.picks.map(\.exercise.id)
                        t.expectEqual(Set(ids).count, ids.count, "\(label) has duplicates")
                        t.expect(
                            workout.estimatedMinutes
                                <= Double(minutes) * (1 + WorkoutGenerator.budgetTolerance),
                            "\(label) ran over: \(workout.estimatedMinutes)"
                        )
                        for pick in workout.picks {
                            t.expect(
                                pick.score.total.isFinite && pick.score.total > 0,
                                "\(label): \(pick.exercise.id) score \(pick.score.total)"
                            )
                        }
                    }
                }
            }
        },

        // MARK: - Settling in

        TestCase("a lift never done draws less while someone is settling in") { t in
            let settled = WorkoutGenerator.settlingInWorkouts
            t.expectClose(WorkoutGenerator.neverDoneNovelty(loggedWorkouts: 0), 0, "nothing at first")
            t.expectClose(
                WorkoutGenerator.neverDoneNovelty(loggedWorkouts: settled / 2), 0.25,
                "half way there"
            )
            t.expectClose(
                WorkoutGenerator.neverDoneNovelty(loggedWorkouts: settled), 0.5,
                "then neutral, as it always was"
            )
            t.expectClose(WorkoutGenerator.neverDoneNovelty(loggedWorkouts: 500), 0.5, "and stays there")
            t.expectClose(WorkoutGenerator.neverDoneNovelty(loggedWorkouts: -3), 0, "never below nothing")

            let steps = (0...settled + 2).map { WorkoutGenerator.neverDoneNovelty(loggedWorkouts: $0) }
            t.expect(zip(steps, steps.dropFirst()).allSatisfy { $0 <= $1 }, "never falls as workouts are logged")

            // Two workouts in, a lift done three days ago now beats one never done on
            // recency; with a flat neutral score it lost.
            t.expectGreater(
                3.0 / 14, WorkoutGenerator.neverDoneNovelty(loggedWorkouts: 2),
                "a lift done a few days ago comes back"
            )
        },

        TestCase("a new person's plan scores unfamiliar lifts by how settled in they are") { t in
            let done = ["barbell-back-squat", "barbell-bench-press"]
            let first = genSession(done, sets: 3, at: genDaysAgo(3))
            let workout = generate(history: [first])
            let expected = WorkoutGenerator.neverDoneNovelty(loggedWorkouts: 1)

            let unfamiliar = workout.picks.filter { !done.contains($0.exercise.id) }
            t.expect(!unfamiliar.isEmpty, "one workout in, most of the plan is still new")
            for pick in unfamiliar {
                t.expectClose(
                    pick.score.novelty, expected,
                    "\(pick.exercise.id) is new, and one workout does not make it a draw yet"
                )
            }

            // A long history is untouched: never done is neutral, as it always was.
            let longHistory = (1...WorkoutGenerator.settlingInWorkouts).map { index in
                genSession(done, sets: 3, at: genDaysAgo(Double(index) * 3))
            }
            let settledPlan = generate(history: longHistory)
            for pick in settledPlan.picks where !done.contains(pick.exercise.id) {
                t.expectClose(pick.score.novelty, 0.5, "\(pick.exercise.id) is neutral once settled in")
            }
        },
    ]
)
