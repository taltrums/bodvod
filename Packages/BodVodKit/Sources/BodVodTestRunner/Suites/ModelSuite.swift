import BodVodCore
import Foundation

let modelSuite = TestSuite(
    "Model",
    [
        TestCase("every muscle has a region and a recovery half-life") { t in
            for muscle in Muscle.allCases {
                t.expect(!muscle.displayName.isEmpty, "\(muscle.rawValue) has no display name")
                t.expectGreater(
                    muscle.defaultRecoveryHalfLifeHours, 0,
                    "\(muscle.rawValue) half-life"
                )
            }
            // The display list drives the heatmap; a muscle missing from it would
            // simply never be shown to you.
            t.expectEqual(
                Set(Muscle.displayOrdered), Set(Muscle.allCases),
                "displayOrdered must cover every muscle"
            )
            t.expectEqual(
                Muscle.displayOrdered.count, Muscle.allCases.count,
                "displayOrdered must not contain duplicates"
            )
        },

        TestCase("larger muscles recover more slowly than smaller ones") { t in
            let large = Muscle.quads.defaultRecoveryHalfLifeHours
            let small = Muscle.biceps.defaultRecoveryHalfLifeHours
            t.expectGreater(large, small, "quads should out-last biceps")
        },

        TestCase("fat-loss goal is available and persists in the profile") { t in
            let goal = TrainingGoal.fatLoss
            t.expect(TrainingGoal.allCases.contains(goal), "goal picker includes fat loss")
            t.expectEqual(goal.rawValue, "fat_loss", "stable saved value")
            t.expectEqual(goal.displayName, "Fat Loss")
            t.expectEqual(goal.preferredRepRange, RepRange(min: 8, max: 12))
            t.expectClose(goal.targetRIR, 2.0)
            t.expectClose(goal.compoundPreference, 0.75)
            t.expectClose(goal.restMultiplier, 0.85)

            let encoded = try JSONEncoder().encode(UserProfile(goal: goal))
            let restored = try JSONDecoder().decode(UserProfile.self, from: encoded)
            t.expectEqual(restored.goal, goal, "profile round-trip")
        },

        TestCase("every equipment case has a name and category") { t in
            for equipment in Equipment.allCases {
                t.expect(
                    !equipment.displayName.isEmpty,
                    "\(equipment.rawValue) has no display name"
                )
            }
            // A piece of gear missing from every category would be invisible in
            // the equipment picker, so it could never be enabled.
            let categorised = Set(
                EquipmentCategory.allCases.flatMap { category in
                    Equipment.allCases.filter { $0.category == category }
                }
            )
            t.expectEqual(categorised.count, Equipment.allCases.count, "categorised equipment")
        },

        TestCase("push and pull patterns are classified") { t in
            t.expectEqual(MovementPattern.horizontalPush.axis, .push)
            t.expectEqual(MovementPattern.verticalPull.axis, .pull)
            t.expectEqual(MovementPattern.squat.axis, .neutral, "squats are neither")
            t.expect(MovementPattern.hinge.isLowerBody, "hinge is lower body")
            t.expect(!MovementPattern.horizontalPush.isLowerBody, "pressing is not lower body")
            t.expect(MovementPattern.antiExtension.isCore, "planks are core")
        },

        TestCase("weights convert without drift") { t in
            // 100 kg is 220.462 lb; the round trip must be lossless enough that
            // repeated unit toggling never mutates stored data.
            t.expectClose(Mass.pounds(fromKg: 100), 220.462262, tolerance: 0.0001)
            t.expectClose(Mass.kg(fromPounds: 220.462262), 100, tolerance: 0.0001)

            let original = 82.5
            let roundTripped = Mass.kg(fromPounds: Mass.pounds(fromKg: original))
            t.expectClose(roundTripped, original, tolerance: 1e-9, "round trip")

            t.expectClose(Mass.display(60, in: .metric), 60)
            t.expectClose(Mass.display(45.359237, in: .imperial), 100, tolerance: 0.0001)
        },

        TestCase("weight rounding respects real-world increments") { t in
            t.expectClose(Mass.round(61.3, toNearest: 2.5), 62.5, tolerance: 0.001)
            t.expectClose(Mass.round(61.0, toNearest: 2.5), 60.0, tolerance: 0.001)

            // Rounding *down* is the default for prescriptions: overshooting a
            // target costs you the set, undershooting costs almost nothing.
            t.expectClose(Mass.roundDown(64.9, toNearest: 2.5), 62.5, tolerance: 0.001)
            t.expectClose(Mass.roundDown(65.0, toNearest: 2.5), 65.0, tolerance: 0.001)

            // A zero or negative increment must not divide by zero.
            t.expectClose(Mass.round(61.3, toNearest: 0), 61.3, tolerance: 0.001)
            t.expectClose(Mass.roundDown(61.3, toNearest: -1), 61.3, tolerance: 0.001)
        },

        TestCase("weights format without trailing noise") { t in
            t.expectEqual(Mass.formatted(60, in: .metric), "60 kg")
            t.expectEqual(Mass.formatted(62.5, in: .metric), "62.5 kg")
            t.expectEqual(Mass.formatted(62.5, in: .metric, includeUnit: false), "62.5")
            t.expectEqual(Mass.formatted(Mass.kg(fromPounds: 135), in: .imperial), "135 lb")
        },

        TestCase("warmup sets are excluded from volume") { t in
            let warmup = SetRecord(
                kind: .warmup, reps: 10, weightKg: 40, isCompleted: true)
            let working = SetRecord(
                kind: .working, reps: 10, weightKg: 100, isCompleted: true)
            let pending = SetRecord(
                kind: .working, reps: 10, weightKg: 100, isCompleted: false)

            t.expectClose(warmup.volumeLoadKg, 0, "warmups must not count")
            t.expectClose(working.volumeLoadKg, 1000, "10 × 100 kg")
            t.expectClose(pending.volumeLoadKg, 0, "incomplete sets must not count")
        },

        TestCase("effort derives from reps in reserve") { t in
            t.expectClose(SetRecord(rir: 0).effort, 1.0, "failure is maximal effort")
            t.expectClose(SetRecord(rir: 2.5).effort, 0.5, "2.5 RIR is halfway")
            // Unrecorded RIR assumes 2, the middle of the productive range.
            t.expectClose(SetRecord(rir: nil).effort, 0.6, "default assumption")
            // Nothing may fall outside 0.1...1, or downstream fatigue maths breaks.
            t.expectClose(SetRecord(rir: 20).effort, 0.1, "clamped at the floor")
        },

        TestCase("PR eligibility excludes warmups and drop sets") { t in
            t.expect(SetKind.working.eligibleForPR, "working sets count")
            t.expect(SetKind.amrap.eligibleForPR, "AMRAP counts")
            t.expect(!SetKind.warmup.eligibleForPR, "warmups do not count")
            t.expect(
                !SetKind.dropSet.eligibleForPR,
                "drop sets are pre-fatigued, so they are not real records"
            )
        },

        TestCase("session totals ignore in-progress and warmup work") { t in
            let entry = ExerciseEntry(
                exerciseID: "barbell-bench-press",
                order: 0,
                sets: [
                    SetRecord(kind: .warmup, reps: 10, weightKg: 40, isCompleted: true),
                    SetRecord(kind: .working, reps: 8, weightKg: 80, isCompleted: true),
                    SetRecord(kind: .working, reps: 8, weightKg: 80, isCompleted: true),
                    SetRecord(kind: .working, reps: 8, weightKg: 80, isCompleted: false),
                ]
            )
            let session = WorkoutSession(startedAt: Date(), entries: [entry])

            t.expectClose(session.totalVolumeLoadKg, 1280, "2 completed working sets only")
            t.expectEqual(session.completedSetCount, 3, "includes the warmup as completed")
            t.expectEqual(session.completedSets.count, 2, "but volume-bearing sets exclude it")
            t.expectEqual(entry.completedWorkingSets.count, 2)
            t.expect(!entry.isFinished, "one set still pending")
            t.expect(session.isInProgress, "no end date yet")
            t.expectClose(entry.topSetWeightKg ?? 0, 80, "top set")
        },

        TestCase("rep range prescription intersects goal with exercise limits") { t in
            let deadlift = Exercise(
                id: "test-deadlift",
                name: "Test Deadlift",
                pattern: .hinge,
                mechanics: .compound,
                loadStyle: .barbell,
                equipment: [.barbell],
                contributions: [.init(muscle: .hamstrings, fraction: 1.0, role: .primary)]
            )
            let curl = Exercise(
                id: "test-curl",
                name: "Test Curl",
                pattern: .elbowFlexion,
                mechanics: .isolation,
                loadStyle: .dumbbellPair,
                equipment: [.dumbbell],
                contributions: [.init(muscle: .biceps, fraction: 1.0, role: .primary)]
            )

            // An endurance goal wants 12–20 reps, but a hinge tops out at 8. The
            // exercise's physical limit must win, or you get sets of 20 deadlifts.
            let endurance = UserProfile(goal: .endurance)
            let hingeRange = endurance.repRange(for: deadlift)
            t.expect(
                hingeRange.max <= 8,
                "endurance goal must not push a hinge past 8 reps, got \(hingeRange.description)"
            )

            // Where the ranges do overlap, the intersection is used.
            let curlRange = endurance.repRange(for: curl)
            t.expectEqual(curlRange.min, 12, "endurance floor")
            t.expectEqual(curlRange.max, 20, "endurance ceiling")

            let strength = UserProfile(goal: .strength)
            let strengthCurl = strength.repRange(for: curl)
            t.expectEqual(strengthCurl.min, 8, "curls do not drop below 8 even for strength")
        },

        TestCase("profile blocks exercises it should block") { t in
            let dumbbellPress = Exercise(
                id: "test-db-press",
                name: "Test DB Press",
                pattern: .horizontalPush,
                mechanics: .compound,
                loadStyle: .dumbbellPair,
                equipment: [.dumbbell, .flatBench],
                contributions: [.init(muscle: .chest, fraction: 1.0, role: .primary)]
            )

            let noGear = UserProfile(equipment: .bodyweightOnly)
            t.expect(!noGear.permits(dumbbellPress), "no dumbbells means no dumbbell press")

            let fullGym = UserProfile()
            t.expect(fullGym.permits(dumbbellPress), "full gym permits it")

            let excludedByID = UserProfile(excludedExerciseIDs: ["test-db-press"])
            t.expect(!excludedByID.permits(dumbbellPress), "explicit exclusion wins")

            let shoulderInjury = UserProfile(excludedMuscles: [.chest])
            t.expect(!shoulderInjury.permits(dumbbellPress), "injured muscle blocks the exercise")

            // Skill gating: one level of reach is allowed, two is not.
            let advanced = Exercise(
                id: "test-advanced",
                name: "Test Advanced",
                pattern: .verticalPush,
                mechanics: .compound,
                loadStyle: .bodyweight,
                equipment: [.none],
                contributions: [.init(muscle: .frontDelts, fraction: 1.0, role: .primary)],
                skill: .advanced
            )
            t.expect(
                !UserProfile(experience: .beginner).permits(advanced),
                "beginner should not be shown an advanced movement"
            )
            t.expect(
                UserProfile(experience: .intermediate).permits(advanced),
                "intermediate may reach one level up"
            )
        },

        TestCase("equipment profile reports achievable increments") { t in
            let standard = EquipmentProfile()
            // Lightest plate is 1.25 kg, and plates load in pairs.
            t.expectClose(standard.smallestBarbellIncrementKg, 2.5, "standard barbell increment")
            t.expectClose(
                standard.smallestIncrementKg(for: .barbell), 2.5, tolerance: 0.001, "barbell")
            t.expectClose(
                standard.smallestIncrementKg(for: .cable), 5, tolerance: 0.001, "cable stack")
            t.expectClose(
                standard.smallestIncrementKg(for: .bodyweight), 0, tolerance: 0.001,
                "unloadable bodyweight has no increment"
            )

            // A fixed dumbbell rack's increment is the gap between rungs, not a
            // configured guess.
            let fixedRack = EquipmentProfile(fixedDumbbellsKg: [10, 12, 14, 16, 20, 24])
            t.expectClose(
                fixedRack.smallestIncrementKg(for: .dumbbellPair), 2, tolerance: 0.001,
                "smallest gap on the rack"
            )

            // A profile with no plates must degrade to a sane default, not zero.
            let empty = EquipmentProfile(plates: [])
            t.expectClose(empty.smallestBarbellIncrementKg, 2.5, "fallback increment")
        },

        TestCase("set credit distinguishes growth from fatigue") { t in
            let benchPress = Exercise(
                id: "test-bench",
                name: "Test Bench",
                pattern: .horizontalPush,
                mechanics: .compound,
                loadStyle: .barbell,
                equipment: [.barbell, .flatBench],
                contributions: [
                    .init(muscle: .chest, fraction: 1.0, role: .primary),
                    .init(muscle: .triceps, fraction: 0.5, role: .secondary),
                    .init(muscle: .abs, fraction: 0.3, role: .stabiliser),
                ]
            )
            t.expectClose(benchPress.setCredit(for: .chest), 1.0, "primary gets full credit")
            t.expectClose(benchPress.setCredit(for: .triceps), 0.5, "secondary gets partial")
            // Bracing your abs under a bar is not ab training, but it is fatiguing.
            t.expectClose(
                benchPress.setCredit(for: .abs), 0, "stabilisers earn no growth credit")
            t.expectClose(
                benchPress.fatigueCredit(for: .abs), 0.3, "but they do accrue fatigue")
            t.expectClose(benchPress.setCredit(for: .quads), 0, "uninvolved muscle")
            t.expect(!benchPress.trainedMuscles.contains(.abs), "abs are not trained here")
        },

        TestCase("session origin encodes readably") { t in
            let encoder = JSONEncoder()
            let decoder = JSONDecoder()

            let origins: [SessionOrigin] = [
                .generated,
                .program(programID: "531-bbb", week: 2, day: 3),
                .template(templateID: UUID()),
                .freestyle,
                .imported(source: "strong"),
            ]

            for origin in origins {
                let data = try encoder.encode(origin)
                let text = String(decoding: data, as: UTF8.self)
                t.expect(text.contains("\"kind\""), "origin JSON should be tagged: \(text)")
                let restored = try decoder.decode(SessionOrigin.self, from: data)
                t.expectEqual(restored, origin, "round trip")
            }
        },

        TestCase("rep range tolerates reversed input") { t in
            // This data can arrive from a hand-edited import, so it must not trap.
            let reversed = RepRange(min: 12, max: 5)
            t.expectEqual(reversed.min, 5)
            t.expectEqual(reversed.max, 12)
            t.expect(reversed.contains(8), "8 is inside 5–12")
            t.expect(!reversed.contains(3), "3 is outside")
            t.expectEqual(reversed.midpoint, 8)
            t.expectEqual(RepRange(min: 5, max: 5).description, "5", "single value formatting")
        },
    ]
)
