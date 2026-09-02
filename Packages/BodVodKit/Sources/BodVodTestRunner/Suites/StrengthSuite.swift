import BodVodCore
import Foundation

// Fixtures. Declared here rather than pulled from the catalog so these tests
// exercise the maths rather than the data, and so a catalog edit can never make a
// strength test fail for an unrelated reason.

private let barbellBench = Exercise(
    id: "test-bench",
    name: "Test Bench Press",
    pattern: .horizontalPush,
    mechanics: .compound,
    loadStyle: .barbell,
    equipment: [.barbell, .flatBench],
    contributions: [.init(muscle: .chest, fraction: 1.0, role: .primary)]
)

private let dumbbellCurl = Exercise(
    id: "test-db-curl",
    name: "Test Dumbbell Curl",
    pattern: .elbowFlexion,
    mechanics: .isolation,
    loadStyle: .dumbbellPair,
    equipment: [.dumbbell],
    contributions: [.init(muscle: .biceps, fraction: 1.0, role: .primary)]
)

private let weightedPullUp = Exercise(
    id: "test-weighted-pull-up",
    name: "Test Weighted Pull-Up",
    pattern: .verticalPull,
    mechanics: .compound,
    loadStyle: .bodyweightLoadable,
    equipment: [.pullUpBar],
    contributions: [.init(muscle: .lats, fraction: 1.0, role: .primary)]
)

private let plank = Exercise(
    id: "test-plank",
    name: "Test Plank",
    pattern: .antiExtension,
    mechanics: .isolation,
    loadStyle: .bodyweight,
    equipment: [.none],
    contributions: [.init(muscle: .abs, fraction: 1.0, role: .primary)]
)

private func workingSet(reps: Int, weightKg: Double, rir: Double? = nil) -> SetRecord {
    SetRecord(
        kind: .working,
        reps: reps,
        weightKg: weightKg,
        rir: rir,
        isCompleted: true,
        completedAt: Date(timeIntervalSince1970: 0)
    )
}

let strengthSuite = TestSuite(
    "Strength",
    [
        // MARK: - Formulas

        TestCase("a single rep is the max, not an estimate of it") { t in
            // Plain Epley returns 1.033× at one rep, so an unguarded implementation
            // reports a max 3% above a weight you demonstrably lifted. All three
            // formulas must agree that a heavy single needs no extrapolation.
            for formula in OneRepMaxFormula.allCases {
                t.expectClose(
                    formula.estimate(weightKg: 140, reps: 1) ?? -1, 140,
                    tolerance: 0.0001, "\(formula.rawValue) at 1 rep"
                )
            }
            let blended = OneRepMax.estimate(weightKg: 140, reps: 1)
            t.expectClose(blended?.valueKg ?? -1, 140, tolerance: 0.0001, "blend at 1 rep")
        },

        TestCase("formulas match their published values") { t in
            // 100 kg × 10: Epley 100×(1+10/30), Brzycki 100×36/27, Lombardi 100×10^0.1.
            t.expectClose(
                OneRepMaxFormula.epley.estimate(weightKg: 100, reps: 10) ?? -1,
                133.3333, tolerance: 0.001, "Epley"
            )
            t.expectClose(
                OneRepMaxFormula.brzycki.estimate(weightKg: 100, reps: 10) ?? -1,
                133.3333, tolerance: 0.001, "Brzycki"
            )
            t.expectClose(
                OneRepMaxFormula.lombardi.estimate(weightKg: 100, reps: 10) ?? -1,
                125.8925, tolerance: 0.001, "Lombardi"
            )

            let blended = OneRepMax.estimate(weightKg: 100, reps: 10)
            t.expectClose(blended?.valueKg ?? -1, 130.8531, tolerance: 0.001, "blend of three")
            t.expectEqual(blended?.byFormula.count, 3, "all three formulas reported")
        },

        TestCase("confidence falls and the band widens as reps climb") { t in
            guard let low = OneRepMax.estimate(weightKg: 100, reps: 5),
                  let high = OneRepMax.estimate(weightKg: 100, reps: 15)
            else {
                t.fail("both estimates should exist")
                return
            }

            t.expectGreater(low.confidence, high.confidence, "5 reps beats 15 for confidence")
            t.expectGreater(high.relativeSpread, low.relativeSpread, "15 reps has a wider band")
            t.expect(low.lowKg < low.valueKg, "band brackets the estimate below")
            t.expect(low.highKg > low.valueKg, "band brackets the estimate above")

            for estimate in [low, high] {
                t.expect(
                    estimate.confidence > 0 && estimate.confidence <= 1,
                    "confidence in range, got \(estimate.confidence)"
                )
            }
            t.note("5 reps: conf \(low.confidence), 15 reps: conf \(high.confidence)")
        },

        TestCase("high rep counts are refused rather than fabricated") { t in
            // Brzycki's denominator reaches zero at 37 reps and goes negative past
            // it. A formula returning a negative one-rep max is worse than one
            // returning nothing, so the rep ceiling is enforced for all three.
            for reps in [31.0, 37.0, 40.0, 100.0] {
                for formula in OneRepMaxFormula.allCases {
                    t.expect(
                        formula.estimate(weightKg: 100, reps: reps) == nil,
                        "\(formula.rawValue) should refuse \(reps) reps"
                    )
                }
                t.expect(
                    OneRepMax.estimate(weightKg: 100, reps: reps) == nil,
                    "blend should refuse \(reps) reps"
                )
            }
        },

        TestCase("unusable inputs return nil, never NaN") { t in
            let rejected: [(Double, Double, String)] = [
                (100, 0, "zero reps"),
                (100, -5, "negative reps"),
                (0, 5, "zero weight"),
                (-50, 5, "negative weight"),
                (.nan, 5, "NaN weight"),
                (100, .nan, "NaN reps"),
                (.infinity, 5, "infinite weight"),
                (100, .infinity, "infinite reps"),
            ]
            for (weight, reps, label) in rejected {
                t.expect(
                    OneRepMax.estimate(weightKg: weight, reps: reps) == nil,
                    "\(label) should be refused"
                )
                for formula in OneRepMaxFormula.allCases {
                    t.expect(
                        formula.estimate(weightKg: weight, reps: reps) == nil,
                        "\(formula.rawValue) should refuse \(label)"
                    )
                }
            }
        },

        // MARK: - Load interpretation

        TestCase("load style decides what the logged number means") { t in
            // Per hand, so both hands count.
            t.expectClose(
                OneRepMax.totalLoadKg(set: workingSet(reps: 10, weightKg: 20),
                                      exercise: dumbbellCurl) ?? -1,
                40, "dumbbell pair doubles"
            )

            // A barbell number is already the whole load.
            t.expectClose(
                OneRepMax.totalLoadKg(set: workingSet(reps: 5, weightKg: 100),
                                      exercise: barbellBench) ?? -1,
                100, "barbell is taken as given"
            )

            // +20 kg on an 80 kg lifter is a 100 kg lift.
            t.expectClose(
                OneRepMax.totalLoadKg(set: workingSet(reps: 5, weightKg: 20),
                                      exercise: weightedPullUp, bodyweightKg: 80) ?? -1,
                100, "bodyweight is added in"
            )

            // Assisted work logs negative added load.
            t.expectClose(
                OneRepMax.totalLoadKg(set: workingSet(reps: 5, weightKg: -20),
                                      exercise: weightedPullUp, bodyweightKg: 80) ?? -1,
                60, "assistance subtracts"
            )

            // Without a bodyweight there is nothing to add, so no honest answer.
            t.expect(
                OneRepMax.totalLoadKg(set: workingSet(reps: 5, weightKg: 20),
                                      exercise: weightedPullUp) == nil,
                "missing bodyweight is refused"
            )

            // A plank has no weight to interpret.
            t.expect(
                OneRepMax.totalLoadKg(set: workingSet(reps: 1, weightKg: 0),
                                      exercise: plank, bodyweightKg: 80) == nil,
                "bodyweight-only work has no load"
            )
        },

        TestCase("reps in reserve count toward the estimate") { t in
            // 8 reps with 2 left is the same evidence as 10 reps to failure.
            let short = workingSet(reps: 8, weightKg: 100, rir: 2)
            let failure = workingSet(reps: 10, weightKg: 100, rir: 0)

            t.expectClose(OneRepMax.effectiveReps(for: short), 10, "8 + 2 RIR")
            t.expectClose(OneRepMax.effectiveReps(for: failure), 10, "10 + 0 RIR")

            let a = OneRepMax.estimate(set: short, exercise: barbellBench)
            let b = OneRepMax.estimate(set: failure, exercise: barbellBench)
            t.expectClose(a?.valueKg ?? -1, b?.valueKg ?? -2, tolerance: 0.0001, "same estimate")

            // Unrecorded RIR assumes the set was taken to failure. That understates
            // strength, which is the safe direction: the number is used to load a
            // bar, and guessing high puts you under one you cannot lift.
            let unknown = workingSet(reps: 8, weightKg: 100)
            t.expectClose(OneRepMax.effectiveReps(for: unknown), 8, "nil RIR assumes 0")
            let conservative = OneRepMax.estimate(set: unknown, exercise: barbellBench)
            t.expect(
                (conservative?.valueKg ?? .infinity) < (a?.valueKg ?? 0),
                "unknown RIR estimates lower than 2 known RIR"
            )
        },

        TestCase("incomplete and unloadable sets produce no estimate") { t in
            var pending = workingSet(reps: 8, weightKg: 100)
            pending.isCompleted = false
            t.expect(
                OneRepMax.estimate(set: pending, exercise: barbellBench) == nil,
                "a prescribed set is not evidence"
            )

            t.expect(
                OneRepMax.estimate(set: workingSet(reps: 0, weightKg: 100),
                                   exercise: barbellBench) == nil,
                "zero reps is not evidence"
            )
            t.expect(
                OneRepMax.estimate(set: workingSet(reps: 60, weightKg: 0),
                                   exercise: plank, bodyweightKg: 80) == nil,
                "a plank has no one-rep max"
            )
        },

        TestCase("best estimate wins across sets and ignores drop sets") { t in
            let sets: [(set: SetRecord, exercise: Exercise)] = [
                (workingSet(reps: 3, weightKg: 120), barbellBench),   // ~130 kg
                (workingSet(reps: 10, weightKg: 105), barbellBench),  // ~137 kg
                (workingSet(reps: 5, weightKg: 100), barbellBench),   // ~116 kg
            ]
            guard let best = OneRepMax.best(sets: sets) else {
                t.fail("expected a best estimate")
                return
            }
            // The set of 10 is the best evidence even though it is not the heaviest,
            // which is exactly why the heaviest set cannot simply be trusted.
            t.expectClose(best.effectiveReps, 10, "the set of ten wins")
            t.expectGreater(best.valueKg, 130, "and beats the heavy triple")

            // Drop sets are performed pre-fatigued, so they are not PR evidence.
            var drop = workingSet(reps: 12, weightKg: 130)
            drop.kind = .dropSet
            let withDrop = OneRepMax.best(sets: [(drop, barbellBench)])
            t.expect(withDrop == nil, "a drop set alone yields no estimate")
        },

        // MARK: - Intensity

        TestCase("intensity falls as reps rise") { t in
            let single = OneRepMax.intensityFraction(reps: 1)
            let five = OneRepMax.intensityFraction(reps: 5)
            let fifteen = OneRepMax.intensityFraction(reps: 15)

            t.expectClose(single, 1.0, tolerance: 0.0001, "a single is 100% of max")
            t.expectGreater(single, five, "1 rep is heavier than 5")
            t.expectGreater(five, fifteen, "5 reps is heavier than 15")

            for (reps, value) in [(1.0, single), (5.0, five), (15.0, fifteen)] {
                t.expect(
                    value > 0 && value <= 1 && value.isFinite,
                    "intensity at \(reps) reps out of range: \(value)"
                )
            }

            // Reps in reserve make a set easier at the same load.
            let hard = OneRepMax.intensityFraction(for: workingSet(reps: 8, weightKg: 100, rir: 0))
            let easy = OneRepMax.intensityFraction(for: workingSet(reps: 8, weightKg: 100, rir: 4))
            t.expectGreater(hard, easy, "stopping 4 shy is easier work")
            t.note("intensity 1/5/15 reps: \(single) / \(five) / \(fifteen)")
        },

        // MARK: - Plate maths

        TestCase("plates solve exactly when they can") { t in
            guard let solution = PlateMath.solve(
                targetKg: 100, barKg: 20, plates: EquipmentProfile.standardMetricPlates
            ) else {
                t.fail("expected a solution")
                return
            }
            t.expectClose(solution.totalKg, 100, tolerance: 0.0001, "hits 100 kg")
            t.expect(solution.isExact, "and reports itself exact")
            t.expectClose(solution.perSideKg, 40, tolerance: 0.0001, "40 kg per side")
            t.note(solution.loadingDescription)
        },

        TestCase("the solver backs up where greedy would strand itself") { t in
            // One 25, one 20, two 10s; 30 kg wanted per side. Heaviest-first takes
            // the 25 and is then stuck 5 kg short with nothing that fits, while
            // 20 + 10 lands exactly. This is the case that rules out greedy.
            let awkward = [
                PlateSpec(weightKg: 25, countPerSide: 1),
                PlateSpec(weightKg: 20, countPerSide: 1),
                PlateSpec(weightKg: 10, countPerSide: 2),
            ]
            guard let solution = PlateMath.solve(targetKg: 80, barKg: 20, plates: awkward) else {
                t.fail("expected a solution")
                return
            }
            t.expectClose(solution.totalKg, 80, tolerance: 0.0001, "exactly 80 kg")
            t.expect(solution.isExact, "greedy would have returned 70 kg here")

            let used = Set(solution.perSide.map(\.weightKg))
            t.expect(!used.contains(25), "the 25 must be left off the bar")
            t.note(solution.loadingDescription)
        },

        TestCase("solutions never overshoot and never invent plates") { t in
            let plates = EquipmentProfile.standardMetricPlates
            let owned = Dictionary(
                uniqueKeysWithValues: plates.map { ($0.weightKg, $0.countPerSide) }
            )

            // Sweep awkward targets, including many that are not achievable.
            for tenths in stride(from: 200, through: 1600, by: 3) {
                let target = Double(tenths) / 10
                guard let solution = PlateMath.solve(
                    targetKg: target, barKg: 20, plates: plates
                ) else {
                    t.fail("no solution for \(target) kg")
                    continue
                }
                t.expect(
                    solution.totalKg <= target + 0.0001,
                    "overshot \(target): got \(solution.totalKg)"
                )
                for load in solution.perSide {
                    t.expect(
                        load.count <= (owned[load.weightKg] ?? 0),
                        "used \(load.count)×\(load.weightKg) but own \(owned[load.weightKg] ?? 0)"
                    )
                }
                // Nothing is lost to float drift: the reported total must equal the
                // bar plus what the plate list actually says.
                t.expectClose(
                    solution.totalKg, solution.barKg + solution.perSideKg * 2,
                    tolerance: 0.0001, "total agrees with the plate list at \(target)"
                )
            }
        },

        TestCase("a bar lighter than the target is still the answer") { t in
            guard let solution = PlateMath.solve(
                targetKg: 15, barKg: 20, plates: EquipmentProfile.standardMetricPlates
            ) else {
                t.fail("expected a bare-bar solution")
                return
            }
            t.expect(solution.perSide.isEmpty, "no plates fit under the bar's own weight")
            t.expectClose(solution.totalKg, 20, tolerance: 0.0001, "the bar is what you get")
            t.expect(!solution.isExact, "and it is honest about missing the target")

            // No plates at all degrades the same way rather than failing.
            let barOnly = PlateMath.solve(targetKg: 60, barKg: 20, plates: [])
            t.expectClose(barOnly?.totalKg ?? -1, 20, tolerance: 0.0001, "no plates, bare bar")
        },

        TestCase("fractional plates stay exact under repeated solving") { t in
            // 1.25 kg has no exact binary representation, which is why the solver
            // works in integer milligrams. Drift here would surface as a solution
            // reporting 99.99999999 kg and calling itself inexact.
            let fine = [
                PlateSpec(weightKg: 1.25, countPerSide: 4),
                PlateSpec(weightKg: 2.5, countPerSide: 2),
            ]
            for step in 0...20 {
                let target = 20 + Double(step) * 2.5
                guard let solution = PlateMath.solve(targetKg: target, barKg: 20, plates: fine)
                else {
                    t.fail("no solution at \(target)")
                    continue
                }
                t.expect(
                    solution.totalKg <= target + 0.0001,
                    "overshot at \(target): \(solution.totalKg)"
                )
                t.expect(solution.totalKg.isFinite, "finite total at \(target)")
            }

            // 22.5 kg on a 20 kg bar is one 1.25 per side, exactly.
            guard let quarter = PlateMath.solve(targetKg: 22.5, barKg: 20, plates: fine) else {
                t.fail("expected a solution")
                return
            }
            t.expect(quarter.isExact, "22.5 kg is exactly reachable")
            t.expectClose(quarter.totalKg, 22.5, tolerance: 1e-9, "no drift")
        },

        TestCase("imperial plates round-trip without exploding") { t in
            // Imperial plates are stored as kilograms with eight decimal places, so
            // they are not whole grams. The solver must still behave.
            guard let solution = PlateMath.solve(
                targetKg: Mass.kg(fromPounds: 225),
                barKg: Mass.kg(fromPounds: 45),
                plates: EquipmentProfile.standardImperialPlates
            ) else {
                t.fail("expected a solution")
                return
            }
            let target = Mass.kg(fromPounds: 225)
            t.expect(solution.totalKg <= target + 0.0001, "no overshoot")
            // 225 lb = 45 lb bar + two 45s per side.
            t.expectClose(solution.totalKg, target, tolerance: 0.001, "225 lb is reachable")
            t.note(solution.loadingDescription)
        },

        // MARK: - Snapping for other load styles

        TestCase("every load style snaps to something you can actually make") { t in
            let profile = EquipmentProfile()

            t.expectClose(
                PlateMath.nearestLoadable(targetKg: 47, style: .cable, profile: profile) ?? -1,
                45, "cable stack jumps 5 kg"
            )
            t.expectClose(
                PlateMath.nearestLoadable(targetKg: 47, style: .machineStack, profile: profile) ?? -1,
                45, "machine stack jumps 5 kg"
            )
            t.expectClose(
                PlateMath.nearestLoadable(targetKg: 101, style: .barbell, profile: profile) ?? -1,
                100, "barbell rounds down to loadable"
            )

            // Plate-loaded has no bar weight of its own.
            t.expectClose(
                PlateMath.nearestLoadable(targetKg: 60, style: .plateLoaded, profile: profile) ?? -1,
                60, "plate-loaded carries no bar"
            )

            // Styles with no loadable weight must refuse rather than answer zero,
            // which would read as "lift nothing".
            for style in [LoadStyle.bodyweight, .band, .timeOrDistance] {
                t.expect(
                    PlateMath.nearestLoadable(targetKg: 50, style: style, profile: profile) == nil,
                    "\(style.rawValue) has no loadable weight"
                )
            }
        },

        TestCase("a discrete dumbbell rack is respected") { t in
            let rack = EquipmentProfile(fixedDumbbellsKg: [10, 15, 20, 25, 30])

            t.expectClose(
                PlateMath.nearestLoadable(targetKg: 22, style: .dumbbellPair, profile: rack) ?? -1,
                20, "22 kg is not on the rack; 20 is"
            )
            t.expectClose(
                PlateMath.nearestLoadable(targetKg: 25, style: .dumbbellPair, profile: rack) ?? -1,
                25, "an exact match is used"
            )
            // Nothing lighter exists, so the lightest dumbbell is the only answer.
            t.expectClose(
                PlateMath.nearestLoadable(targetKg: 5, style: .dumbbellPair, profile: rack) ?? -1,
                10, "below the rack's floor"
            )
            // Adjustable set: snap to the increment and respect the ceiling.
            let adjustable = EquipmentProfile(dumbbellIncrementKg: 2.5, dumbbellMaxKg: 40)
            t.expectClose(
                PlateMath.nearestLoadable(
                    targetKg: 100, style: .dumbbellSingle, profile: adjustable
                ) ?? -1,
                40, "capped at what the set goes up to"
            )
        },
    ]
)
