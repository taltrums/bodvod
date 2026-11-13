import BodVodCore
import Foundation

// How the plan fits into a week, and into a bad day: spreading each muscle's weekly
// minimum across the sessions you train, the suggestion that follows your frequency,
// the extra rep in reserve on a rough day, and rest that stretches after a hard set.

private let planCatalog = ExerciseCatalog.bundled
private let planEpoch = Date(timeIntervalSince1970: 1_750_000_000)

private func planDaysAgo(_ days: Double) -> Date {
    planEpoch.addingTimeInterval(-days * 24 * 3600)
}

private func planSession(_ exerciseIDs: [String], sets: Int = 4, at date: Date) -> WorkoutSession {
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

private func plan(
    _ profile: UserProfile = UserProfile(),
    history: [WorkoutSession] = []
) -> GeneratedWorkout {
    WorkoutGenerator.generate(
        profile: profile, history: history, catalog: planCatalog, asOf: planEpoch
    )
}

private func suggested(
    _ profile: UserProfile, history: [WorkoutSession] = []
) -> FocusSuggestion? {
    WorkoutGenerator.suggestedFocus(
        profile: profile, history: history, catalog: planCatalog, asOf: planEpoch
    )
}

private let upperDay = [
    "barbell-bench-press", "barbell-row", "barbell-overhead-press", "pull-up",
    "dumbbell-lateral-raise", "barbell-curl", "cable-triceps-pushdown",
]
private let lowerDay = [
    "barbell-back-squat", "romanian-deadlift", "leg-press", "lying-leg-curl",
    "standing-calf-raise", "plank",
]
private let pullDay = ["barbell-row", "pull-up", "seated-cable-row", "face-pull", "barbell-curl"]
private let pushDay = [
    "barbell-bench-press", "barbell-overhead-press", "dumbbell-incline-bench-press",
    "dumbbell-lateral-raise", "cable-triceps-pushdown",
]

let planningSuite = TestSuite(
    "Planning",
    [
        // MARK: - Spreading the week

        TestCase("each session covers its share of the week, not the whole week") { t in
            func share(_ deficit: Double, _ minimum: Double, _ days: Int) -> Double {
                WorkoutGenerator.sessionShare(deficit: deficit, weeklyTarget: minimum, daysPerWeek: days)
            }
            t.expectClose(share(10, 10, 1), 10, "once a week: the whole minimum")
            t.expectClose(share(10, 10, 2), 5, "twice a week: half")
            t.expectClose(share(10, 10, 3), 3, "three times: a third, in whole sets")
            t.expectClose(share(10, 10, 4), 3, "four or more still spreads over three")
            t.expectClose(share(10, 10, 7), 3, "never thinner than a third")
            t.expectClose(share(2, 10, 4), 2, "never more than is owed")
            t.expectClose(share(5, 1.2, 4), 1, "at least a whole set")
            t.expectClose(share(0, 10, 4), 0, "nothing owed, nothing shared")
            t.expectClose(share(.nan, 10, 4), 0, "nonsense owes nothing")
        },

        TestCase("training more often spreads each session across more muscles") { t in
            func trainedMuscleCount(_ workout: GeneratedWorkout) -> Int {
                Set(workout.picks.flatMap(\.exercise.trainedMuscles)).count
            }
            let once = plan(UserProfile(sessionMinutes: 60, daysPerWeek: 1))
            let often = plan(UserProfile(sessionMinutes: 60, daysPerWeek: 4))

            t.expect(!once.isEmpty && !often.isEmpty, "both still produce a session")
            t.expect(
                trainedMuscleCount(often) >= trainedMuscleCount(once),
                "four days a week trains at least as many muscles per session: "
                    + "\(trainedMuscleCount(often)) vs \(trainedMuscleCount(once))"
            )
            t.note("once a week: " + once.picks.map(\.exercise.name).joined(separator: ", "))
            t.note("four a week: " + often.picks.map(\.exercise.name).joined(separator: ", "))
        },

        TestCase("timed and distance exercises are omitted from rep-based plans") { t in
            let exercises = planCatalog.exercises(ids: ["plank", "sled-push"])
            t.expectEqual(exercises.count, 2, "both exercises remain in the catalog")
            let workout = WorkoutGenerator.generate(
                profile: UserProfile(), history: [], catalog: ExerciseCatalog(exercises: exercises),
                asOf: planEpoch
            )
            t.expect(workout.isEmpty, "the planner will not prescribe either as reps")
        },

        TestCase("what is still owed is reported for the whole week") { t in
            // A short session covers today's shares, but the notes and shortfalls must
            // still say what the *week* is missing — not what today skipped.
            let workout = plan(UserProfile(sessionMinutes: 30, daysPerWeek: 4))
            var credited: [Muscle: Double] = [:]
            for pick in workout.picks {
                for muscle in Muscle.allCases {
                    credited[muscle, default: 0] += pick.exercise.setCredit(for: muscle)
                        * Double(pick.prescription.sets)
                }
            }
            t.expect(!workout.unmetDeficits.isEmpty, "a 30-minute session leaves the week short")
            for deficit in workout.unmetDeficits {
                let mev = VolumeLandmarks.landmarks(
                    for: deficit.muscle, experience: .intermediate
                ).mev
                t.expectClose(
                    deficit.setsShort, max(0, mev - (credited[deficit.muscle] ?? 0)),
                    tolerance: 1e-9,
                    "\(deficit.muscle.displayName) is reported against its weekly minimum"
                )
            }
        },

        // MARK: - The suggestion follows your frequency

        TestCase("the suggested split fits how often you train") { t in
            let three = suggested(UserProfile(daysPerWeek: 3))
            t.expectEqual(three?.focus, .fullBody, "three a week: full body")
            t.expect(
                three?.reason.contains("3 sessions a week") == true,
                "and it says why: \(three?.reason ?? "none")"
            )

            let afterUpper = suggested(
                UserProfile(daysPerWeek: 4),
                history: [planSession(upperDay, at: planDaysAgo(1))]
            )
            t.expectEqual(afterUpper?.focus, .lower, "four a week, upper yesterday: lower")

            let afterLower = suggested(
                UserProfile(daysPerWeek: 4),
                history: [planSession(lowerDay, at: planDaysAgo(1))]
            )
            t.expectEqual(afterLower?.focus, .upper, "four a week, lower yesterday: upper")

            let sixAfterPull = suggested(
                UserProfile(daysPerWeek: 6),
                history: [
                    planSession(pullDay, at: planDaysAgo(1)),
                    planSession(lowerDay, at: planDaysAgo(2)),
                ]
            )
            t.expectEqual(sixAfterPull?.focus, .push, "six a week, pull then legs: push")

            for days in 1...7 {
                let options = WorkoutGenerator.suggestableFoci(daysPerWeek: days)
                t.expect(!options.isEmpty, "\(days) a week has something to suggest")
            }
        },

        // MARK: - A rough day

        TestCase("a rough day leaves a rep more in reserve on every set") { t in
            func profile(feeling: Int) -> UserProfile {
                var profile = UserProfile()
                profile.readinessReports = [ReadinessReport(day: planEpoch, feeling: feeling)]
                return profile
            }
            let target = UserProfile().goal.targetRIR

            let normal = plan(profile(feeling: 3))
            t.expect(
                normal.picks.allSatisfy { abs($0.prescription.targetRIR - target) < 1e-9 },
                "a normal day aims at the goal's target"
            )
            for feeling in [1, 2] {
                let rough = plan(profile(feeling: feeling))
                t.expect(!rough.isEmpty, "feeling \(feeling) still gets a session")
                t.expect(
                    rough.picks.allSatisfy { abs($0.prescription.targetRIR - (target + 1)) < 1e-9 },
                    "feeling \(feeling): one more rep in reserve on every set"
                )
                t.expect(
                    rough.notes.contains { $0.contains("more rep in reserve") },
                    "and the plan says so"
                )
            }
            for feeling in [4, 5] {
                let good = plan(profile(feeling: feeling))
                t.expect(
                    good.picks.allSatisfy { abs($0.prescription.targetRIR - target) < 1e-9 },
                    "feeling \(feeling) does not ask for less"
                )
            }
        },

        // MARK: - Rest

        TestCase("rest stretches after a set harder than planned, never shrinks") { t in
            func rest(_ rir: Double?, target: Double = 2) -> Int {
                RestAdvice.seconds(prescribed: 120, loggedRIR: rir, targetRIR: target)
            }
            t.expectEqual(rest(2), 120, "on target: as prescribed")
            t.expectEqual(rest(1), 130, "one rep under: 10% longer, to the nearest 5 s")
            t.expectEqual(rest(0), 145, "two under: 20% longer")
            t.expectEqual(rest(0, target: 3), 155, "three under: 30% longer")
            t.expectEqual(rest(0, target: 6), 155, "capped at 30%")
            t.expectEqual(rest(4), 120, "an easy set does not shorten it")
            t.expectEqual(rest(nil), 120, "no RIR logged: as prescribed")
            t.expectEqual(rest(.nan), 120, "a nonsense RIR changes nothing")
            t.expectEqual(
                RestAdvice.seconds(prescribed: -30, loggedRIR: 0, targetRIR: 2), 0,
                "a negative rest is no rest, not a negative one"
            )
        },
    ]
)
