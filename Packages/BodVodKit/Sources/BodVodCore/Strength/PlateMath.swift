import Foundation

/// A count of one plate denomination, loaded on one side of the bar.
public struct PlateLoad: Codable, Sendable, Hashable {
    public let weightKg: Double
    /// How many of this plate go on **each** side.
    public let count: Int

    public init(weightKg: Double, count: Int) {
        self.weightKg = weightKg
        self.count = max(0, count)
    }
}

/// How to load a bar to hit a target weight, and how close it gets.
public struct PlateSolution: Codable, Sendable, Hashable {
    public let barKg: Double
    /// Plates per side, heaviest first — the order you actually load them.
    public let perSide: [PlateLoad]
    /// What the bar will weigh once loaded.
    public let totalKg: Double
    /// What was asked for.
    public let targetKg: Double
    /// Whether the search hit ``PlateMath/maximumSearchNodes`` and returned its
    /// best-so-far rather than a proven optimum.
    ///
    /// Surfaced instead of swallowed: a silent cap reads as "this is the best loading"
    /// when it is only the best found so far. Always `false` for any real plate set.
    public let searchWasTruncated: Bool

    init(
        barKg: Double,
        perSide: [PlateLoad],
        totalKg: Double,
        targetKg: Double,
        searchWasTruncated: Bool = false
    ) {
        self.barKg = barKg
        self.perSide = perSide
        self.totalKg = totalKg
        self.targetKg = targetKg
        self.searchWasTruncated = searchWasTruncated
    }

    /// Signed miss, in kilograms. Negative means lighter than asked, which is the
    /// normal case since the solver never overshoots.
    public var errorKg: Double { totalKg - targetKg }

    /// Whether the target was hit exactly, within a gram.
    public var isExact: Bool { abs(errorKg) < 0.001 }

    /// Total weight of plates on one side.
    public var perSideKg: Double {
        perSide.reduce(0) { $0 + $1.weightKg * Double($1.count) }
    }

    /// Loading instruction for the UI: `"20 kg bar + 20 + 10 + 2.5 per side"`.
    public var loadingDescription: String {
        guard !perSide.isEmpty else {
            return "\(Mass.formatted(barKg, in: .metric)) bar, no plates"
        }
        let plates = perSide
            .flatMap { load in
                Array(repeating: Mass.formatted(load.weightKg, in: .metric, includeUnit: false),
                      count: load.count)
            }
            .joined(separator: " + ")
        return "\(Mass.formatted(barKg, in: .metric)) bar + \(plates) per side"
    }
}

/// Plate loading and weight snapping.
///
/// Exists so the app never prescribes a weight you cannot physically make. The
/// progression engine can decide you have earned 2.5% more load; turning that
/// into "put a 20 and a 1.25 on each side" is this file's job, and if the answer
/// is "you can't make that weight", saying so is better than rounding silently.
public enum PlateMath {
    // MARK: Integer arithmetic

    // All internal arithmetic is in whole milligrams.
    //
    // 1.25 kg has no exact binary representation, so a float plate sum compared
    // for equality against a float target fails unpredictably — the classic
    // symptom being a solver that reports 99.99999999 kg and calls it inexact.
    // Integers make plate sums exact and comparisons trustworthy.
    //
    // Milligrams rather than grams because imperial plates are stored in
    // kilograms: 45 lb is 20.41165665 kg, which is not a whole number of grams.
    // At milligram resolution the rounding error is under a milligram per plate,
    // some ten orders of magnitude below anything a barbell can express.
    static let mgPerKg: Double = 1_000_000

    /// Ceiling on nodes the plate search will visit before giving up and returning the
    /// best it has found.
    ///
    /// The search is exponential in the number of *non-commensurate* plate
    /// denominations. Measured: 8 denominations at 6-per-side is 1.6M nodes, 10 is 73M,
    /// 12 is 3.3 **billion** and takes 30 seconds — on the main actor, with nothing able
    /// to cancel it. That is a hang, which is worse to experience than a crash.
    ///
    /// It cannot happen with a real plate set. Every realistic profile measured stays
    /// under 300k nodes, because metric plates are all multiples of 1.25 kg and so the
    /// reachable sums lie on a coarse lattice the search finds immediately — even 17
    /// mixed metric, imperial, and microplate denominations came in at 299,767. Only a
    /// hand-edited profile gets near this, so the budget is a backstop, not a tuning
    /// knob.
    ///
    /// Bailing out is safe rather than merely tolerable: the best-so-far combination is
    /// always a legal one that never overshoots the target. It may simply be a few
    /// grams lighter than the true optimum, and ``PlateSolution/searchWasTruncated``
    /// says so rather than letting the caller assume otherwise.
    public static let maximumSearchNodes = 2_000_000

    static func milligrams(_ kg: Double) -> Int? {
        let scaled = (kg * mgPerKg).rounded()
        guard scaled.isFinite, scaled.magnitude < Double(Int.max) else { return nil }
        return Int(scaled)
    }

    static func kilograms(_ mg: Int) -> Double {
        Double(mg) / mgPerKg
    }

    // MARK: Barbell loading

    /// Heaviest loadable weight not exceeding `targetKg`.
    ///
    /// Deliberately never overshoots, for the reason already stated at
    /// ``Mass/roundDown(_:toNearest:)``: coming in one increment light costs you
    /// almost nothing, while coming in heavy can cost you the set and, on a
    /// near-limit lift, more than that.
    ///
    /// Returns `nil` only when the inputs are unusable. A target below the bar's
    /// own weight yields the bare bar rather than `nil`, because that *is* the
    /// answer — a 20 kg bar cannot express 15 kg.
    public static func solve(
        targetKg: Double,
        barKg: Double,
        plates: [PlateSpec]
    ) -> PlateSolution? {
        guard targetKg.isFinite, barKg.isFinite, barKg >= 0 else { return nil }
        guard let targetMg = milligrams(targetKg), let barMg = milligrams(barKg) else { return nil }

        let bare = PlateSolution(
            barKg: barKg,
            perSide: [],
            totalKg: barKg,
            targetKg: targetKg
        )

        // Nothing to add, or nothing to add it with.
        guard targetMg > barMg else { return bare }

        let available: [(mg: Int, count: Int, kg: Double)] = plates
            .filter { $0.countPerSide > 0 && $0.weightKg > 0 && $0.weightKg.isFinite }
            .sorted(by: >)
            .compactMap { spec in
                guard let mg = milligrams(spec.weightKg), mg > 0 else { return nil }
                return (mg: mg, count: spec.countPerSide, kg: spec.weightKg)
            }
        guard !available.isEmpty else { return bare }

        // Plates load in pairs, so solve for one side. Integer division floors,
        // which keeps the never-overshoot guarantee when the remainder is odd.
        let perSideTarget = (targetMg - barMg) / 2
        guard perSideTarget > 0 else { return bare }

        let search = bestCombination(
            target: perSideTarget,
            plates: available.map { (mg: $0.mg, count: $0.count) }
        )
        let counts = search.counts

        var perSide: [PlateLoad] = []
        var loadedMg = 0
        for (index, plate) in available.enumerated() where counts[index] > 0 {
            perSide.append(PlateLoad(weightKg: plate.kg, count: counts[index]))
            loadedMg += plate.mg * counts[index]
        }

        return PlateSolution(
            barKg: barKg,
            perSide: perSide,
            totalKg: kilograms(barMg + loadedMg * 2),
            targetKg: targetKg,
            searchWasTruncated: search.truncated
        )
    }

    /// Bounded exhaustive search for the plate combination summing closest to
    /// `target` without exceeding it.
    ///
    /// Exhaustive rather than greedy heaviest-first, because greedy strands
    /// itself. Asked for 25 kg per side from a set holding one 25 and two 10s,
    /// greedy takes the 25 and stops — correct here, but change the target to 20
    /// and greedy still reaches for the 25, cannot use it, and then has to know to
    /// back up. Any fix to greedy is backtracking wearing a hat, so this searches
    /// properly from the start.
    ///
    /// Tractable because the space is small: the standard metric set is
    /// 5×3×2×3×3×3×3 ≈ 2,400 combinations, and depth-first search with the two
    /// prunings below visits a small fraction of those.
    static func bestCombination(
        target: Int,
        plates: [(mg: Int, count: Int)]
    ) -> (counts: [Int], truncated: Bool) {
        var visited = 0
        var truncated = false
        var bestSum = 0
        var bestCounts = [Int](repeating: 0, count: plates.count)
        var counts = [Int](repeating: 0, count: plates.count)

        // Most that the plates from index i onward could contribute. Lets a branch
        // be abandoned as soon as it cannot beat what has already been found.
        //
        // **Capped at `target`, with checked arithmetic.** `mg * count` and the
        // running sum both overflow `Int` for a plate set carrying absurd weights or
        // counts, and `PlateSpec` decodes without bounds — so a hand-edited profile
        // could trap here on launch. Capping is not merely defensive: any remaining
        // capacity at or above the target prunes identically, so clamping loses no
        // pruning power at all, and it bounds `sum + remainingMax` below too.
        var remainingMax = [Int](repeating: 0, count: plates.count + 1)
        for index in stride(from: plates.count - 1, through: 0, by: -1) {
            let product = plates[index].mg.multipliedReportingOverflow(
                by: plates[index].count
            )
            let contribution = product.overflow ? target : Swift.min(product.partialValue, target)
            let running = remainingMax[index + 1].addingReportingOverflow(contribution)
            remainingMax[index] = running.overflow
                ? target
                : Swift.min(running.partialValue, target)
        }

        func search(_ index: Int, _ sum: Int) {
            visited += 1
            if visited > maximumSearchNodes {
                truncated = true
                return
            }
            if sum > bestSum {
                bestSum = sum
                bestCounts = counts
            }
            // Exact hit; no combination can do better than the target itself.
            if bestSum == target { return }
            guard index < plates.count else { return }
            if sum + remainingMax[index] <= bestSum { return }
            if truncated { return }

            let plate = plates[index]
            let maxUsable = min(plate.count, (target - sum) / plate.mg)

            // Descend heaviest-loaded-first so a strong solution is found early,
            // which makes the pruning above bite sooner.
            var used = maxUsable
            while used >= 0 {
                counts[index] = used
                search(index + 1, sum + used * plate.mg)
                if bestSum == target || truncated { break }
                used -= 1
            }
            counts[index] = 0
        }

        search(0, 0)
        return (counts: bestCounts, truncated: truncated)
    }

    // MARK: Any load style

    /// Nearest weight not exceeding `targetKg` that this user can actually load
    /// for the given style.
    ///
    /// Returns `nil` when the style has no loadable weight at all — a plank, a
    /// band, an unloadable pull-up. Callers must handle that rather than
    /// substituting zero, which would read as "lift nothing".
    public static func nearestLoadable(
        targetKg: Double,
        style: LoadStyle,
        profile: EquipmentProfile
    ) -> Double? {
        guard targetKg.isFinite, targetKg > 0 else { return nil }
        guard style.tracksWeight else { return nil }

        switch style {
        case .barbell:
            return solve(targetKg: targetKg, barKg: profile.barbellKg, plates: profile.plates)?
                .totalKg
        case .plateLoaded:
            // No bar weight to account for: plates go straight onto the carriage.
            return solve(targetKg: targetKg, barKg: 0, plates: profile.plates)?.totalKg
        case .dumbbellPair, .dumbbellSingle:
            return nearestDumbbell(targetKg: targetKg, profile: profile)
        case .cable:
            return snap(targetKg, to: profile.cableIncrementKg)
        case .machineStack:
            return snap(targetKg, to: profile.machineIncrementKg)
        case .bodyweightLoadable:
            return snap(targetKg, to: profile.smallestIncrementKg(for: style))
        case .bodyweight, .band, .timeOrDistance:
            return nil
        }
    }

    /// Nearest available dumbbell at or below target, capped by what the rack goes
    /// up to.
    private static func nearestDumbbell(targetKg: Double, profile: EquipmentProfile) -> Double? {
        let usable = profile.fixedDumbbellsKg.filter { $0 > 0 && $0.isFinite }
        if usable.isEmpty {
            guard profile.dumbbellIncrementKg > 0 else { return nil }
            let capped = profile.dumbbellMaxKg > 0
                ? min(targetKg, profile.dumbbellMaxKg)
                : targetKg
            return snap(capped, to: profile.dumbbellIncrementKg)
        }
        // A discrete rack: take the heaviest dumbbell that does not exceed target,
        // or the lightest one there is when even that is too heavy.
        if let atOrBelow = usable.filter({ $0 <= targetKg }).max() {
            return atOrBelow
        }
        return usable.min()
    }

    /// Round down to a multiple of `increment`, refusing rather than dividing by
    /// zero when the increment is unusable.
    private static func snap(_ value: Double, to increment: Double) -> Double? {
        guard increment > 0, increment.isFinite else { return nil }
        let snapped = Mass.roundDown(value, toNearest: increment)
        return snapped > 0 ? snapped : nil
    }
}

extension PlateMath {
    /// How to load a barbell for `weightKg`, as one line to read mid-workout:
    /// "Each side: 20 + 2×5 + 1.25", or `nil` when there is nothing to load (not a
    /// barbell lift, no weight yet, or the bare bar).
    ///
    /// Plates are named in the units you train in. When the plates on hand cannot
    /// make the exact weight, the line says what the bar will actually weigh.
    public static func loadingSummary(
        for weightKg: Double,
        style: LoadStyle,
        equipment: EquipmentProfile,
        units: UnitSystem
    ) -> String? {
        guard style == .barbell, weightKg > equipment.barbellKg,
              let solution = solve(
                  targetKg: weightKg, barKg: equipment.barbellKg, plates: equipment.plates
              ),
              !solution.perSide.isEmpty
        else { return nil }

        let plates = solution.perSide.map { load in
            let plate = Mass.display(load.weightKg, in: units)
                .formatted(.number.precision(.fractionLength(0...2)))
            return load.count > 1 ? "\(load.count)×\(plate)" : plate
        }
        var summary = "Each side: " + plates.joined(separator: " + ")
        if abs(solution.totalKg - weightKg) > 0.01 {
            summary += " (\(Mass.formatted(solution.totalKg, in: units)) on the bar)"
        }
        return summary
    }
}
