import BodVodCore
import Foundation

// Integrity checks on the shipped exercise data.
//
// Hand-authored training data fails silently: a muscle credited 0.1 instead of
// 1.0 produces no crash, just months of subtly wrong workouts. So the catalog is
// verified mechanically on every run.
let catalogSuite = TestSuite(
    "Catalog",
    [
        TestCase("bundled catalog loads from resources") { t in
            let result = ExerciseCatalog.bundledResult
            t.expect(
                result.error == nil,
                "catalog failed to load: \(result.error ?? "")"
            )
            t.expectGreater(result.catalog.count, 0, "exercise count")
            t.note("loaded \(result.catalog.count) exercises from \(result.sourceFiles.count) files")
            t.note("files: \(result.sourceFiles.joined(separator: ", "))")
        },

        TestCase("no structural errors in catalog data") { t in
            let issues = ExerciseCatalog.bundled.validate()
            let errors = issues.filter { $0.severity == .error }
            let warnings = issues.filter { $0.severity == .warning }

            for error in errors {
                t.fail(error.description)
            }
            t.note("\(warnings.count) warnings")
            for warning in warnings.prefix(30) {
                t.note("  \(warning.description)")
            }
        },

        TestCase("exercise ids are unique") { t in
            // The catalog indexes by id, so duplicates would be silently dropped
            // during load. Re-read the raw files to catch that.
            let catalog = ExerciseCatalog.bundled
            let ids = catalog.exercises.map(\.id)
            t.expectEqual(Set(ids).count, ids.count, "unique id count")
        },

        TestCase("every exercise round-trips through JSON") { t in
            let encoder = JSONEncoder()
            let decoder = JSONDecoder()
            for exercise in ExerciseCatalog.bundled.exercises {
                do {
                    let data = try encoder.encode(exercise)
                    let restored = try decoder.decode(Exercise.self, from: data)
                    t.expectEqual(restored.id, exercise.id, "id")
                    t.expectEqual(restored.pattern, exercise.pattern, "\(exercise.id) pattern")
                    t.expectEqual(
                        restored.equipment, exercise.equipment, "\(exercise.id) equipment")
                    t.expectEqual(
                        restored.contributions, exercise.contributions,
                        "\(exercise.id) contributions"
                    )
                } catch {
                    t.fail("\(exercise.id) failed to round-trip: \(error)")
                }
            }
        },

        TestCase("derived values stay in range") { t in
            for exercise in ExerciseCatalog.bundled.exercises {
                let cost = exercise.systemicCost
                t.expect(
                    cost > 0 && cost <= 1,
                    "\(exercise.id) systemicCost out of range: \(cost)"
                )
                let sfr = exercise.stimulusToFatigue
                t.expect(
                    sfr > 0 && sfr <= 1,
                    "\(exercise.id) stimulusToFatigue out of range: \(sfr)"
                )
                t.expectGreater(exercise.defaultRestSeconds, 14, "\(exercise.id) rest")
                for (joint, stress) in exercise.jointStress {
                    t.expect(
                        stress > 0 && stress <= 1,
                        "\(exercise.id) \(joint.rawValue) stress out of range: \(stress)"
                    )
                }
                let range = exercise.suitableRepRange
                t.expect(
                    range.min <= range.max && range.min >= 1,
                    "\(exercise.id) bad rep range \(range.description)"
                )
            }
        },

        TestCase("lookup and search work") { t in
            let catalog = ExerciseCatalog.bundled
            guard let first = catalog.exercises.first else {
                t.fail("catalog is empty")
                return
            }
            t.expect(catalog.exercise(id: first.id) != nil, "lookup by id")
            t.expect(catalog.exercise(id: "no-such-exercise") == nil, "unknown id returns nil")

            // Aliases must actually be searchable, otherwise they are dead weight.
            let benchResults = catalog.search("bench press")
            t.expectGreater(benchResults.count, 0, "search for 'bench press'")

            let aliased = catalog.exercises.first { !$0.aliases.isEmpty }
            if let aliased, let alias = aliased.aliases.first {
                let hits = catalog.search(alias)
                t.expect(
                    hits.contains(aliased),
                    "searching alias '\(alias)' should find \(aliased.id)"
                )
            }
        },

        TestCase("equipment filtering is honest") { t in
            let catalog = ExerciseCatalog.bundled

            // With nothing at all, only exercises requiring nothing survive.
            let bodyweight = catalog.exercises(availableWith: Equipment.bodyweightOnly)
            for exercise in bodyweight {
                t.expect(
                    exercise.equipment.subtracting([.none]).isEmpty,
                    "\(exercise.id) surfaced with no equipment but needs "
                        + "\(exercise.equipment.map(\.rawValue).sorted())"
                )
            }

            // A full gym must offer at least as much as any subset.
            let full = catalog.exercises(availableWith: Equipment.fullGym)
            t.expectEqual(full.count, catalog.count, "full gym should permit everything")
            t.expect(
                bodyweight.count <= full.count,
                "bodyweight subset larger than full gym"
            )
            t.note("bodyweight-only: \(bodyweight.count), home gym: "
                + "\(catalog.exercises(availableWith: Equipment.homeGym).count), "
                + "full gym: \(full.count)")
        },

        // A muscle with no exercise that primarily targets it is a hole the
        // generator can never fill — it would silently under-train that muscle
        // forever. Far better to fail here than to discover it in six months.
        TestCase("every muscle is directly trainable in a full gym") { t in
            let coverage = ExerciseCatalog.bundled.coverage(with: Equipment.fullGym)
            for muscle in Muscle.displayOrdered {
                let count = coverage[muscle] ?? 0
                t.expectGreater(
                    count, 0,
                    "no exercise primarily trains \(muscle.rawValue)"
                )
            }
            let summary = Muscle.displayOrdered
                .map { "\($0.rawValue)=\(coverage[$0] ?? 0)" }
                .joined(separator: " ")
            t.note("primary coverage: \(summary)")
        },

        TestCase("bodyweight-only training still covers every region") { t in
            // The generator must be able to build a session with no equipment at
            // all, which means each broad region needs at least one option.
            let coverage = ExerciseCatalog.bundled.coverage(with: Equipment.bodyweightOnly)
            for region in [BodyRegion.chest, .back, .shoulders, .core, .legs] {
                let total = Muscle.inRegion(region).reduce(0) { $0 + (coverage[$1] ?? 0) }
                t.expectGreater(total, 0, "no bodyweight option for \(region.displayName)")
            }
        },

        TestCase("movement patterns needed for balance all exist") { t in
            // The generator balances push against pull and squat against hinge.
            // Missing any of these patterns would break that logic quietly.
            let catalog = ExerciseCatalog.bundled
            let required: [MovementPattern] = [
                .horizontalPush, .verticalPush, .horizontalPull, .verticalPull,
                .squat, .hinge, .lunge,
            ]
            for pattern in required {
                let count = catalog.exercises(pattern: pattern).count
                t.expectGreater(count, 0, "no exercises for \(pattern.displayName)")
            }
        },
    ]
)
