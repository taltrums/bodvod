import BodVodCore
import Foundation

// Logging a set by voice: what was said, read into a set, and logged into the
// right exercise.

private let voiceCatalog = ExerciseCatalog.bundled
private let voiceEpoch = Date(timeIntervalSince1970: 1_750_000_000)

private func voiceExercises(_ ids: [String]) -> [Exercise] {
    ids.compactMap { voiceCatalog.exercise(id: $0) }
}

private func heard(
    _ text: String,
    among ids: [String] = ["barbell-bench-press", "barbell-incline-bench-press", "barbell-back-squat"],
    units: UnitSystem = .metric
) -> SpokenSet {
    SpokenSetParser.parse(text, exercises: voiceExercises(ids), units: units)
}

private func voiceEntry(_ id: String, order: Int, reps: Int, kg: Double) -> ExerciseEntry {
    ExerciseEntry(
        exerciseID: id,
        order: order,
        sets: (0..<3).map { _ in SetRecord(kind: .working, reps: reps, weightKg: kg) }
    )
}

let voiceSuite = TestSuite(
    "Voice",
    [
        TestCase("the example from the how-to reads as a set") { t in
            let set = heard("Bench press, 60 kilos, 8 reps")
            t.expectEqual(set.exerciseID, "barbell-bench-press", "exercise")
            t.expectEqual(set.weightKg, 60, "weight")
            t.expectEqual(set.reps, 8, "reps")
            t.expectEqual(set.rir, nil, "no reserve said")
        },

        TestCase("numbers are placed by the words around them") { t in
            let atFor = heard("8 reps at 60")
            t.expectEqual(atFor.reps, 8, "8 reps")
            t.expectEqual(atFor.weightKg, 60, "at 60")
            t.expectEqual(atFor.exerciseID, nil, "no exercise named")

            let squat = heard("squat 100 kilos for 5, 2 in reserve")
            t.expectEqual(squat.exerciseID, "barbell-back-squat", "squat")
            t.expectEqual(squat.weightKg, 100, "weight")
            t.expectEqual(squat.reps, 5, "for 5")
            t.expectEqual(squat.rir, 2, "2 in reserve")

            let reserve = heard("60 for 8, 1 rep in reserve")
            t.expectEqual(reserve.reps, 8, "reps not taken from the reserve")
            t.expectEqual(reserve.rir, 1, "1 rep in reserve")

            let joined = heard("60kg 8")
            t.expectEqual(joined.weightKg, 60, "60kg split")
            t.expectEqual(joined.reps, 8, "bare reps after a weight")
        },

        TestCase("bare numbers: weight first unless only the first looks like reps") { t in
            let weightFirst = heard("incline bench 50 10")
            t.expectEqual(weightFirst.exerciseID, "barbell-incline-bench-press", "incline over flat")
            t.expectEqual(weightFirst.weightKg, 50, "weight")
            t.expectEqual(weightFirst.reps, 10, "reps")

            let repsFirst = heard("8, 70")
            t.expectEqual(repsFirst.reps, 8, "reps")
            t.expectEqual(repsFirst.weightKg, 70, "weight")

            let alone = heard("12")
            t.expectEqual(alone.reps, 12, "a small number alone is reps")
            t.expectEqual(alone.weightKg, nil, "and not a weight")
        },

        TestCase("numbers said as words") { t in
            let words = heard("eight reps at sixty two and a half")
            t.expectEqual(words.reps, 8, "eight")
            t.expectEqual(words.weightKg, 62.5, "sixty two and a half")

            let hundreds = heard("one hundred and two point five kilos for five")
            t.expectEqual(hundreds.weightKg, 102.5, "one hundred and two point five")
            t.expectEqual(hundreds.reps, 5, "five")
        },

        TestCase("pounds are stored as kilograms") { t in
            let said = heard("135 pounds for 10", units: .metric)
            t.expectClose(said.weightKg ?? 0, Mass.kg(fromPounds: 135), "pounds said")
            let profileUnits = heard("10 reps at 135", units: .imperial)
            t.expectClose(profileUnits.weightKg ?? 0, Mass.kg(fromPounds: 135), "profile in pounds")
        },

        TestCase("bodyweight, done, and plurals") { t in
            let pullUps = heard("pull ups 10 reps bodyweight", among: ["pull-up", "lat-pulldown"])
            t.expectEqual(pullUps.exerciseID, "pull-up", "pull ups")
            t.expectEqual(pullUps.weightKg, 0, "bodyweight")
            t.expectEqual(pullUps.reps, 10, "reps")

            let done = heard("done")
            t.expect(done.confirmsPlanned, "done logs the set as planned")
            t.expect(done.hasSetDetails, "done is enough to log")

            let curls = heard("curls 20 for 12", among: ["barbell-curl", "hammer-curl"])
            t.expectEqual(curls.exerciseID, nil, "two curls in the workout: neither picked")

            let nothing = heard("what's next")
            t.expect(!nothing.hasSetDetails, "no set in a question")
        },

        TestCase("a spoken set fills the next set and can be undone") { t in
            let bench = voiceEntry("barbell-bench-press", order: 0, reps: 8, kg: 60)
            let squat = voiceEntry("barbell-back-squat", order: 1, reps: 5, kg: 100)
            var session = WorkoutSession(startedAt: voiceEpoch, title: "Test", entries: [bench, squat])
            let exercises = voiceExercises(["barbell-bench-press", "barbell-back-squat"])

            let first = session.applySpokenSet(
                SpokenSetParser.parse("squat 110 kilos 5", exercises: exercises, units: .metric),
                catalog: voiceCatalog, at: voiceEpoch
            )
            guard case let .logged(entryID, setID, previous) = first else {
                t.fail("squat was not logged: \(first)")
                return
            }
            t.expectEqual(entryID, squat.id, "logged into the squat")
            t.expectEqual(setID, squat.sets[0].id, "its first set")
            t.expectEqual(previous, squat.sets[0], "kept what it was")
            let logged = session.entries[1].sets[0]
            t.expect(logged.isCompleted, "ticked off")
            t.expectEqual(logged.weightKg, 110, "weight said")
            t.expectEqual(logged.reps, 5, "reps said")
            t.expectEqual(logged.completedAt, voiceEpoch, "stamped")
            t.expectEqual(session.entries[0].completedSetCount, 0, "bench untouched")

            // No exercise named: the one being worked on.
            let second = session.applySpokenSet(
                SpokenSetParser.parse("4 reps", exercises: exercises, units: .metric),
                catalog: voiceCatalog, at: voiceEpoch.addingTimeInterval(120)
            )
            guard case let .logged(secondEntry, secondSet, secondPrevious) = second else {
                t.fail("second set was not logged: \(second)")
                return
            }
            t.expectEqual(secondEntry, squat.id, "still on the squat")
            t.expectEqual(session.entries[1].sets[1].reps, 4, "reps said")
            t.expectEqual(session.entries[1].sets[1].weightKg, 100, "weight kept as planned")

            session.undoSpokenSet(entryID: secondEntry, setID: secondSet, previous: secondPrevious)
            t.expectEqual(session.entries[1].sets[1], squat.sets[1], "undo puts it back")
        },

        TestCase("a set is added when the exercise has none left, and undo removes it") { t in
            var entry = voiceEntry("barbell-bench-press", order: 0, reps: 8, kg: 60)
            for index in entry.sets.indices {
                entry.sets[index].isCompleted = true
                entry.sets[index].completedAt = voiceEpoch
            }
            var session = WorkoutSession(startedAt: voiceEpoch, title: "Test", entries: [entry])
            let outcome = session.applySpokenSet(
                SpokenSet(exerciseID: "barbell-bench-press", reps: 6, weightKg: 65),
                catalog: voiceCatalog, at: voiceEpoch
            )
            guard case let .logged(entryID, setID, previous) = outcome else {
                t.fail("not logged: \(outcome)")
                return
            }
            t.expectEqual(session.entries[0].sets.count, 4, "a fourth set")
            t.expectEqual(previous, nil, "nothing to restore")
            session.undoSpokenSet(entryID: entryID, setID: setID, previous: previous)
            t.expectEqual(session.entries[0].sets.count, 3, "undo removes it")
        },

        TestCase("nothing is logged without set details or a rep-logged exercise") { t in
            let plank = ExerciseEntry(
                exerciseID: "plank", order: 0,
                sets: [SetRecord(kind: .working, durationSeconds: 60)]
            )
            var session = WorkoutSession(startedAt: voiceEpoch, title: "Test", entries: [plank])
            t.expectEqual(
                session.applySpokenSet(SpokenSet(reps: 8), catalog: voiceCatalog, at: voiceEpoch),
                .noExercise, "a plank is timed, not counted"
            )
            t.expectEqual(
                session.applySpokenSet(SpokenSet(), catalog: voiceCatalog, at: voiceEpoch),
                .nothingToLog, "nothing said"
            )
            t.expect(!session.entries[0].sets[0].isCompleted, "plank untouched")
        },
    ]
)
