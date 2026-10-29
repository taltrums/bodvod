import BodVodCore
import Foundation

// In the gym: swapping an exercise, warm-up sets, supersets, logging a workout
// that already happened, and picking a workout back up after the app was closed.

private let gymCatalog = ExerciseCatalog.bundled
private let gymEpoch = Date(timeIntervalSince1970: 1_750_000_000)

private func gymExercise(_ id: String) -> Exercise? {
    gymCatalog.exercise(id: id)
}

/// An entry of `count` unlogged working sets at `kg`.
private func planned(_ id: String, order: Int, sets count: Int = 3, kg: Double = 60) -> ExerciseEntry {
    ExerciseEntry(
        exerciseID: id,
        order: order,
        sets: (0..<count).map { _ in SetRecord(kind: .working, reps: 8, weightKg: kg) }
    )
}

private func workout(_ entries: [ExerciseEntry]) -> WorkoutSession {
    WorkoutSession(startedAt: gymEpoch, title: "Test", entries: entries)
}

/// Tick off the next unlogged working set of an exercise.
private func logNext(_ entryID: UUID, in session: inout WorkoutSession) {
    guard let entry = session.entries.firstIndex(where: { $0.id == entryID }),
          let set = session.entries[entry].sets.firstIndex(where: {
              !$0.isCompleted && $0.kind != .warmup
          })
    else { return }
    session.entries[entry].sets[set].isCompleted = true
    session.entries[entry].sets[set].completedAt = gymEpoch
}

let workoutSuite = TestSuite(
    "Workout",
    [
        // MARK: - Swapping an exercise

        TestCase("stand-ins train the same muscles, and only ones you can do") { t in
            guard let bench = gymExercise("barbell-bench-press") else {
                t.fail("the catalog has a barbell bench press")
                return
            }
            var profile = UserProfile()
            profile.setExercise("dumbbell-bench-press", excluded: true)

            let options = ExerciseAlternatives.alternatives(
                to: bench, profile: profile, catalog: gymCatalog,
                excluding: ["machine-chest-press"]
            )
            t.expectEqual(options.count, 3, "three offered")
            for option in options {
                t.expect(option.id != bench.id, "\(option.name) is not the bench itself")
                t.expect(profile.permits(option), "\(option.name) is allowed")
                t.expect(option.primaryMuscles.contains(.chest), "\(option.name) trains chest")
            }
            t.expect(!options.contains { $0.id == "dumbbell-bench-press" }, "an excluded one never")
            t.expect(!options.contains { $0.id == "machine-chest-press" }, "nor one already in the workout")

            let scores = options.map { ExerciseAlternatives.similarity(bench, $0) }
            t.expectEqual(scores, scores.sorted(by: >), "closest first")

            var home = UserProfile()
            home.setAvailableEquipment(Equipment.homeGym)
            let atHome = ExerciseAlternatives.alternatives(to: bench, profile: home, catalog: gymCatalog)
            t.expect(!atHome.isEmpty, "there is something at home")
            t.expect(
                atHome.allSatisfy { $0.isAvailable(with: Equipment.homeGym) },
                "and it is all home equipment"
            )
        },

        TestCase("stand-ins leave out gear you said is missing, and keep coming") { t in
            guard let press = gymExercise("dumbbell-bench-press") else {
                t.fail("the catalog has a dumbbell bench press")
                return
            }
            let profile = UserProfile()
            let noDumbbells = ExerciseAlternatives.alternatives(
                to: press, profile: profile, catalog: gymCatalog, missing: [.dumbbell]
            )
            t.expect(!noDumbbells.isEmpty, "there is something without dumbbells")
            t.expect(
                noDumbbells.allSatisfy { !$0.equipment.contains(.dumbbell) },
                "and none of it needs dumbbells"
            )

            // Asking again, leaving out what was offered, gives something new.
            let again = ExerciseAlternatives.alternatives(
                to: press, profile: profile, catalog: gymCatalog,
                excluding: Set(noDumbbells.map(\.id)), missing: [.dumbbell]
            )
            t.expect(!again.isEmpty, "a second round has more")
            t.expect(
                Set(again.map(\.id)).isDisjoint(with: noDumbbells.map(\.id)),
                "and none of it repeats the first"
            )

            let more = ExerciseAlternatives.alternatives(
                to: press, profile: profile, catalog: gymCatalog, missing: [.dumbbell], limit: 6
            )
            t.expectEqual(Array(more.prefix(noDumbbells.count)), noDumbbells, "more starts with the same")
            t.expectEqual(press.gear.contains(.none), false, "gear never lists nothing")
        },

        TestCase("an exercise is most like itself, and alike both ways round") { t in
            guard let bench = gymExercise("barbell-bench-press"),
                  let press = gymExercise("dumbbell-bench-press"),
                  let curl = gymExercise("barbell-curl")
            else {
                t.fail("the catalog has the exercises this compares")
                return
            }
            t.expectClose(ExerciseAlternatives.similarity(bench, bench), 1, "itself")
            t.expectClose(
                ExerciseAlternatives.similarity(bench, press),
                ExerciseAlternatives.similarity(press, bench),
                "symmetric"
            )
            t.expectGreater(
                ExerciseAlternatives.similarity(bench, press),
                ExerciseAlternatives.similarity(bench, curl),
                "a dumbbell press is closer to a bench press than a curl is"
            )
        },

        TestCase("swapping keeps what was logged and moves what was not") { t in
            let bench = planned("barbell-bench-press", order: 0)
            let row = planned("barbell-row", order: 1)
            var session = workout([bench, row])

            // Nothing logged: replaced where it stood.
            let first = planned("dumbbell-bench-press", order: 0)
            t.expect(session.swapEntry(id: bench.id, with: first), "swapped")
            t.expectEqual(session.orderedEntries.map(\.exerciseID), ["dumbbell-bench-press", "barbell-row"], "in place")

            // Two of three logged: those stay, the last moves to the replacement.
            logNext(first.id, in: &session)
            logNext(first.id, in: &session)
            let second = planned("machine-chest-press", order: 0, sets: 1)
            t.expect(session.swapEntry(id: first.id, with: second), "swapped mid-exercise")
            let ordered = session.orderedEntries
            t.expectEqual(
                ordered.map(\.exerciseID),
                ["dumbbell-bench-press", "machine-chest-press", "barbell-row"],
                "the replacement follows the logged sets, and the rest move down"
            )
            t.expectEqual(ordered.first?.sets.count, 2, "only the logged sets stay")
            t.expect(ordered.first?.sets.allSatisfy(\.isCompleted) ?? false, "and they are all logged")
            t.expectEqual(Set(ordered.map(\.order)).count, 3, "no two share a place")

            t.expect(!session.swapEntry(id: UUID(), with: second), "an unknown exercise is refused")
        },

        TestCase("a swapped exercise stays in its superset") { t in
            let a = planned("barbell-bench-press", order: 0)
            let b = planned("barbell-row", order: 1)
            var session = workout([a, b])
            session.linkWithNext(a.id)
            let replacement = planned("dumbbell-bench-press", order: 0)
            session.swapEntry(id: a.id, with: replacement)
            t.expectEqual(
                session.superset(containing: b.id).map(\.exerciseID),
                ["dumbbell-bench-press", "barbell-row"],
                "still paired"
            )
        },

        // MARK: - Warm-ups

        TestCase("a heavy barbell lift builds up from the empty bar") { t in
            guard let bench = gymExercise("barbell-bench-press") else {
                t.fail("the catalog has a barbell bench press")
                return
            }
            let gear = EquipmentProfile()
            let sets = WarmUp.sets(for: bench, workingWeightKg: 100, equipment: gear)
            t.expectEqual(sets.map(\.weightKg), [gear.barbellKg, 40, 60, 80], "bar, 40%, 60%, 80%")
            t.expectEqual(
                sets.map(\.reps),
                [WarmUp.emptyBarReps] + WarmUp.barbellSteps.map(\.reps),
                "fewer reps as it gets heavier"
            )
            t.expect(sets.allSatisfy { $0.kind == .warmup && !$0.isCompleted }, "all warm-ups, none done")

            // The heaviest loadable weight at or under each step, and never a repeat of
            // the one before: a 16 kg step is the bar, which was already done.
            let light = WarmUp.sets(for: bench, workingWeightKg: 40, equipment: gear)
            t.expectEqual(light.map(\.weightKg), [20, 22.5, 30], "bar, then 24 and 32 kg rounded down")
        },

        TestCase("warm-up weights are ones your plates can make") { t in
            guard let bench = gymExercise("barbell-bench-press"),
                  let press = gymExercise("dumbbell-bench-press")
            else {
                t.fail("the catalog has the exercises this checks")
                return
            }
            // A kilogram bar with pound plates: totals are not multiples of one increment
            // from zero, which is exactly where rounding to an increment goes wrong.
            let mixed = EquipmentProfile(barbellKg: 20, plates: EquipmentProfile.standardImperialPlates)
            for set in WarmUp.sets(for: bench, workingWeightKg: 100, equipment: mixed) {
                let loadable = PlateMath.solve(
                    targetKg: set.weightKg, barKg: mixed.barbellKg, plates: mixed.plates
                )?.totalKg ?? -1
                t.expectClose(loadable, set.weightKg, "\(set.weightKg) kg can be loaded")
            }

            // A fixed dumbbell rack: only the dumbbells that exist.
            let rack = EquipmentProfile(fixedDumbbellsKg: [10, 12, 16, 20, 24, 30])
            let weights = WarmUp.sets(for: press, workingWeightKg: 30, equipment: rack).map(\.weightKg)
            t.expect(!weights.isEmpty, "the rack gets warm-ups")
            for weight in weights {
                t.expect(rack.fixedDumbbellsKg.contains(weight), "\(weight) kg is on the rack")
            }
        },

        TestCase("only heavy compound lifts get warm-ups") { t in
            guard let bench = gymExercise("barbell-bench-press"),
                  let curl = gymExercise("barbell-curl"),
                  let press = gymExercise("dumbbell-bench-press"),
                  let legPress = gymExercise("leg-press")
            else {
                t.fail("the catalog has the exercises this checks")
                return
            }
            let gear = EquipmentProfile()
            t.expect(WarmUp.sets(for: bench, workingWeightKg: 30, equipment: gear).isEmpty, "a light bench")
            t.expect(WarmUp.sets(for: curl, workingWeightKg: 50, equipment: gear).isEmpty, "a curl")
            t.expectEqual(
                WarmUp.sets(for: press, workingWeightKg: 30, equipment: gear).map(\.weightKg),
                [15, 22.5],
                "dumbbells: two steps"
            )
            t.expectEqual(
                WarmUp.sets(for: legPress, workingWeightKg: 150, equipment: gear).map(\.weightKg),
                [75, 112.5],
                "a plate-loaded machine: two steps, no bar"
            )
        },

        TestCase("only the first lift for a muscle is warmed up, and only once") { t in
            let gear = EquipmentProfile()
            var session = workout([
                planned("barbell-bench-press", order: 0, kg: 100),
                planned("dumbbell-incline-bench-press", order: 1, kg: 30),
                planned("barbell-back-squat", order: 2, kg: 120),
            ])
            session.addWarmUps(catalog: gymCatalog, equipment: gear)
            let warmUps = session.orderedEntries.map { entry in
                entry.sets.count { $0.kind == .warmup }
            }
            t.expectGreater(warmUps[0], 0, "the bench is warmed up")
            t.expectEqual(warmUps[1], 0, "the incline press after it is already warm")
            t.expectGreater(warmUps[2], 0, "the squat works other muscles, so it is warmed up")

            session.addWarmUps(catalog: gymCatalog, equipment: gear)
            t.expectEqual(
                session.orderedEntries.map { entry in entry.sets.count { $0.kind == .warmup } },
                warmUps,
                "asking again adds nothing"
            )
            t.expectEqual(
                session.orderedEntries.first?.sets.first?.kind, .warmup,
                "warm-ups come before the working sets"
            )
        },

        TestCase("an exercise already started gets no warm-ups") { t in
            var session = workout([planned("barbell-bench-press", order: 0, kg: 100)])
            let id = session.entries[0].id
            logNext(id, in: &session)
            session.addWarmUps(toEntry: id, catalog: gymCatalog, equipment: EquipmentProfile())
            t.expect(!session.entries[0].sets.contains { $0.kind == .warmup }, "none added")
        },

        TestCase("warm-ups count for nothing") { t in
            func bench(warmedUp: Bool) -> WorkoutSession {
                var session = WorkoutSession(
                    startedAt: gymEpoch.addingTimeInterval(-86_400),
                    endedAt: gymEpoch.addingTimeInterval(-82_800),
                    title: "Bench",
                    entries: [planned("barbell-bench-press", order: 0, kg: 100)]
                )
                if warmedUp {
                    session.addWarmUps(catalog: gymCatalog, equipment: EquipmentProfile())
                }
                for index in session.entries[0].sets.indices {
                    session.entries[0].sets[index].isCompleted = true
                }
                return session
            }
            let plain = bench(warmedUp: false)
            let warmed = bench(warmedUp: true)
            t.expectGreater(warmed.entries[0].sets.count { $0.kind == .warmup }, 0, "warm-ups logged")

            func chestVolume(_ session: WorkoutSession) -> Double {
                VolumeAccounting.trailingWeek(
                    sessions: [session], catalog: gymCatalog, endingAt: gymEpoch
                )[.chest] ?? 0
            }
            func heaviest(_ session: WorkoutSession) -> Double {
                RecordDetector.records(in: [session], catalog: gymCatalog)
                    .first { $0.kind == .heaviestWeight }?.value ?? 0
            }
            t.expectGreater(chestVolume(plain), 0, "the bench counts toward chest")
            t.expectClose(chestVolume(warmed), chestVolume(plain), "the same weekly volume")
            t.expectClose(heaviest(warmed), heaviest(plain), "and the same records")
        },

        // MARK: - Supersets

        TestCase("a superset alternates, and rests after the round") { t in
            let a = planned("barbell-bench-press", order: 0)
            let b = planned("barbell-row", order: 1)
            let c = planned("barbell-curl", order: 2)
            var session = workout([a, b, c])

            t.expect(session.linkWithNext(a.id), "paired")
            t.expectEqual(session.supersetLabel(for: b.id), "A", "lettered")
            t.expectEqual(session.supersetLabel(for: c.id), nil, "the third is on its own")

            logNext(a.id, in: &session)
            t.expectEqual(session.nextInSuperset(after: a.id)?.id, b.id, "bench, then straight to the row")
            logNext(b.id, in: &session)
            t.expectEqual(session.nextInSuperset(after: b.id)?.id, nil, "round done: rest")
            logNext(a.id, in: &session)
            t.expectEqual(session.nextInSuperset(after: a.id)?.id, b.id, "and round two")
            t.expectEqual(session.nextInSuperset(after: c.id)?.id, nil, "not in a superset: rest")
        },

        TestCase("a superset of three, and one with more sets than its partner") { t in
            let a = planned("barbell-bench-press", order: 0, sets: 3)
            let b = planned("barbell-row", order: 1, sets: 1)
            let c = planned("barbell-curl", order: 2, sets: 3)
            var session = workout([a, b, c])
            session.linkWithNext(a.id)
            session.linkWithNext(b.id)
            t.expectEqual(session.superset(containing: c.id).count, 3, "three together")

            logNext(a.id, in: &session)
            t.expectEqual(session.nextInSuperset(after: a.id)?.id, b.id, "A to B")
            logNext(b.id, in: &session)
            t.expectEqual(session.nextInSuperset(after: b.id)?.id, c.id, "B to C")
            logNext(c.id, in: &session)
            t.expectEqual(session.nextInSuperset(after: c.id)?.id, nil, "round over")

            // The row had one set. Now the bench and curls alternate without it.
            logNext(a.id, in: &session)
            t.expectEqual(session.nextInSuperset(after: a.id)?.id, c.id, "skips the finished row")
        },

        TestCase("removing an exercise leaves its partner on its own") { t in
            let a = planned("barbell-bench-press", order: 0)
            let b = planned("barbell-row", order: 1)
            let c = planned("barbell-curl", order: 2)
            var session = workout([a, b, c])
            session.linkWithNext(a.id)
            session.linkWithNext(b.id)
            session.removeEntry(id: c.id)
            session.dissolveLoneSupersets()
            t.expectEqual(session.superset(containing: a.id).count, 2, "a pair is still a superset")
            session.removeEntry(id: b.id)
            session.dissolveLoneSupersets()
            t.expectEqual(session.supersetLabel(for: a.id), nil, "one left is not")
        },

        TestCase("a routine saved before warming up keeps only the working sets") { t in
            var session = workout([planned("barbell-bench-press", order: 0, sets: 3, kg: 100)])
            session.addWarmUps(catalog: gymCatalog, equipment: EquipmentProfile())
            t.expectGreater(session.entries[0].sets.count, 3, "warm-ups were added")

            let template = WorkoutTemplate.capturing(session, name: "Bench", createdAt: gymEpoch)
            t.expectEqual(template.items.first?.sets, 3, "three sets, not the warm-ups too")
            t.expectEqual(template.items.first?.reps, 8, "and the working reps, not the empty bar's")
        },

        TestCase("taking one out of a pair leaves no superset of one") { t in
            let a = planned("barbell-bench-press", order: 0)
            let b = planned("barbell-row", order: 1)
            var session = workout([a, b])
            session.linkWithNext(a.id)
            session.unlinkSuperset(b.id)
            t.expect(session.entries.allSatisfy { $0.supersetGroup == nil }, "both are on their own")
            t.expect(!session.linkWithNext(b.id), "the last exercise has nothing after it")
        },

        TestCase("two supersets that meet become one") { t in
            let entries = (0..<4).map { planned("barbell-row", order: $0) }
            var session = workout(entries)
            session.linkWithNext(entries[0].id)
            session.linkWithNext(entries[2].id)
            t.expectEqual(session.supersetLabel(for: entries[2].id), "B", "two supersets")
            session.linkWithNext(entries[1].id)
            t.expectEqual(session.superset(containing: entries[3].id).count, 4, "now one of four")
        },

        TestCase("the warm-up explanation quotes the ramp the app uses") { t in
            let text = InfoLibrary.content(
                for: .warmUps, profile: UserProfile(), recovery: .default
            ).allText
            for step in WarmUp.barbellSteps + WarmUp.shortSteps {
                let quoted = "\(Int((step.fraction * 100).rounded()))% × \(step.reps)"
                t.expect(text.contains(quoted), "\(quoted) is in it")
            }
            t.expect(text.contains("× \(WarmUp.emptyBarReps)"), "the empty bar")
            t.expect(text.contains("\(WarmUp.restSeconds) s"), "the rest after each")

            let rest = InfoLibrary.content(for: .rest, profile: UserProfile(), recovery: .default)
            t.expect(
                rest.allText.contains("\(WarmUp.restSeconds) seconds"),
                "the rest explanation agrees"
            )
        },

        // MARK: - A past workout

        TestCase("a past workout is planned from what came before it") { t in
            guard let bench = gymExercise("barbell-bench-press") else {
                t.fail("the catalog has a barbell bench press")
                return
            }
            let past = gymEpoch.addingTimeInterval(-10 * 86_400)
            var later = WorkoutSession(
                startedAt: gymEpoch.addingTimeInterval(-2 * 86_400),
                endedAt: gymEpoch.addingTimeInterval(-2 * 86_400 + 3600),
                title: "Later",
                entries: [planned("barbell-bench-press", order: 0, kg: 100)]
            )
            for index in later.entries[0].sets.indices {
                later.entries[0].sets[index].isCompleted = true
                later.entries[0].sets[index].completedAt = later.startedAt
            }

            let then = ProgressionEngine.prescribe(
                exercise: bench, history: [later], profile: UserProfile(),
                catalog: gymCatalog, asOf: past
            )
            let now = ProgressionEngine.prescribe(
                exercise: bench, history: [later], profile: UserProfile(),
                catalog: gymCatalog, asOf: gymEpoch
            )
            t.expectEqual(then.reason, .noHistory, "ten days ago, the later bench had not happened")
            t.expect(now.reason != .noHistory, "today it has")
        },

        // MARK: - The workout in progress, after the app was closed

        TestCase("a workout left for a while comes back as it was") { t in
            var session = workout([
                planned("barbell-bench-press", order: 0),
                planned("barbell-row", order: 1),
            ])
            logNext(session.entries[0].id, in: &session)
            let saved = ActiveWorkout(
                session: session,
                missingGear: [.flatBench],
                swappedOut: ["machine-chest-press"],
                savedAt: gymEpoch
            )

            let later = gymEpoch.addingTimeInterval(ActiveWorkout.longBreak - 60)
            t.expectEqual(
                ActiveWorkout.restore(saved, history: [], now: later), .resume(saved),
                "it is put back with its swaps and missing gear, and nothing is asked"
            )
            t.expectEqual(
                ActiveWorkout.restore(saved, history: [], now: gymEpoch.addingTimeInterval(-600)),
                .resume(saved),
                "a clock wound back counts as no time away"
            )

            // Started and left before the first set: you went to the rack.
            let unstarted = ActiveWorkout(
                session: workout([planned("barbell-bench-press", order: 0)]), savedAt: gymEpoch
            )
            t.expectEqual(
                ActiveWorkout.restore(unstarted, history: [], now: gymEpoch.addingTimeInterval(60)),
                .resume(unstarted),
                "one with nothing logged yet comes back too"
            )
        },

        TestCase("a rest still running comes back on its exercise, and one that is over does not") { t in
            var session = workout([
                planned("barbell-bench-press", order: 0),
                planned("barbell-row", order: 1),
            ])
            let bench = session.entries[0].id
            logNext(bench, in: &session)
            let rest = RestPeriod(
                entryID: bench, endsAt: gymEpoch.addingTimeInterval(120), seconds: 120
            )
            let saved = ActiveWorkout(session: session, rest: rest, savedAt: gymEpoch)

            guard case let .resume(soon) = ActiveWorkout.restore(
                saved, history: [], now: gymEpoch.addingTimeInterval(45)
            ) else {
                t.fail("a workout left 45 seconds is put back")
                return
            }
            t.expectEqual(soon.rest, rest, "still counting, on the bench press")

            guard case let .resume(later) = ActiveWorkout.restore(
                saved, history: [], now: gymEpoch.addingTimeInterval(600)
            ) else {
                t.fail("a workout left ten minutes is put back")
                return
            }
            t.expect(later.rest == nil, "a rest that ran out while away is not shown as one")
            t.expectEqual(later.session, session, "and nothing else changes")

            var orphaned = saved
            orphaned.rest?.entryID = UUID()
            guard case let .resume(stray) = ActiveWorkout.restore(
                orphaned, history: [], now: gymEpoch.addingTimeInterval(45)
            ) else {
                t.fail("a workout left 45 seconds is put back")
                return
            }
            t.expect(stray.rest == nil, "a rest for an exercise no longer there has nowhere to show")
        },

        TestCase("a workout left overnight still comes back with every set, and asks") { t in
            var session = workout([
                planned("barbell-bench-press", order: 0),
                planned("barbell-row", order: 1),
            ])
            let bench = session.entries[0].id
            logNext(bench, in: &session)
            logNext(bench, in: &session)
            session.entries[0].sets[1].completedAt = gymEpoch.addingTimeInterval(600)
            let left = gymEpoch.addingTimeInterval(900)
            let saved = ActiveWorkout(session: session, savedAt: left)

            let nextMorning = gymEpoch.addingTimeInterval(14 * 3600)
            guard case let .resume(back) = ActiveWorkout.restore(
                saved, history: [], now: nextMorning
            ) else {
                t.fail("a workout left fourteen hours is put back, not ended")
                return
            }
            t.expectEqual(back.session, session, "every set logged, and every one still to do")
            t.expectEqual(back.leftAt, left, "and it knows when it was left, to ask")

            // Closed again before answering: still asks, about the same break.
            var resaved = back
            resaved.savedAt = nextMorning
            guard case let .resume(again) = ActiveWorkout.restore(
                resaved, history: [], now: nextMorning.addingTimeInterval(60)
            ) else {
                t.fail("put back again")
                return
            }
            t.expectEqual(again.leftAt, left, "the question outlives another relaunch")

            // "Save as it was" ends it at the last set, not this morning.
            let stood = back.asItStood
            t.expectEqual(stood.id, session.id, "the same workout")
            t.expectEqual(
                stood.endedAt, gymEpoch.addingTimeInterval(600),
                "ended when the last set was logged, not when it was found"
            )
            t.expectEqual(stood.entries.count, 1, "the exercise never started is left out")
            t.expectEqual(stood.entries.first?.sets.count, 2, "and only the sets done are kept")
            t.expect(stood.sessionRPE == nil, "nobody was asked how hard it was")
        },

        TestCase("a past workout saved as it was keeps its own length") { t in
            let started = gymEpoch.addingTimeInterval(-3 * 86_400)
            var session = WorkoutSession(
                startedAt: started, title: "Past", entries: [planned("barbell-bench-press", order: 0)]
            )
            logNext(session.entries[0].id, in: &session)
            let saved = ActiveWorkout(session: session, pastWorkoutMinutes: 45, savedAt: gymEpoch)

            guard case let .resume(back) = ActiveWorkout.restore(
                saved, history: [], now: gymEpoch.addingTimeInterval(86_400)
            ) else {
                t.fail("a past workout left a day is put back")
                return
            }
            t.expectEqual(back.pastWorkoutMinutes, 45, "still a past workout")
            t.expectEqual(
                back.asItStood.endedAt, started.addingTimeInterval(45 * 60),
                "it lasted the 45 minutes it was given"
            )
        },

        TestCase("nothing but you ends a workout, however long it is left") { t in
            // Nothing but a warm-up done, then a week away.
            var warmedUp = workout([planned("barbell-bench-press", order: 0)])
            warmedUp.entries[0].sets.insert(
                SetRecord(kind: .warmup, reps: 10, weightKg: 20, isCompleted: true, completedAt: gymEpoch),
                at: 0
            )
            let aWeekLater = gymEpoch.addingTimeInterval(7 * 86_400)
            let warm = ActiveWorkout(session: warmedUp, savedAt: gymEpoch)
            guard case let .resume(back) = ActiveWorkout.restore(warm, history: [], now: aWeekLater) else {
                t.fail("a week-old workout with only a warm-up done is put back")
                return
            }
            t.expectEqual(back.session, warmedUp, "warm-up and all")

            // Started and never touched.
            let untouched = ActiveWorkout(
                session: workout([planned("barbell-bench-press", order: 0)]), savedAt: gymEpoch
            )
            guard case .resume = ActiveWorkout.restore(untouched, history: [], now: aWeekLater) else {
                t.fail("an untouched workout is put back too")
                return
            }

            // The one exception: finished and in history, with the app closed before the
            // saved copy was cleared.
            var session = workout([planned("barbell-bench-press", order: 0)])
            logNext(session.entries[0].id, in: &session)
            let finished = session.finished(at: gymEpoch.addingTimeInterval(1800), sessionRPE: 7)
            let leftover = ActiveWorkout(session: session, savedAt: gymEpoch)
            t.expectEqual(
                ActiveWorkout.restore(leftover, history: [finished], now: gymEpoch.addingTimeInterval(60)),
                .discard,
                "one already in history is not put back to be finished twice"
            )
        },

        TestCase("finishing keeps only the sets done") { t in
            var session = workout([
                planned("barbell-bench-press", order: 0),
                planned("barbell-row", order: 1),
            ])
            logNext(session.entries[0].id, in: &session)
            let ended = gymEpoch.addingTimeInterval(3600)
            let finished = session.finished(at: ended, sessionRPE: 8)
            t.expectEqual(finished.endedAt, ended, "ended when it was finished")
            t.expectEqual(finished.sessionRPE, 8, "with how hard it was")
            t.expectEqual(finished.entries.map(\.exerciseID), ["barbell-bench-press"], "the row was never started")
            t.expect(
                finished.entries.allSatisfy { $0.sets.allSatisfy(\.isCompleted) },
                "no set left undone"
            )
        },
    ]
)
