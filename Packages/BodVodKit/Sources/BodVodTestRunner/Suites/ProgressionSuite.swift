import BodVodCore
import Foundation

// Fixtures.

private let progBench = Exercise(
    id: "prog-bench",
    name: "Prog Bench Press",
    pattern: .horizontalPush,
    mechanics: .compound,
    loadStyle: .barbell,
    equipment: [.barbell, .flatBench],
    contributions: [
        .init(muscle: .chest, fraction: 1.0, role: .primary),
        .init(muscle: .triceps, fraction: 0.5, role: .secondary),
    ]
)

private let progSquat = Exercise(
    id: "prog-squat",
    name: "Prog Squat",
    pattern: .squat,
    mechanics: .compound,
    loadStyle: .barbell,
    equipment: [.barbell, .squatRack],
    contributions: [.init(muscle: .quads, fraction: 1.0, role: .primary)]
)

private let progDumbbellPress = Exercise(
    id: "prog-db-press",
    name: "Prog Dumbbell Press",
    pattern: .horizontalPush,
    mechanics: .compound,
    loadStyle: .dumbbellPair,
    equipment: [.dumbbell, .flatBench],
    contributions: [.init(muscle: .chest, fraction: 1.0, role: .primary)]
)

private let progPushUp = Exercise(
    id: "prog-push-up",
    name: "Prog Push-Up",
    pattern: .horizontalPush,
    mechanics: .compound,
    loadStyle: .bodyweight,
    equipment: [.none],
    contributions: [.init(muscle: .chest, fraction: 1.0, role: .primary)]
)

private let progCatalog = ExerciseCatalog(
    exercises: [progBench, progSquat, progDumbbellPress, progPushUp]
)

private let now = Date(timeIntervalSince1970: 1_750_000_000)
private func hoursAgo(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
private func daysAgo(_ days: Double) -> Date { hoursAgo(days * 24) }

/// A session of identical working sets.
private func logged(
    _ exerciseID: String,
    sets: Int,
    reps: Int,
    weightKg: Double,
    rir: Double?,
    at date: Date
) -> WorkoutSession {
    let records = (0..<sets).map { _ in
        SetRecord(
            kind: .working, reps: reps, weightKg: weightKg, rir: rir,
            isCompleted: true, completedAt: date
        )
    }
    return WorkoutSession(
        startedAt: date,
        endedAt: date.addingTimeInterval(3600),
        entries: [ExerciseEntry(exerciseID: exerciseID, order: 0, sets: records)]
    )
}

private func prescribe(
    _ exercise: Exercise,
    history: [WorkoutSession],
    profile: UserProfile = UserProfile()
) -> Prescription {
    ProgressionEngine.prescribe(
        exercise: exercise, history: history, profile: profile,
        catalog: progCatalog, asOf: now
    )
}

let progressionSuite = TestSuite(
    "Progression",
    [
        // MARK: - No history

        TestCase("with no history, no weight is invented") { t in
            let p = prescribe(progBench, history: [])
            t.expectEqual(p.reason, .noHistory, "reason")
            t.expect(p.weightKg == nil, "a starting load must not be guessed at")
            t.expect(p.changeFromLastKg == nil, "nothing to compare against")
            t.expectEqual(p.sets, 3, "a sensible default set count")
            t.expectEqual(p.reps, p.repRange.midpoint, "aim for the middle of the range")
            t.expectEqual(p.repRange.min, 6, "hypertrophy goal ∩ compound exercise")
            t.expectEqual(p.repRange.max, 12)
        },

        // MARK: - The double-progression ladder

        TestCase("top of the range with reps to spare earns the load") { t in
            // 3×12 at 100 kg with 3 in reserve: the range is finished and there was
            // headroom, so the plate goes on and reps reset to the bottom.
            let history = [logged("prog-bench", sets: 3, reps: 12, weightKg: 100, rir: 3, at: daysAgo(3))]
            let p = prescribe(progBench, history: history)

            t.expectEqual(p.reason, .earnedIncrease, "reason")
            t.expect(p.isIncrease, "load went up")
            t.expectClose(p.weightKg ?? -1, 102.5, tolerance: 0.0001, "2.5% of 100, snapped")
            t.expectClose(p.changeFromLastKg ?? -1, 2.5, tolerance: 0.0001, "reported change")
            t.expectEqual(p.reps, 6, "reps reset to the bottom of the range")
            t.expect(p.reason.isProgress, "and it reads as progress")
        },

        TestCase("top of the range with nothing left only earns a repeat") { t in
            // Same 3×12 at 100 kg, but taken to failure. The reps are there, the
            // headroom is not — this is the case a spreadsheet gets wrong.
            let history = [logged("prog-bench", sets: 3, reps: 12, weightKg: 100, rir: 0, at: daysAgo(3))]
            let p = prescribe(progBench, history: history)

            t.expectEqual(p.reason, .consolidate, "reason")
            t.expectClose(p.weightKg ?? -1, 100, tolerance: 0.0001, "same load")
            t.expectClose(p.changeFromLastKg ?? -1, 0, tolerance: 0.0001, "no change")
            t.expectEqual(p.reps, 12, "repeat the top of the range")
            t.expect(!p.isIncrease && !p.isDecrease, "neither up nor down")
        },

        TestCase("inside the range, an easy session earns a rep") { t in
            let history = [logged("prog-bench", sets: 3, reps: 8, weightKg: 100, rir: 3, at: daysAgo(3))]
            let p = prescribe(progBench, history: history)

            t.expectEqual(p.reason, .repProgression, "reason")
            t.expectEqual(p.reps, 9, "one more rep")
            t.expectClose(p.weightKg ?? -1, 100, tolerance: 0.0001, "at the same load")
        },

        TestCase("inside the range and on target means repeat, not progress") { t in
            // RIR exactly at target is not headroom, so nothing is earned. Requiring
            // a margin keeps set-to-set noise in a subjective estimate from flipping
            // the decision every session.
            let history = [logged("prog-bench", sets: 3, reps: 8, weightKg: 100, rir: 1.5, at: daysAgo(3))]
            let p = prescribe(progBench, history: history)

            t.expectEqual(p.reason, .consolidate, "reason")
            t.expectEqual(p.reps, 8, "same reps")
            t.expectClose(p.weightKg ?? -1, 100, tolerance: 0.0001, "same load")
        },

        TestCase("falling short of the range takes the load off") { t in
            let history = [logged("prog-bench", sets: 3, reps: 4, weightKg: 100, rir: 0, at: daysAgo(3))]
            let p = prescribe(progBench, history: history)

            t.expectEqual(p.reason, .backOff, "reason")
            t.expect(p.isDecrease, "load came down")
            t.expectClose(p.weightKg ?? -1, 95, tolerance: 0.0001, "5% off, snapped")
            t.expectEqual(p.reps, 6, "back to the bottom of the range")
        },

        TestCase("the weakest set is what counts, not the best one") { t in
            // 12, 12, then 6. Three sets of 8 and one of 5 is not finishing the
            // range, and rewarding the top set is how people stall.
            let mixed = WorkoutSession(
                startedAt: daysAgo(3),
                endedAt: daysAgo(3).addingTimeInterval(3600),
                entries: [
                    ExerciseEntry(
                        exerciseID: "prog-bench", order: 0,
                        sets: [12, 12, 6].map { reps in
                            SetRecord(
                                kind: .working, reps: reps, weightKg: 100, rir: 3,
                                isCompleted: true, completedAt: daysAgo(3)
                            )
                        }
                    )
                ]
            )
            let p = prescribe(progBench, history: [mixed])
            t.expect(p.reason != .earnedIncrease, "a 6 in the last set is not a finished range")
            t.expectEqual(p.reason, .repProgression, "it was easy, so take a rep")
            t.expectEqual(p.reps, 7, "from the weakest set, not the best")
        },

        // MARK: - Unrecorded RIR

        TestCase("progress still happens without RIR, just through the range") { t in
            // Finishing the range earns the load even with no RIR logged.
            let finished = [logged("prog-bench", sets: 3, reps: 12, weightKg: 100, rir: nil, at: daysAgo(3))]
            t.expectEqual(
                prescribe(progBench, history: finished).reason, .earnedIncrease,
                "completing the range is enough"
            )

            // But mid-range with no RIR earns nothing early: there is no evidence it
            // was easy, and an early rep needs that evidence.
            let midRange = [logged("prog-bench", sets: 3, reps: 8, weightKg: 100, rir: nil, at: daysAgo(3))]
            t.expectEqual(
                prescribe(progBench, history: midRange).reason, .consolidate,
                "no RIR is not evidence of headroom"
            )
        },

        // MARK: - Loadability

        TestCase("a jump bigger than earned becomes a rep instead") { t in
            // A bare 20 kg bar: 2.5% is 0.5 kg, but the smallest jump is 2.5 kg —
            // a 12.5% increase. Taking it is how a linear program stalls someone in
            // three weeks, so the rep goes on instead and the plate waits.
            let history = [logged("prog-bench", sets: 3, reps: 12, weightKg: 20, rir: 3, at: daysAgo(3))]
            let p = prescribe(progBench, history: history)

            t.expectEqual(p.reason, .incrementTooCoarse, "reason")
            t.expectClose(p.weightKg ?? -1, 20, tolerance: 0.0001, "load unchanged")
            t.expectEqual(p.reps, 13, "a rep past the range top, deliberately")
        },

        TestCase("running out of dumbbells is reported, not ignored") { t in
            let rack = UserProfile(
                equipment: EquipmentProfile(fixedDumbbellsKg: [10, 15, 20])
            )
            let history = [
                logged("prog-db-press", sets: 3, reps: 12, weightKg: 20, rir: 3, at: daysAgo(3))
            ]
            let p = prescribe(progDumbbellPress, history: history, profile: rack)

            t.expectEqual(p.reason, .atEquipmentCeiling, "reason")
            t.expectClose(p.weightKg ?? -1, 20, tolerance: 0.0001, "the heaviest you own")
            t.expectGreater(p.reps, 12, "keep progressing on reps")
        },

        TestCase("no prescribed weight is ever unloadable") { t in
            // The rule from Units.swift: the progression engine refuses to prescribe
            // a weight that cannot be loaded. Snapping a prescription must be a
            // no-op, or the number came from somewhere it should not have.
            let profile = UserProfile()
            let cases: [(Exercise, Double, Int, Double)] = [
                (progBench, 100, 12, 3), (progBench, 47.5, 8, 0), (progBench, 22.5, 4, 0),
                (progBench, 137.5, 12, 2), (progSquat, 60, 10, 1), (progSquat, 185, 5, 0),
                (progDumbbellPress, 22.5, 12, 3), (progDumbbellPress, 30, 6, 0),
            ]
            for (exercise, weight, reps, rir) in cases {
                let history = [
                    logged(exercise.id, sets: 3, reps: reps, weightKg: weight, rir: rir, at: daysAgo(4))
                ]
                let p = prescribe(exercise, history: history, profile: profile)
                guard let prescribed = p.weightKg else {
                    t.fail("\(exercise.id) at \(weight) produced no weight")
                    continue
                }
                let snapped = PlateMath.nearestLoadable(
                    targetKg: prescribed, style: exercise.loadStyle, profile: profile.equipment
                )
                t.expectClose(
                    snapped ?? -1, prescribed, tolerance: 0.0001,
                    "\(exercise.id) prescribed an unloadable \(prescribed)"
                )
                t.expect(prescribed > 0 && prescribed.isFinite, "\(prescribed) is a real weight")
            }
        },

        // MARK: - Bodyweight

        TestCase("bodyweight work progresses on reps and never past the range") { t in
            let history = [
                logged("prog-push-up", sets: 3, reps: 20, weightKg: 0, rir: 3, at: daysAgo(3))
            ]
            let p = prescribe(progPushUp, history: history)

            t.expect(p.weightKg == nil, "a push-up has no weight to prescribe")
            t.expectEqual(p.reason, .repProgression, "reason")
            // Unlike loaded work, reps are allowed past the range: there is no plate
            // to add once you can do 20 push-ups.
            t.expectEqual(p.reps, 21, "reps keep climbing")
            t.expectGreater(p.reps, p.repRange.max, "past the nominal range, by design")

            let hard = [
                logged("prog-push-up", sets: 3, reps: 20, weightKg: 0, rir: 0, at: daysAgo(3))
            ]
            t.expectEqual(
                prescribe(progPushUp, history: hard).reason, .consolidate,
                "taken to failure, so repeat"
            )
        },

        // MARK: - Deload triggers

        TestCase("deload triggers on systemic fatigue") { t in
            let wrecked = FatigueState(
                muscle: [:], systemic: 0.80, joint: [:], asOf: now
            )
            let d = Deload.recommendation(
                for: progBench, fatigue: wrecked, weeklyVolume: [:], profile: UserProfile()
            )
            t.expect(d.isRecommended, "0.80 is past the 0.75 threshold")
            t.expectEqual(d.reason, .deloadFatigue, "reason")
            t.expect(d.loadMultiplier < 1.0, "load comes down a little")
            t.expect(d.volumeMultiplier < d.loadMultiplier, "and volume comes down a lot")

            // Just under the threshold does nothing.
            let tired = FatigueState(muscle: [:], systemic: 0.70, joint: [:], asOf: now)
            t.expect(
                !Deload.recommendation(
                    for: progBench, fatigue: tired, weeklyVolume: [:], profile: UserProfile()
                ).isRecommended,
                "a hard session alone is not a deload"
            )
        },

        TestCase("deload triggers on volume past MRV, for primaries only") { t in
            let fresh = FatigueState(muscle: [:], systemic: 0.1, joint: [:], asOf: now)
            let profile = UserProfile()

            // Chest is a primary of the bench press. Intermediate MRV is 22.
            let buried = Deload.recommendation(
                for: progBench, fatigue: fresh, weeklyVolume: [.chest: 30], profile: profile
            )
            t.expect(buried.isRecommended, "30 sets of chest is past MRV")
            t.expectEqual(buried.reason, .deloadVolume, "reason")
            t.expectClose(buried.loadMultiplier, 1.0, "volume overshot, so load is left alone")
            t.expect(buried.volumeMultiplier < 1.0, "volume takes the cut")

            // Triceps is only a secondary. Burying it is a reason to stop doing
            // triceps work, not a reason to stop benching.
            let secondaryBuried = Deload.recommendation(
                for: progBench, fatigue: fresh, weeklyVolume: [.triceps: 40], profile: profile
            )
            t.expect(!secondaryBuried.isRecommended, "a buried secondary does not stop the lift")

            // Under MRV is fine.
            t.expect(
                !Deload.recommendation(
                    for: progBench, fatigue: fresh, weeklyVolume: [.chest: 18], profile: profile
                ).isRecommended,
                "18 sets is inside MRV"
            )
        },

        TestCase("a beginner's MRV is lower than an advanced lifter's") { t in
            let fresh = FatigueState(muscle: [:], systemic: 0.1, joint: [:], asOf: now)
            let volume: [Muscle: Double] = [.chest: 17]

            // 17 sets is past a beginner's scaled MRV but inside an advanced one.
            t.expect(
                Deload.recommendation(
                    for: progBench, fatigue: fresh, weeklyVolume: volume,
                    profile: UserProfile(experience: .beginner)
                ).isRecommended,
                "17 sets buries a beginner"
            )
            t.expect(
                !Deload.recommendation(
                    for: progBench, fatigue: fresh, weeklyVolume: volume,
                    profile: UserProfile(experience: .advanced)
                ).isRecommended,
                "an advanced lifter absorbs it"
            )
        },

        TestCase("a deload beats every upward rule") { t in
            // Bench finished at the top of the range a week ago — normally an
            // increase. But a very heavy leg session four hours ago means systemic
            // fatigue says no, and no must win.
            let history = [
                logged("prog-bench", sets: 3, reps: 12, weightKg: 100, rir: 3, at: daysAgo(7)),
                logged("prog-squat", sets: 20, reps: 8, weightKg: 150, rir: 0, at: hoursAgo(4)),
            ]
            let p = prescribe(progBench, history: history)

            t.expectEqual(p.reason, .deloadFatigue, "the deload overrides the earned increase")
            t.expect(!p.isIncrease, "load did not go up")
            t.expect((p.weightKg ?? .infinity) <= 100.0001, "a deload never raises the load")
            t.expect(p.sets < 3, "and cuts volume, got \(p.sets)")
            t.expectGreater(p.targetRIR, UserProfile().goal.targetRIR, "further from failure")
            t.note("deloaded to \(p.summary())")
        },

        // MARK: - History selection

        TestCase("the most recent performance wins") { t in
            let history = [
                logged("prog-bench", sets: 3, reps: 5, weightKg: 60, rir: 0, at: daysAgo(30)),
                logged("prog-bench", sets: 3, reps: 12, weightKg: 100, rir: 3, at: daysAgo(3)),
                logged("prog-bench", sets: 3, reps: 5, weightKg: 70, rir: 0, at: daysAgo(20)),
            ]
            guard let last = ProgressionEngine.lastPerformance(
                of: "prog-bench", in: history, before: now
            ) else {
                t.fail("expected a last performance")
                return
            }
            t.expectClose(last.topSetWeightKg, 100, "the recent session, not the heaviest history")
            t.expectEqual(last.minReps, 12)
            t.expectClose(last.meanRIR ?? -1, 3, "RIR averaged")
            t.expectEqual(last.setCount, 3)
        },

        TestCase("warmups, pending sets, and the future are all ignored") { t in
            let session = WorkoutSession(
                startedAt: daysAgo(3),
                endedAt: daysAgo(3).addingTimeInterval(3600),
                entries: [
                    ExerciseEntry(
                        exerciseID: "prog-bench", order: 0,
                        sets: [
                            SetRecord(kind: .warmup, reps: 10, weightKg: 40, rir: 5,
                                      isCompleted: true, completedAt: daysAgo(3)),
                            SetRecord(kind: .working, reps: 12, weightKg: 100, rir: 3,
                                      isCompleted: true, completedAt: daysAgo(3)),
                            SetRecord(kind: .working, reps: 0, weightKg: 100, rir: nil,
                                      isCompleted: false),
                        ]
                    )
                ]
            )
            guard let last = ProgressionEngine.lastPerformance(
                of: "prog-bench", in: [session], before: now
            ) else {
                t.fail("expected a last performance")
                return
            }
            t.expectEqual(last.setCount, 1, "only the completed working set counts")
            t.expectEqual(last.minReps, 12, "the warmup's 10 reps are not the constraint")
            t.expectClose(last.topSetWeightKg, 100, "nor its 40 kg")

            // A session logged after the date being asked about must not leak in.
            let future = [logged("prog-bench", sets: 3, reps: 12, weightKg: 200, rir: 3, at: daysAgo(-5))]
            t.expect(
                ProgressionEngine.lastPerformance(of: "prog-bench", in: future, before: now) == nil,
                "next week's session has not happened yet"
            )

            // Another exercise's history is not this exercise's.
            t.expect(
                ProgressionEngine.lastPerformance(of: "prog-squat", in: [session], before: now) == nil,
                "history is per exercise"
            )
        },

        TestCase("last time reads back as the sets were done") { t in
            func set(_ reps: Int, _ kg: Double) -> SetRecord {
                SetRecord(kind: .working, reps: reps, weightKg: kg, rir: 2,
                          isCompleted: true, completedAt: daysAgo(3))
            }
            func summary(_ sets: [SetRecord], tracksWeight: Bool = true) -> String? {
                let session = WorkoutSession(
                    startedAt: daysAgo(3), endedAt: daysAgo(3).addingTimeInterval(3600),
                    entries: [ExerciseEntry(exerciseID: "prog-bench", order: 0, sets: sets)]
                )
                return ProgressionEngine.lastPerformance(of: "prog-bench", in: [session], before: now)?
                    .setsSummary(tracksWeight: tracksWeight, units: .metric)
            }
            t.expectEqual(summary([set(8, 80), set(8, 80), set(7, 80)]), "80 kg × 8, 8, 7")
            t.expectEqual(
                summary([set(8, 80), set(8, 80), set(10, 75)]), "80 kg × 8, 8 · 75 kg × 10",
                "a drop in weight starts a new group"
            )
            t.expectEqual(
                summary([set(8, 80), set(10, 75), set(8, 80)]), "80 kg × 8 · 75 kg × 10 · 80 kg × 8",
                "groups keep the order the sets were done in"
            )
            t.expectEqual(summary([set(12, 0), set(10, 0)]), "12, 10 reps", "unloaded is reps only")
            t.expectEqual(summary([set(15, 20)], tracksWeight: false), "15 reps", "no weight to show")
        },

        // MARK: - Rest and presentation

        TestCase("rest scales with the training goal") { t in
            let history = [logged("prog-squat", sets: 3, reps: 8, weightKg: 100, rir: 2, at: daysAgo(3))]
            let strength = prescribe(
                progSquat, history: history, profile: UserProfile(goal: .strength)
            )
            let hypertrophy = prescribe(
                progSquat, history: history, profile: UserProfile(goal: .hypertrophy)
            )
            let endurance = prescribe(
                progSquat, history: history, profile: UserProfile(goal: .endurance)
            )

            t.expectGreater(strength.restSeconds, hypertrophy.restSeconds, "heavy work rests longer")
            t.expectGreater(hypertrophy.restSeconds, endurance.restSeconds, "endurance rests less")
            for p in [strength, hypertrophy, endurance] {
                t.expect(p.restSeconds >= 15, "rest is never absurd: \(p.restSeconds)")
            }

            // Strength also wants more reps in reserve than hypertrophy.
            t.expectGreater(strength.targetRIR, hypertrophy.targetRIR, "strength stays further out")
        },

        // MARK: - Templates

        TestCase("a template supplies the shape and the engine supplies the load") { t in
            // The central design decision. Freezing weights into a template would cap
            // your progress at whatever you could lift when you wrote it.
            let history = [
                logged("prog-bench", sets: 3, reps: 12, weightKg: 100, rir: 3, at: daysAgo(3))
            ]
            let template = WorkoutTemplate(
                name: "Bench day",
                // Deliberately different from what the engine will decide, so it is
                // visible which one won.
                items: [TemplateItem(exerciseID: "prog-bench", order: 0, sets: 5, reps: 20)],
                createdAt: daysAgo(30)
            )

            let session = template.instantiate(
                profile: UserProfile(), history: history, catalog: progCatalog, asOf: now
            )

            guard let entry = session.entries.first else {
                t.fail("no entry produced")
                return
            }
            t.expectEqual(entry.sets.count, 5, "the template decides how many sets")
            t.expectEqual(entry.sets.first?.reps, 6, "but the engine decides the reps")
            t.expectClose(
                entry.sets.first?.weightKg ?? -1, 102.5, tolerance: 0.0001,
                "and the load, from today's history rather than the template"
            )
            t.expectEqual(session.origin, .template(templateID: template.id), "origin recorded")
            t.expectEqual(session.title, "Bench day", "named after the routine")
            t.expectEqual(session.completedSetCount, 0, "nothing starts logged")
        },

        TestCase("a template falls back to its own reps with no history") { t in
            // With nothing logged the engine declines to invent a load, so the
            // template's stored rep target is the only guidance there is.
            let template = WorkoutTemplate(
                name: "First session",
                items: [TemplateItem(exerciseID: "prog-bench", order: 0, sets: 3, reps: 10)],
                createdAt: now
            )
            let session = template.instantiate(
                profile: UserProfile(), history: [], catalog: progCatalog, asOf: now
            )
            t.expectEqual(session.entries.first?.sets.first?.reps, 10, "the template's reps")
            t.expectClose(
                session.entries.first?.sets.first?.weightKg ?? -1, 0,
                "and no load, as with any first session"
            )
        },

        TestCase("a template skips what is no longer available") { t in
            // Routines rot: equipment gets sold, muscles get injured.
            let template = WorkoutTemplate(
                name: "Mixed",
                items: [
                    TemplateItem(exerciseID: "prog-bench", order: 0),
                    TemplateItem(exerciseID: "prog-push-up", order: 1),
                    TemplateItem(exerciseID: "no-such-exercise", order: 2),
                ],
                createdAt: now
            )

            let bodyweightOnly = UserProfile(equipment: .bodyweightOnly)
            let session = template.instantiate(
                profile: bodyweightOnly, history: [], catalog: progCatalog, asOf: now
            )

            t.expectEqual(session.entries.count, 1, "only the push-up survives")
            t.expectEqual(session.entries.first?.exerciseID, "prog-push-up")
            // Order is renumbered densely rather than leaving a gap where the bench was.
            t.expectEqual(session.entries.first?.order, 0, "order stays dense")
        },

        TestCase("capturing a session records what was done, not what was planned") { t in
            // Five sets prescribed, four performed. The routine should say four.
            let session = WorkoutSession(
                startedAt: daysAgo(1),
                endedAt: now,
                entries: [
                    ExerciseEntry(
                        exerciseID: "prog-bench", order: 0,
                        sets: (0..<5).map { index in
                            SetRecord(
                                kind: .working, reps: 8, weightKg: 100, rir: 1,
                                isCompleted: index < 4,
                                completedAt: index < 4 ? daysAgo(1) : nil
                            )
                        }
                    )
                ]
            )

            let template = WorkoutTemplate.capturing(session, name: "Bench", createdAt: now)
            t.expectEqual(template.items.count, 1, "one exercise")
            t.expectEqual(template.items.first?.sets, 4, "four sets, not the five prescribed")
            t.expectEqual(template.name, "Bench", "named")
        },

        TestCase("template names and sizes are bounded") { t in
            let blank = WorkoutTemplate(name: "   ", items: [], createdAt: now)
            t.expectEqual(blank.name, "Untitled", "blank names get a fallback")

            let long = WorkoutTemplate(
                name: String(repeating: "x", count: 500), items: [], createdAt: now
            )
            t.expect(
                long.name.count <= WorkoutTemplate.maximumNameLength,
                "name bounded, got \(long.name.count)"
            )

            let many = WorkoutTemplate(
                name: "Everything",
                items: (0..<50).map { TemplateItem(exerciseID: "prog-bench", order: $0) },
                createdAt: now
            )
            t.expect(
                many.items.count <= WorkoutTemplate.maximumItems,
                "items bounded, got \(many.items.count)"
            )
            // Renumbered densely regardless of the input ordering.
            t.expectEqual(many.items.map(\.order), Array(0..<many.items.count), "order dense")

            let bounded = TemplateItem(exerciseID: "prog-bench", order: 0, sets: 999, reps: 999)
            t.expect(bounded.sets <= 20, "sets bounded, got \(bounded.sets)")
            t.expect(bounded.reps <= 100, "reps bounded, got \(bounded.reps)")
        },

        TestCase("every reason explains itself") { t in
            for reason in ProgressionReason.allCases {
                t.expect(!reason.displayName.isEmpty, "\(reason.rawValue) has no display name")
                t.expect(!reason.explanation.isEmpty, "\(reason.rawValue) has no explanation")
            }
            // Only the two forward-moving reasons read as progress.
            t.expect(ProgressionReason.earnedIncrease.isProgress, "loading up is progress")
            t.expect(ProgressionReason.repProgression.isProgress, "a rep is progress")
            t.expect(!ProgressionReason.deloadFatigue.isProgress, "a deload is not")
            t.expect(!ProgressionReason.backOff.isProgress, "backing off is not")
            t.expect(!ProgressionReason.noHistory.isProgress, "nor is a first session")
        },

        TestCase("prescriptions format and round-trip") { t in
            let history = [logged("prog-bench", sets: 3, reps: 12, weightKg: 100, rir: 3, at: daysAgo(3))]
            let p = prescribe(progBench, history: history)

            t.expectEqual(p.summary(in: .metric), "3 × 6 @ 102.5 kg", "metric summary")
            t.expect(p.summary(in: .imperial).contains("lb"), "imperial summary uses pounds")

            let bodyweight = prescribe(
                progPushUp,
                history: [logged("prog-push-up", sets: 3, reps: 20, weightKg: 0, rir: 3, at: daysAgo(3))]
            )
            t.expectEqual(bodyweight.summary(), "3 × 21", "no weight, no @ clause")

            let data = try JSONEncoder().encode(p)
            let decoded = try JSONDecoder().decode(Prescription.self, from: data)
            t.expectEqual(decoded.reason, p.reason, "reason survives")
            t.expectClose(decoded.weightKg ?? -1, p.weightKg ?? -2, tolerance: 1e-12, "weight survives")
            t.expectEqual(decoded.reps, p.reps, "reps survive")
            t.expectEqual(decoded.sets, p.sets, "sets survive")
        },

        TestCase("a load that is no longer achievable is snapped down") { t in
            // You logged 60 kg dumbbells at a gym whose rack went that high. This
            // rack stops at 50. Holding the load verbatim would prescribe a weight
            // that does not exist, which the engine promises never to do.
            let smallRack = UserProfile(
                equipment: EquipmentProfile(dumbbellIncrementKg: 2.5, dumbbellMaxKg: 50)
            )
            let history = [
                logged("prog-db-press", sets: 3, reps: 8, weightKg: 60, rir: 1.5, at: daysAgo(3))
            ]
            let p = prescribe(progDumbbellPress, history: history, profile: smallRack)

            guard let weight = p.weightKg else {
                t.fail("expected a weight")
                return
            }
            t.expect(weight <= 50.0001, "must not exceed the rack, got \(weight)")
            let snapped = PlateMath.nearestLoadable(
                targetKg: weight, style: .dumbbellPair, profile: smallRack.equipment
            )
            t.expectClose(snapped ?? -1, weight, tolerance: 0.0001, "and must be loadable")
        },

        TestCase("a lift logged at zero load is not progressed from") { t in
            // Corrupt history, or someone recording "bar only" as 0. Carrying that
            // zero forward would prescribe 0 kg, which reads as "lift nothing" — so
            // the engine asks for a starting load instead of inventing one.
            let history = [
                logged("prog-bench", sets: 3, reps: 8, weightKg: 0, rir: 1.5, at: daysAgo(3))
            ]
            let p = prescribe(progBench, history: history)
            t.expect(p.weightKg == nil, "no weight rather than a zero, got \(p.weightKg ?? -1)")
            t.expectEqual(p.reason, .noHistory, "there is no usable load history")

            // A bodyweight lift at zero load is entirely normal and must still work.
            let pushUps = [
                logged("prog-push-up", sets: 3, reps: 15, weightKg: 0, rir: 3, at: daysAgo(3))
            ]
            let bodyweight = prescribe(progPushUp, history: pushUps)
            t.expectEqual(bodyweight.reason, .repProgression, "push-ups are unaffected")
            t.expectEqual(bodyweight.reps, 16, "and still progress")
        },

        TestCase("prescriptions are always sane, whatever the history") { t in
            // A sweep over plausible and implausible histories. Nothing here should
            // produce a zero-set prescription, a negative rep count, or a NaN.
            let profile = UserProfile()
            for reps in [0, 1, 4, 8, 12, 20, 40] {
                for rir in [0.0, 1.5, 3.0, 5.0] {
                    for weight in [0.0, 2.5, 47.5, 100.0, 250.0] {
                        let history = [
                            logged("prog-bench", sets: 3, reps: reps, weightKg: weight,
                                   rir: rir, at: daysAgo(3))
                        ]
                        let p = prescribe(progBench, history: history, profile: profile)
                        t.expect(p.sets >= 1, "sets \(p.sets) for \(reps)r@\(weight)")
                        t.expect(p.reps >= 1, "reps \(p.reps) for \(reps)r@\(weight)")
                        t.expect(p.restSeconds >= 15, "rest \(p.restSeconds)")
                        if let w = p.weightKg {
                            t.expect(w.isFinite && w > 0, "weight \(w) for \(reps)r@\(weight)")
                        }
                        if let change = p.changeFromLastKg {
                            t.expect(change.isFinite, "change \(change)")
                        }
                    }
                }
            }
        },
    ]
)
