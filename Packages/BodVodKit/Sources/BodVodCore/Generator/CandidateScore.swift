import Foundation

/// Why an exercise scored the way it did.
///
/// Every axis is kept, not just the total, because the whole promise of this app is
/// that it shows its reasoning. "Lat pulldown, 0.71" is a number to shrug at; "your
/// lats are 6 sets under their weekly minimum, they are 84% recovered, and you have
/// done no pulling today" is a claim you can disagree with — and disagreeing with it
/// is how you find out the model is wrong.
public struct CandidateScore: Sendable, Hashable {
    /// How badly the exercise's muscles need volume, 0…1. The primary driver.
    public let volumeDeficit: Double
    /// How recovered those muscles and their joints are, 0…1.
    public let freshness: Double
    /// Whether this movement pattern is under-represented, 0…1.
    public let patternBalance: Double
    /// How long since you last did it, 0…1. Rewards variety without demanding it.
    public let novelty: Double
    /// How well the exercise's character matches the training goal, 0…1.
    public let goalFit: Double
    /// Stimulus per unit of fatigue, 0…1.
    public let efficiency: Double

    /// Weighted sum, 0…1.
    public let total: Double
    /// One sentence, written to be read.
    public let rationale: String

    // MARK: Weights
    //
    // These sum to 1.0, so `total` stays on the same 0…1 scale as its parts.

    /// Volume deficit dominates: the point of the generator is to train what is
    /// under-trained, and every other axis is a modifier on that.
    public static let volumeDeficitWeight = 0.36
    /// Freshness is second because prescribing a fatigued muscle wastes the session
    /// even when the volume is owed.
    public static let freshnessWeight = 0.24
    public static let patternBalanceWeight = 0.14
    /// Enough to shift selection between a strength and an endurance goal, not enough
    /// to override a starved muscle. A goal should colour the session, not dictate it.
    public static let goalFitWeight = 0.12
    public static let noveltyWeight = 0.08
    /// Cut when `goalFit` arrived, and deliberately.
    ///
    /// `Exercise.stimulusToFatigue` favours machine isolation work unconditionally, so
    /// at a higher weight it pulled a strength user toward cable exercises. `goalFit`
    /// now answers the compound-versus-isolation question with the goal in hand, which
    /// is the same question asked properly — so this keeps only the residual value of
    /// preferring efficient work among otherwise equal candidates.
    public static let efficiencyWeight = 0.06

    init(
        volumeDeficit: Double,
        freshness: Double,
        patternBalance: Double,
        novelty: Double,
        goalFit: Double,
        efficiency: Double,
        rationale: String
    ) {
        func clamp(_ value: Double) -> Double {
            guard value.isFinite else { return 0 }
            return min(max(value, 0), 1)
        }

        self.volumeDeficit = clamp(volumeDeficit)
        self.freshness = clamp(freshness)
        self.patternBalance = clamp(patternBalance)
        self.novelty = clamp(novelty)
        self.goalFit = clamp(goalFit)
        self.efficiency = clamp(efficiency)
        self.rationale = rationale

        total = self.volumeDeficit * Self.volumeDeficitWeight
            + self.freshness * Self.freshnessWeight
            + self.patternBalance * Self.patternBalanceWeight
            + self.novelty * Self.noveltyWeight
            + self.goalFit * Self.goalFitWeight
            + self.efficiency * Self.efficiencyWeight
    }

    /// The axes, largest contribution first — for a UI that wants to show the
    /// breakdown rather than just the sentence.
    public var contributions: [(axis: String, value: Double, weighted: Double)] {
        [
            ("Volume needed", volumeDeficit, volumeDeficit * Self.volumeDeficitWeight),
            ("Freshness", freshness, freshness * Self.freshnessWeight),
            ("Pattern balance", patternBalance, patternBalance * Self.patternBalanceWeight),
            ("Not done recently", novelty, novelty * Self.noveltyWeight),
            ("Fits your goal", goalFit, goalFit * Self.goalFitWeight),
            ("Efficiency", efficiency, efficiency * Self.efficiencyWeight),
        ]
        .sorted { $0.weighted > $1.weighted }
    }
}
