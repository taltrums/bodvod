import BodVodCore
import Foundation

// A focus narrows *which* exercises are eligible; choosing among them is still the
// generator's ordinary work. Tested against the real catalog, like the generator,
// because the question is whether 193 real exercises get filed where a lifter would
// file them.

private let focusCatalog = ExerciseCatalog.bundled
private let focusEpoch = Date(timeIntervalSince1970: 1_750_000_000)

private func focusDaysAgo(_ days: Double) -> Date {
    focusEpoch.addingTimeInterval(-days * 24 * 3600)
}

/// A session of hard working sets, for tiring and paying off a set of muscles.
private func focusSession(_ exerciseIDs: [String], sets: Int = 4, at date: Date) -> WorkoutSession {
    WorkoutSession(
        startedAt: date,
        endedAt: date.addingTimeInterval(3600),
        entries: exerciseIDs.enumerated().map { index, id in
            ExerciseEntry(
                exerciseID: id,
                order: index,
                sets: (0..<sets).map { _ in
                    SetRecord(
                        kind: .working, reps: 8, weightKg: 60, rir: 1,
                        isCompleted: true, completedAt: date
                    )
                }
            )
        },
        bodyweightKg: 78
    )
}

private func focused(
    _ focus: WorkoutFocus,
    profile: UserProfile = UserProfile(),
    history: [WorkoutSession] = []
) -> GeneratedWorkout {
    WorkoutGenerator.generate(
        profile: profile, history: history, catalog: focusCatalog,
        asOf: focusEpoch, focus: focus
    )
}

private func suggestion(
    profile: UserProfile = UserProfile(),
    history: [WorkoutSession] = []
) -> FocusSuggestion? {
    WorkoutGenerator.suggestedFocus(
        profile: profile, history: history, catalog: focusCatalog, asOf: focusEpoch
    )
}

private let pushDay = [
    "barbell-bench-press", "barbell-overhead-press", "dumbbell-incline-bench-press",
    "dumbbell-lateral-raise", "cable-triceps-pushdown",
]
private let pullDay = [
    "barbell-row", "pull-up", "seated-cable-row", "face-pull", "barbell-curl",
]
private let legDay = [
    "barbell-back-squat", "romanian-deadlift", "leg-press", "lying-leg-curl",
    "standing-calf-raise", "bulgarian-split-squat",
]

private func isUpperOnly(_ exercise: Exercise) -> Bool {
    exercise.primaryMuscles.allSatisfy {
        [BodyRegion.chest, .back, .shoulders, .arms].contains($0.region)
    } && !isLowerOnly(exercise)
}

private func isLowerOnly(_ exercise: Exercise) -> Bool {
    exercise.primaryMuscles.allSatisfy { $0.region == .legs || $0 == .lowerBack }
        && !exercise.primaryMuscles.allSatisfy { $0 == .lowerBack }
}

let focusSuite = TestSuite(
    "Focus",
    [
        // MARK: - Filing

        TestCase("exercises are filed where a lifter would file them") { t in
            let expectations: [(id: String, into: [WorkoutFocus], notInto: [WorkoutFocus])] = [
                ("barbell-bench-press", [.push, .chest, .upper], [.pull, .legs, .lower, .arms]),
                ("barbell-row", [.pull, .back, .upper], [.push, .legs, .lower, .chest]),
                ("barbell-back-squat", [.legs, .lower], [.push, .pull, .upper]),
                // Deadlifts go on leg day; rack pulls, with traps, on pull day.
                ("conventional-deadlift", [.legs, .lower], [.pull, .back, .upper]),
                ("rack-pull", [.pull, .back, .upper], [.legs, .push]),
                // Mixed primaries: push work, but neither a chest nor an arms exercise.
                ("close-grip-bench-press", [.push, .upper], [.chest, .arms, .pull]),
                ("dumbbell-lateral-raise", [.push, .shoulders, .upper], [.pull, .legs]),
                ("face-pull", [.pull, .shoulders, .upper], [.push]),
                ("barbell-curl", [.pull, .arms, .upper], [.push, .legs]),
                ("cable-triceps-pushdown", [.push, .arms, .upper], [.pull]),
                ("standing-calf-raise", [.legs, .lower], [.upper, .push]),
                ("plank", [.core, .lower], [.legs, .upper, .push, .pull]),
                // Quads and chest together: nothing narrower than full body.
                ("burpee", [], WorkoutFocus.allCases.filter(\.narrowsSelection)),
            ]

            for row in expectations {
                guard let exercise = focusCatalog.exercise(id: row.id) else {
                    t.fail("\(row.id) is missing from the catalog")
                    continue
                }
                for focus in row.into {
                    t.expect(focus.includes(exercise), "\(row.id) belongs in \(focus.displayName)")
                }
                for focus in row.notInto {
                    t.expect(!focus.includes(exercise), "\(row.id) is not \(focus.displayName) work")
                }
            }

            t.expect(
                focusCatalog.exercises.allSatisfy {
                    WorkoutFocus.auto.includes($0) && WorkoutFocus.fullBody.includes($0)
                },
                "Auto and Full Body exclude nothing"
            )
        },

        // MARK: - Generation

        TestCase("every narrowing focus builds a session that keeps to its muscles") { t in
            for focus in WorkoutFocus.allCases where focus.narrowsSelection {
                let workout = focused(focus)
                t.expect(!workout.isEmpty, "\(focus.displayName) gets a workout on a full gym")
                for pick in workout.picks {
                    t.expect(
                        focus.includes(pick.exercise),
                        "\(focus.displayName) picked \(pick.exercise.id)"
                    )
                }
                t.expect(
                    workout.notes.first?.hasPrefix("Focus: \(focus.displayName)") == true,
                    "\(focus.displayName) says what it was built around"
                )
                t.note(
                    "\(focus.displayName): "
                        + workout.picks.map(\.exercise.name).joined(separator: ", ")
                )
            }
        },

        TestCase("Auto is exactly the unfocused generator") { t in
            let plain = WorkoutGenerator.generate(
                profile: UserProfile(), history: [], catalog: focusCatalog, asOf: focusEpoch
            )
            let auto = focused(.auto)

            t.expectEqual(
                auto.picks.map(\.exercise.id), plain.picks.map(\.exercise.id),
                "same exercises"
            )
            t.expectEqual(auto.notes, plain.notes, "same notes, and no focus note")
            t.expectEqual(auto.focus, .auto)
            t.expectEqual(auto.title, GeneratedWorkout.title(for: auto.picks), "named from its picks")
        },

        TestCase("a focused session is named after its focus") { t in
            for focus in [WorkoutFocus.push, .legs, .chest, .fullBody] {
                let workout = focused(focus)
                t.expectEqual(workout.title, focus.displayName)
                t.expectEqual(workout.session().title, focus.displayName, "and so is the logged session")
            }
        },

        TestCase("full body trains both halves, even the day after legs") { t in
            for history in [[], [focusSession(legDay, sets: 5, at: focusDaysAgo(1))]] {
                let workout = focused(.fullBody, history: history)
                let upper = workout.picks.filter { isUpperOnly($0.exercise) }.count
                let lower = workout.picks.filter { isLowerOnly($0.exercise) }.count
                let label = history.isEmpty ? "cold start" : "after a leg day"

                t.expectGreater(upper, 0, "\(label): an upper-body exercise")
                t.expectGreater(lower, 0, "\(label): a lower-body exercise")
                t.note(
                    "\(label): " + workout.picks.map(\.exercise.name).joined(separator: ", ")
                )
            }
        },

        TestCase("a narrow focus stops a muscle at the per-session ceiling") { t in
            // A long session is where an arms day would otherwise pile on curls.
            let profile = UserProfile(sessionMinutes: 120)
            for focus in [WorkoutFocus.arms, .shoulders, .chest] {
                let workout = focused(focus, profile: profile)
                var direct: [Muscle: Int] = [:]
                for pick in workout.picks {
                    for muscle in pick.exercise.primaryMuscles {
                        direct[muscle, default: 0] += pick.prescription.sets
                    }
                }
                for (muscle, sets) in direct {
                    t.expect(
                        Double(sets) <= WorkoutGenerator.focusedSessionSetCap,
                        "\(focus.displayName): \(muscle.displayName) got \(sets) direct sets"
                    )
                }
                // Ended by the ceiling rather than the clock or the exercise cap.
                if workout.estimatedMinutes < 120,
                   workout.picks.count < WorkoutGenerator.maximumExercises
                {
                    t.expect(
                        workout.notes.contains { $0.hasPrefix("Stopped at") },
                        "\(focus.displayName) explains stopping short of the time budget"
                    )
                }
            }
        },

        TestCase("a focus with nothing eligible explains itself instead of guessing") { t in
            // Chest excluded for an injury: nothing that trains it is permitted at all.
            let profile = UserProfile(excludedMuscles: [.chest, .upperChest])
            let workout = focused(.chest, profile: profile)

            t.expect(workout.isEmpty, "no chest workout without the chest")
            t.expect(
                workout.notes.contains { $0.hasPrefix("No chest exercises match") },
                "says why: \(workout.notes)"
            )
            t.expect(!focused(.legs, profile: profile).isEmpty, "other foci are unaffected")
        },

        TestCase("a declared rest day beats any focus") { t in
            let profile = UserProfile(
                readinessReports: [ReadinessReport(day: focusEpoch, feeling: 1, isRestDay: true)]
            )
            t.expect(focused(.push, profile: profile).isEmpty, "no push day on a rest day")
            t.expect(suggestion(profile: profile) == nil, "and no suggestion either")
        },

        TestCase("shortfalls are reported for the focus's own muscles only") { t in
            // Twenty minutes cannot cover a week's push minimum, so push work is still
            // owed — while legs, untouched on purpose, must not be reported.
            let workout = focused(.push, profile: UserProfile(sessionMinutes: 20))
            let push = WorkoutFocus.push.muscles ?? []
            t.expectGreater(workout.unmetDeficits.count, 0, "a short push day leaves push work owed")
            t.expect(
                workout.unmetDeficits.allSatisfy { push.contains($0.muscle) },
                "only push muscles reported: "
                    + workout.unmetDeficits.map { $0.muscle.displayName }.joined(separator: ", ")
            )
        },

        TestCase("on-device suggestions only see exercises inside the focus") { t in
            let candidates = WorkoutGenerator.personalizationCandidates(
                profile: UserProfile(), history: [], catalog: focusCatalog,
                asOf: focusEpoch, focus: .pull
            )
            t.expect(!candidates.isEmpty, "there are pull alternatives")
            t.expect(
                candidates.allSatisfy { WorkoutFocus.pull.includes($0) },
                "and every one is pull work"
            )
        },

        // MARK: - Suggestion

        TestCase("the suggested split rotates away from what was just trained") { t in
            // Six days a week, so the suggestion chooses between push, pull, and legs.
            let sixDays = UserProfile(daysPerWeek: 6)
            let afterPull = suggestion(profile: sixDays, history: [
                focusSession(pullDay, at: focusDaysAgo(1)),
                focusSession(legDay, at: focusDaysAgo(2)),
            ])
            t.expectEqual(afterPull?.focus, .push, "pull yesterday, legs the day before")

            let afterPush = suggestion(
                profile: sixDays, history: [focusSession(pushDay, at: focusDaysAgo(1))]
            )
            t.expect(afterPush != nil, "something is suggested")
            t.expect(afterPush?.focus != .push, "not push the day after push")

            let afterLegs = suggestion(profile: sixDays, history: [
                focusSession(legDay, at: focusDaysAgo(1)),
                focusSession(pushDay, at: focusDaysAgo(2)),
            ])
            t.expectEqual(afterLegs?.focus, .pull, "legs yesterday, push the day before")

            if let reason = afterPull?.reason {
                t.expect(reason.contains("% recovered"), "the reason says why: \(reason)")
            }
        },

        TestCase("the suggestion ignores muscles excluded for injury") { t in
            // With every push muscle excluded there is nothing to suggest pushing.
            let profile = UserProfile(
                daysPerWeek: 6, excludedMuscles: WorkoutFocus.push.muscles ?? []
            )
            let suggested = suggestion(profile: profile)
            t.expect(suggested != nil, "pull or legs is still suggested")
            t.expect(suggested?.focus != .push, "never push with push muscles excluded")
        },
    ]
)
