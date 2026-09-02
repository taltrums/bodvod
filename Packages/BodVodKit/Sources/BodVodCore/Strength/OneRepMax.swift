import Foundation

// MARK: - Formulas

/// A published formula for estimating a one-rep max from a submaximal set.
///
/// Three rather than one, because they disagree — and the disagreement is
/// informative. Below roughly 6 reps they land within a percent or two of each
/// other; by 15 reps they can differ by 10% or more. Reporting a single number
/// there would be false precision, so ``OneRepMax`` blends them and publishes the
/// spread as a confidence band.
///
/// `CodingKeyRepresentable` so that `[OneRepMaxFormula: Double]` encodes as a
/// readable JSON object rather than Swift's default flat alternating array, the
/// same reason ``Joint`` conforms.
public enum OneRepMaxFormula:
    String, CaseIterable, Codable, Sendable, Hashable, CodingKeyRepresentable
{
    /// `w × (1 + reps/30)`. Linear, and the most widely used. Optimistic at high
    /// reps, where it eventually claims a 20-rep set predicts a 1.67× max.
    case epley
    /// `w × 36/(37 − reps)`. Agrees closely with Epley in the 5–10 range and is
    /// more conservative above it. Undefined at 37 reps, where the denominator
    /// reaches zero.
    case brzycki
    /// `w × reps^0.10`. A power curve, the most conservative of the three at high
    /// reps, which is what keeps the blend honest for endurance-range sets.
    case lombardi

    public var displayName: String {
        switch self {
        case .epley: "Epley"
        case .brzycki: "Brzycki"
        case .lombardi: "Lombardi"
        }
    }

    /// Highest rep count this formula produces a usable answer for.
    ///
    /// Brzycki is the only one with a hard mathematical limit, but all three are
    /// extrapolating well past their evidence by 20 reps. The cap is not a
    /// correctness boundary so much as an honesty one.
    public var maximumReps: Double {
        switch self {
        case .brzycki: 30 // 36/(37−30) is already a 5.1× multiplier; beyond is fiction
        case .epley, .lombardi: 30
        }
    }

    /// Estimate a one-rep max from a set taken to failure.
    ///
    /// Returns `nil` rather than a wrong number when the inputs are unusable —
    /// non-positive load, fewer than one rep, past this formula's rep ceiling, or
    /// a non-finite result. A NaN estimate would propagate silently into personal
    /// records and prescribed loads, which is exactly the class of bug the test
    /// harness was built to catch.
    public func estimate(weightKg: Double, reps: Double) -> Double? {
        guard weightKg.isFinite, reps.isFinite, weightKg > 0, reps >= 1 else { return nil }
        guard reps <= maximumReps else { return nil }

        // A single rep *is* the one-rep max; there is nothing to estimate. Worth
        // special-casing because plain Epley returns 1.033× here, so a logged
        // heavy single would otherwise report a max 3% above what was lifted.
        guard reps > 1 else { return weightKg }

        let estimate: Double = switch self {
        case .epley:
            weightKg * (1 + reps / 30)
        case .brzycki:
            weightKg * 36 / (37 - reps)
        case .lombardi:
            weightKg * pow(reps, 0.10)
        }

        guard estimate.isFinite, estimate > 0 else { return nil }
        return estimate
    }
}

// MARK: - Estimate

/// A blended one-rep-max estimate with its uncertainty made explicit.
///
/// The per-formula values are kept rather than discarded so the UI can show its
/// working. "Your estimated max is 142 kg" invites a shrug; "138–147 kg, from a
/// set of 8 at 110 kg, three formulas agreeing within 6%" can be argued with,
/// and being able to argue with the number is the point of this app.
public struct StrengthEstimate: Codable, Sendable, Hashable {
    /// Blended estimate in kilograms — the mean of the formulas that applied.
    public let valueKg: Double
    /// Low end of the confidence band.
    public let lowKg: Double
    /// High end of the confidence band.
    public let highKg: Double
    /// How much to trust this, 0…1. Driven by rep count and by how far the
    /// formulas disagreed.
    public let confidence: Double
    /// What each formula said, for display and for debugging a surprising result.
    public let byFormula: [OneRepMaxFormula: Double]
    /// Reps used for the estimate, including any reps left in reserve.
    public let effectiveReps: Double
    /// Load actually moved, after bodyweight and per-hand corrections.
    public let totalLoadKg: Double

    /// Width of the band as a fraction of the estimate. Handy for deciding
    /// whether to show a range or a single number.
    public var relativeSpread: Double {
        guard valueKg > 0 else { return 0 }
        return (highKg - lowKg) / valueKg
    }
}

// MARK: - Estimation

/// One-rep-max estimation.
///
/// A namespace of pure functions over sets, matching how ``Mass`` is organised:
/// the engine is full of these and none of them need identity or state.
public enum OneRepMax {
    /// Rep count above which the formulas diverge enough that confidence starts
    /// falling. Below this they agree closely enough to treat as one number.
    static let confidentRepCeiling: Double = 6
    /// Confidence floor. Never zero — a 20-rep set is weak evidence, not *no*
    /// evidence, and returning zero would make callers divide by it.
    static let minimumConfidence: Double = 0.30

    // MARK: Load interpretation

    /// Total load actually moved by a set, in kilograms.
    ///
    /// This is where most trackers quietly go wrong. `SetRecord.weightKg` means
    /// different things depending on ``LoadStyle``: per hand for a dumbbell pair,
    /// *added* load for a weighted pull-up. Comparing those as bare numbers makes
    /// strength trends meaningless, so every caller goes through here.
    ///
    /// Returns `nil` when no meaningful weight exists — a plank, a band, or a
    /// bodyweight lift with no recorded bodyweight to add in.
    public static func totalLoadKg(
        set: SetRecord,
        exercise: Exercise,
        bodyweightKg: Double? = nil
    ) -> Double? {
        guard exercise.loadStyle.tracksWeight else { return nil }
        guard set.weightKg.isFinite else { return nil }

        var load = set.weightKg

        // Logged per hand, but both hands are working.
        if exercise.loadStyle == .dumbbellPair {
            load *= 2
        }

        // A weighted pull-up at +20 kg is really an ~100 kg lift. Added load may
        // be negative for assisted work, which the addition handles correctly.
        if exercise.loadStyle.includesBodyweight {
            guard let bodyweightKg, bodyweightKg.isFinite, bodyweightKg > 0 else { return nil }
            load += bodyweightKg
        }

        guard load.isFinite, load > 0 else { return nil }
        return load
    }

    /// Reps to feed the formulas: what was performed, plus what was left in
    /// reserve.
    ///
    /// A set of 8 with 2 RIR predicts the same max as a set of 10 to failure, so
    /// ignoring RIR systematically *understates* strength for anyone training
    /// short of failure — which, correctly programmed, is most sets.
    ///
    /// When RIR was not recorded, assume 0 rather than ``SetRecord/effort``'s
    /// assumption of 2. The asymmetry is deliberate: for fatigue, guessing the
    /// middle of the range is right; for a number that will be used to prescribe
    /// load, guessing low is safe and guessing high puts you under a bar you
    /// cannot lift.
    public static func effectiveReps(for set: SetRecord) -> Double {
        Double(set.reps) + max(0, set.rir ?? 0)
    }

    // MARK: Estimation

    /// Estimate a one-rep max from a raw load and rep count taken to failure.
    ///
    /// Returns `nil` when no formula applied, rather than inventing a number from
    /// nothing.
    public static func estimate(weightKg: Double, reps: Double) -> StrengthEstimate? {
        var values: [OneRepMaxFormula: Double] = [:]
        for formula in OneRepMaxFormula.allCases {
            if let value = formula.estimate(weightKg: weightKg, reps: reps) {
                values[formula] = value
            }
        }

        guard !values.isEmpty else { return nil }
        let all = Array(values.values)
        let blended = all.reduce(0, +) / Double(all.count)
        guard blended.isFinite, blended > 0 else { return nil }

        let lowest = all.min() ?? blended
        let highest = all.max() ?? blended

        // Two independent sources of doubt, multiplied. Rep count: the formulas
        // are fitted on low-rep data and extrapolate past it. Disagreement: when
        // they diverge, at most one of them can be right.
        let repPenalty = max(0, reps - confidentRepCeiling) * 0.05
        let repConfidence = min(max(1 - repPenalty, minimumConfidence), 1)
        let disagreement = (highest - lowest) / blended
        let agreementConfidence = min(max(1 - disagreement * 2, minimumConfidence), 1)
        let confidence = min(max(repConfidence * agreementConfidence, minimumConfidence), 1)

        // Widen the raw min/max by the residual uncertainty. Three formulas
        // agreeing does not mean they are right — they share the same fitting
        // assumptions — so a band of literally zero width at 1 rep would overstate
        // what is known.
        let widen = blended * (1 - confidence) * 0.10

        return StrengthEstimate(
            valueKg: blended,
            lowKg: max(0, lowest - widen),
            highKg: highest + widen,
            confidence: confidence,
            byFormula: values,
            effectiveReps: reps,
            totalLoadKg: weightKg
        )
    }

    /// Estimate a one-rep max from a logged set.
    ///
    /// Returns `nil` for sets that cannot support an estimate: warmups excluded
    /// upstream by ``SetKind/eligibleForPR``, incomplete sets, zero-rep sets, and
    /// load styles with no meaningful weight.
    public static func estimate(
        set: SetRecord,
        exercise: Exercise,
        bodyweightKg: Double? = nil
    ) -> StrengthEstimate? {
        guard set.isEstimable else { return nil }
        guard let load = totalLoadKg(set: set, exercise: exercise, bodyweightKg: bodyweightKg)
        else { return nil }
        return estimate(weightKg: load, reps: effectiveReps(for: set))
    }

    /// Best estimate across many sets, which is what a personal record should be
    /// built from.
    ///
    /// A heavy triple and a long set of twelve can each be someone's best
    /// evidence on a given day, and which one wins is not predictable — so take
    /// the maximum rather than trusting the heaviest set.
    public static func best(
        sets: [(set: SetRecord, exercise: Exercise)],
        bodyweightKg: Double? = nil
    ) -> StrengthEstimate? {
        sets
            .filter { $0.set.kind.eligibleForPR }
            .compactMap { estimate(set: $0.set, exercise: $0.exercise, bodyweightKg: bodyweightKg) }
            .max { $0.valueKg < $1.valueKg }
    }

    // MARK: Intensity

    /// Fraction of one-rep max that a set of `reps` reps to failure represents,
    /// 0…1.
    ///
    /// The inverse of the blend: if 10 reps predicts a 1.31× max, then a set of 10
    /// is being performed at roughly 76% of max. This gives the fatigue model an
    /// intensity axis from rep count alone, with no strength history required —
    /// which matters because a brand-new user has none, and a model that cannot
    /// say anything until it has weeks of data is a model nobody sees working.
    public static func intensityFraction(reps: Double) -> Double {
        guard reps.isFinite, reps >= 1 else { return 1 }
        guard let estimate = estimate(weightKg: 100, reps: reps), estimate.valueKg > 0 else {
            return 1
        }
        return min(max(100 / estimate.valueKg, 0), 1)
    }

    /// Intensity of a logged set, 0…1, from its rep count including reps in
    /// reserve. A set stopped 4 shy of failure is genuinely easier than the same
    /// load taken to the floor.
    public static func intensityFraction(for set: SetRecord) -> Double {
        intensityFraction(reps: effectiveReps(for: set))
    }
}
