import BodVodCore
import Foundation

// Robustness against hostile *stored* data.
//
// Every case here corresponds to a finding from the security audit, and every one of
// them would have passed silently before the fix — the other suites test the engine's
// logic thoroughly and its behaviour on absurd persisted values not at all. 146 tests
// were green while three crash-on-launch traps were live.
//
// The threat model is narrow and worth stating: there is no import feature, so the
// only untrusted channel today is write access to the app's own SQLite file. But
// `AppModel.recompute()` runs the whole engine over freshly decoded data the moment
// history loads, so a single hostile row reaches all of this on launch — and the
// surface widens the day archive restore ships.

/// Decode a type from a JSON literal, so the *decode path* is what gets tested.
/// Constructing values in Swift goes through the validating initialiser and proves
/// nothing about what a stored file can do.
private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    let decoder = JSONDecoder()
    // `.iso8601` to match `SQLiteWorkoutStore`. The model types pin no date strategy
    // themselves, so it is the decoder the caller configures that decides the wire
    // format — which is why this helper has to mirror the real store rather than use a
    // bare `JSONDecoder`.
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(type, from: Data(json.utf8))
}

private let hardeningEpoch = Date(timeIntervalSince1970: 1_750_000_000)

private let hardeningExercise = Exercise(
    id: "hard-bench",
    name: "Hardening Bench",
    pattern: .horizontalPush,
    mechanics: .compound,
    loadStyle: .barbell,
    equipment: [.barbell, .flatBench],
    contributions: [.init(muscle: .chest, fraction: 1.0, role: .primary)]
)

private let hardeningCatalog = ExerciseCatalog(exercises: [hardeningExercise])

private func hardeningSession(weightKg: Double, reps: Int = 5) -> WorkoutSession {
    WorkoutSession(
        startedAt: hardeningEpoch,
        endedAt: hardeningEpoch.addingTimeInterval(3600),
        entries: [
            ExerciseEntry(
                exerciseID: "hard-bench",
                order: 0,
                sets: [
                    SetRecord(
                        kind: .working, reps: reps, weightKg: weightKg, rir: 1,
                        isCompleted: true, completedAt: hardeningEpoch
                    )
                ]
            )
        ],
        bodyweightKg: 78
    )
}

let hardeningSuite = TestSuite(
    "Hardening",
    [
        // MARK: - Int(Double) conversion traps

        TestCase("formatting an absurd weight does not trap") { t in
            // `Mass.formatted` is called on every weight the UI draws, and
            // `Int(Double)` traps on non-finite input and outside Int's range. One
            // absurd stored value would have taken down every screen showing a weight.
            for kg in [1e15, 1e16, 1e30, 1e300, -1e30, .greatestFiniteMagnitude] as [Double] {
                for system in UnitSystem.allCases {
                    let text = Mass.formatted(kg, in: system)
                    t.expect(!text.isEmpty, "\(kg) in \(system.rawValue) produced nothing")
                }
            }
            // Non-finite reads as unknown rather than crashing or printing "inf".
            t.expectEqual(Mass.formatted(.nan, in: .metric), "— kg", "NaN")
            t.expectEqual(Mass.formatted(.infinity, in: .metric), "— kg", "infinity")

            // And ordinary values are unchanged by the guard.
            t.expectEqual(Mass.formatted(62.5, in: .metric), "62.5 kg", "normal half kilo")
            t.expectEqual(Mass.formatted(100, in: .metric), "100 kg", "whole number")
        },

        TestCase("record detection survives an absurd logged weight") { t in
            // `RecordDetector` built its dictionary key with an unguarded
            // `Int((weightKg * 1000).rounded())`. Records are recomputed inside
            // `recompute()` as soon as history loads, so this was a crash on launch.
            for kg in [1e15, 1e16, 1e18, 1e300, -1e300] as [Double] {
                let records = RecordDetector.records(
                    in: [hardeningSession(weightKg: kg)], catalog: hardeningCatalog
                )
                for record in records {
                    t.expect(!record.slotID.isEmpty, "slotID missing at \(kg)")
                }
                t.expect(true, "survived \(kg)")
            }

            // Saturating, not refusing: the value is only a bucket key.
            t.expectEqual(RecordDetector.grams(1.5), 1500, "ordinary conversion is exact")
            t.expectEqual(RecordDetector.grams(.nan), 0, "NaN collapses to zero")
            t.expectEqual(RecordDetector.grams(1e300), Int.max, "saturates high")
            t.expectEqual(RecordDetector.grams(-1e300), Int.min, "saturates low")
        },

        TestCase("plate solving survives an absurd plate set") { t in
            // `remainingMax[i] + mg * count` overflowed Int. `PlateSpec` decoded with
            // no bounds, so a crafted profile trapped here on launch.
            let absurd = [
                PlateSpec(weightKg: 1e12, countPerSide: 100),
                PlateSpec(weightKg: 1e9, countPerSide: 100),
                PlateSpec(weightKg: 25, countPerSide: 4),
            ]
            let solution = PlateMath.solve(targetKg: 100, barKg: 20, plates: absurd)
            t.expect(solution != nil, "a solution or a nil, but not a trap")
            if let solution {
                t.expect(solution.totalKg.isFinite, "total is finite")
                t.expect(
                    solution.totalKg <= 100.0001,
                    "still never overshoots: \(solution.totalKg)"
                )
            }

            // And the normal case is unaffected by the cap.
            guard let normal = PlateMath.solve(
                targetKg: 100, barKg: 20, plates: EquipmentProfile.standardMetricPlates
            ) else {
                t.fail("expected a normal solution")
                return
            }
            t.expectClose(normal.totalKg, 100, tolerance: 0.0001, "100 kg still exact")
            t.expect(normal.isExact, "and still reports itself exact")
        },

        TestCase("a pathological plate set cannot hang the app") { t in
            // 14 non-commensurate denominations at 6 a side is billions of nodes and
            // ~30 seconds unbounded — on the main actor, uncancellable. A hang is worse
            // to experience than a crash, so the search has a node ceiling.
            let pathological = (0..<14).map { index in
                // Deliberately coprime-ish weights so no coarse lattice saves the
                // search the way a real metric plate set does.
                PlateSpec(weightKg: 1.01 + Double(index) * 0.37, countPerSide: 6)
            }

            let started = Date()
            let solution = PlateMath.solve(
                targetKg: 187.31, barKg: 20, plates: pathological
            )
            let elapsed = Date().timeIntervalSince(started)

            t.expect(solution != nil, "still returns an answer")
            t.expect(elapsed < 5, "took \(String(format: "%.2f", elapsed))s — budget not biting")

            guard let solution else { return }
            // Bailing out early must not break the core guarantee.
            t.expect(
                solution.totalKg <= 187.31 + 0.0001,
                "still never overshoots: \(solution.totalKg)"
            )
            t.expect(solution.totalKg.isFinite, "and is a real number")
            t.note("\(String(format: "%.2f", elapsed))s, truncated=\(solution.searchWasTruncated)")
        },

        TestCase("real plate sets never hit the search budget") { t in
            // The budget must be a backstop, not something ordinary use runs into —
            // otherwise it would be silently returning suboptimal loadings every day.
            let profiles: [(String, [PlateSpec])] = [
                ("metric", EquipmentProfile.standardMetricPlates),
                ("imperial", EquipmentProfile.standardImperialPlates),
                ("mixed", EquipmentProfile.standardMetricPlates
                    + EquipmentProfile.standardImperialPlates),
            ]
            for (name, plates) in profiles {
                for tenths in stride(from: 300, through: 2000, by: 37) {
                    let target = Double(tenths) / 10
                    guard let solution = PlateMath.solve(
                        targetKg: target, barKg: 20, plates: plates
                    ) else {
                        t.fail("\(name): no solution at \(target)")
                        continue
                    }
                    t.expect(
                        !solution.searchWasTruncated,
                        "\(name) at \(target) kg hit the node budget — it should not"
                    )
                }
            }
        },

        // MARK: - Clamps must apply on the decode path, not just in Swift

        TestCase("MuscleContribution clamps its fraction when decoded") { t in
            // The synthesized decoder bypassed the memberwise clamp entirely, so a
            // fraction of 1e6 multiplied one muscle's volume and fatigue credit by a
            // million. No crash — silent corruption, which is harder to notice.
            let huge = try decode(
                MuscleContribution.self,
                #"{"muscle":"chest","fraction":1000000,"role":"primary"}"#
            )
            t.expectClose(huge.fraction, 1.0, "clamped to 1 on decode")

            let negative = try decode(
                MuscleContribution.self,
                #"{"muscle":"chest","fraction":-5,"role":"primary"}"#
            )
            t.expectClose(negative.fraction, 0.0, "negatives floor at 0")

            let ordinary = try decode(
                MuscleContribution.self,
                #"{"muscle":"chest","fraction":0.5,"role":"secondary"}"#
            )
            t.expectClose(ordinary.fraction, 0.5, "legal values pass through untouched")
            t.expectEqual(ordinary.role, .secondary, "and the rest still decodes")
        },

        TestCase("RepRange reorders and bounds itself when decoded") { t in
            let inverted = try decode(RepRange.self, #"{"min":100,"max":1}"#)
            t.expectEqual(inverted.min, 1, "reversed bounds are reordered")
            t.expectEqual(inverted.max, 100, "not left inverted")
            // The bug this hid: an inverted range made every rep count invalid.
            t.expect(inverted.contains(50), "50 is inside 1–100")

            // `midpoint` adds the two bounds, so Int.max on both sides overflowed.
            let enormous = try decode(
                RepRange.self, #"{"min":9223372036854775807,"max":9223372036854775807}"#
            )
            t.expect(enormous.midpoint > 0, "midpoint does not overflow")
            t.expect(enormous.max <= 1000, "bounded, got \(enormous.max)")

            let ordinary = try decode(RepRange.self, #"{"min":6,"max":12}"#)
            t.expectEqual(ordinary.min, 6, "normal range unchanged")
            t.expectEqual(ordinary.max, 12)
            t.expectEqual(ordinary.midpoint, 9)
        },

        TestCase("PlateSpec bounds weight and count when decoded") { t in
            let absurd = try decode(
                PlateSpec.self, #"{"weightKg":1e12,"countPerSide":1000000}"#
            )
            t.expect(absurd.countPerSide <= 100, "count bounded, got \(absurd.countPerSide)")
            t.expect(absurd.weightKg <= 1000, "weight bounded, got \(absurd.weightKg)")

            let negative = try decode(
                PlateSpec.self, #"{"weightKg":-25,"countPerSide":-5}"#
            )
            t.expectEqual(negative.countPerSide, 0, "negative count floors at 0")
            t.expectClose(negative.weightKg, 0, "negative weight floors at 0")

            let ordinary = try decode(PlateSpec.self, #"{"weightKg":1.25,"countPerSide":2}"#)
            t.expectClose(ordinary.weightKg, 1.25, "the fractional plate is preserved exactly")
            t.expectEqual(ordinary.countPerSide, 2)
        },

        TestCase("VolumeLandmarks sorts and cleans itself when decoded") { t in
            let scrambled = try decode(
                VolumeLandmarks.self, #"{"mev":22,"mav":8,"mrv":15}"#
            )
            t.expectClose(scrambled.mev, 8, "smallest becomes MEV on decode")
            t.expectClose(scrambled.mav, 15, "middle becomes MAV")
            t.expectClose(scrambled.mrv, 22, "largest becomes MRV")

            let negative = try decode(
                VolumeLandmarks.self, #"{"mev":-10,"mav":8,"mrv":15}"#
            )
            t.expectClose(negative.mev, 0, "negatives floor at 0")
            t.expect(
                negative.mev <= negative.mav && negative.mav <= negative.mrv,
                "and the ordering invariant still holds"
            )
        },

        // MARK: - A hostile profile must not crash the engine

        TestCase("a crafted profile decodes and runs the engine without trapping") { t in
            // The end-to-end version: this is the exact shape that reached
            // `PlateMath.solve` through `AppModel.buildPlan()` and trapped on launch.
            let hostile = #"""
            {
              "goal": "hypertrophy",
              "experience": "intermediate",
              "units": "metric",
              "sessionMinutes": 60,
              "daysPerWeek": 4,
              "bodyweightKg": 78,
              "recoveryScale": 1.0,
              "equipment": {
                "available": ["barbell", "flat_bench"],
                "barbellKg": 20,
                "ezBarKg": 10,
                "plates": [
                  {"weightKg": 1e12, "countPerSide": 100},
                  {"weightKg": 25, "countPerSide": 4}
                ],
                "fixedDumbbellsKg": [],
                "dumbbellIncrementKg": 2.5,
                "dumbbellMaxKg": 50,
                "cableIncrementKg": 5,
                "machineIncrementKg": 5
              }
            }
            """#
            let profile = try decode(UserProfile.self, hostile)

            // Bounds applied on the way in.
            for plate in profile.equipment.plates {
                t.expect(plate.weightKg <= 1000, "plate weight bounded: \(plate.weightKg)")
                t.expect(plate.countPerSide <= 100, "plate count bounded")
            }

            // And the engine runs over it end to end without trapping.
            let history = [hardeningSession(weightKg: 1e16)]
            let prescription = ProgressionEngine.prescribe(
                exercise: hardeningExercise, history: history, profile: profile,
                catalog: hardeningCatalog, asOf: hardeningEpoch
            )
            t.expect(prescription.reps >= 1, "a usable prescription came back")

            let fatigue = FatigueModel.state(
                at: hardeningEpoch, sessions: history, catalog: hardeningCatalog
            )
            t.expect(fatigue.systemic.isFinite, "fatigue stays finite")
            t.expect(
                fatigue.systemic >= 0 && fatigue.systemic <= 1,
                "and in range: \(fatigue.systemic)"
            )

            let records = RecordDetector.records(in: history, catalog: hardeningCatalog)
            t.expect(records.allSatisfy { $0.value.isFinite }, "records stay finite")

            let generated = WorkoutGenerator.generate(
                profile: profile, history: history, catalog: hardeningCatalog,
                asOf: hardeningEpoch
            )
            t.expect(generated.estimatedMinutes.isFinite, "generation stays finite")
        },

        TestCase("session decoding survives absurd numbers throughout") { t in
            let hostile = #"""
            {
              "startedAt": "2025-06-15T10:00:00Z",
              "title": "Hostile",
              "bodyweightKg": 1e18,
              "sessionRPE": 1e12,
              "entries": [{
                "exerciseID": "hard-bench",
                "order": 0,
                "sets": [{
                  "kind": "working",
                  "reps": -50,
                  "weightKg": 1e17,
                  "rir": -1e10,
                  "isCompleted": true,
                  "completedAt": "2025-06-15T10:05:00Z"
                }]
              }]
            }
            """#
            let session = try decode(WorkoutSession.self, hostile)

            // `SetRecord`'s hand-written decoder already floored reps; assert it holds.
            guard let set = session.entries.first?.sets.first else {
                t.fail("the set was lost")
                return
            }
            t.expectEqual(set.reps, 0, "negative reps floor at 0")
            t.expect(set.effort >= 0.1 && set.effort <= 1.0, "effort stays in range")
            t.expectClose(set.volumeLoadKg, 0, "zero reps means zero volume")

            // And nothing downstream traps on it.
            let fatigue = FatigueModel.state(
                at: hardeningEpoch, sessions: [session], catalog: hardeningCatalog
            )
            t.expect(fatigue.systemic.isFinite, "fatigue finite")
            let records = RecordDetector.records(in: [session], catalog: hardeningCatalog)
            t.expect(records.isEmpty, "a zero-rep set sets no records")
        },
    ]
)
