import Foundation

/// Why a prescription came out the way it did.
///
/// A structured reason rather than a prose string, so the UI can branch on it,
/// colour it, and translate it — while ``explanation`` keeps the human-readable
/// version in one place. Showing the reasoning is a stated goal of the app: a
/// number you can argue with beats a number you shrug at.
public enum ProgressionReason: String, CaseIterable, Codable, Sendable, Hashable {
    /// Never logged before, so there is nothing to progress from.
    case noHistory
    /// Hit the top of the rep range with reps to spare. Load goes up.
    case earnedIncrease
    /// Within the rep range and it felt easy. Add a rep before adding load.
    case repProgression
    /// Hit the top of the range but it was a grind. Repeat it before adding load.
    case consolidate
    /// Fell short of the rep range. Load comes down.
    case backOff
    /// Weekly volume for the primary muscle is past MRV.
    case deloadVolume
    /// Systemic fatigue is too high to load this productively.
    case deloadFatigue
    /// Earned an increase, but the next loadable weight is out of reach — the
    /// dumbbell rack or the plate set has run out.
    case atEquipmentCeiling
    /// Earned an increase, but the smallest achievable jump is bigger than the
    /// increase warranted. Add a rep instead.
    case incrementTooCoarse

    public var displayName: String {
        switch self {
        case .noHistory: "First time"
        case .earnedIncrease: "Load up"
        case .repProgression: "Add a rep"
        case .consolidate: "Repeat"
        case .backOff: "Back off"
        case .deloadVolume: "Deload"
        case .deloadFatigue: "Deload"
        case .atEquipmentCeiling: "Equipment limit"
        case .incrementTooCoarse: "Add a rep"
        }
    }

    /// One sentence explaining the decision, written to be read mid-workout.
    public var explanation: String {
        switch self {
        case .noHistory:
            "No history for this lift yet — log a set and the next one will be calibrated."
        case .earnedIncrease:
            "You finished the top of the rep range with reps left in reserve, so the load goes up."
        case .repProgression:
            "That felt easier than target, so add a rep at the same weight before loading up."
        case .consolidate:
            "You reached the top of the range but it was a grind. Repeat it before adding load."
        case .backOff:
            "You came in under the rep range last time, so the load comes down to where you can hit it."
        case .deloadVolume:
            "Weekly volume for this muscle is past what you can recover from. Lighter week."
        case .deloadFatigue:
            "Systemic fatigue is high. Loading this hard now costs more than it builds."
        case .atEquipmentCeiling:
            "You have earned more load, but there is nothing heavier available. Add reps instead."
        case .incrementTooCoarse:
            "The smallest weight jump available is a bigger step than you have earned. Add a rep."
        }
    }

    /// Whether this reason represents forward progress, for UI emphasis.
    public var isProgress: Bool {
        switch self {
        case .earnedIncrease, .repProgression: true
        case .noHistory, .consolidate, .backOff, .deloadVolume, .deloadFatigue,
             .atEquipmentCeiling, .incrementTooCoarse: false
        }
    }
}

/// What to do for one exercise, next time.
///
/// Produced by ``ProgressionEngine``. A prescription is advice, not a record —
/// turning it into `SetRecord`s with `isCompleted == false` is the app's job, and
/// the fact that `SetRecord` covers both planned and performed sets is why no
/// separate "planned set" type exists.
public struct Prescription: Codable, Sendable, Hashable {
    public let exerciseID: String
    /// How many working sets.
    public let sets: Int
    /// Reps to aim for on each working set.
    public let reps: Int
    /// The rep range this sits inside, for display as "8 (6–12)".
    public let repRange: RepRange
    /// Load in kilograms, guaranteed loadable with the user's equipment.
    ///
    /// `nil` when the exercise has no meaningful weight — a plank, a band, an
    /// unloadable pull-up. Callers must not substitute zero, which would read as
    /// "lift nothing".
    public let weightKg: Double?
    /// Reps to leave in reserve.
    public let targetRIR: Double
    public let restSeconds: Int
    public let reason: ProgressionReason
    /// Change from the last logged weight, in kilograms. `nil` with no history.
    public let changeFromLastKg: Double?

    public init(
        exerciseID: String,
        sets: Int,
        reps: Int,
        repRange: RepRange,
        weightKg: Double?,
        targetRIR: Double,
        restSeconds: Int,
        reason: ProgressionReason,
        changeFromLastKg: Double? = nil
    ) {
        self.exerciseID = exerciseID
        self.sets = max(1, sets)
        self.reps = max(1, reps)
        self.repRange = repRange
        self.weightKg = weightKg
        self.targetRIR = max(0, targetRIR)
        self.restSeconds = max(15, restSeconds)
        self.reason = reason
        self.changeFromLastKg = changeFromLastKg
    }
}

extension Prescription {
    /// Whether the load went up relative to last time.
    public var isIncrease: Bool {
        (changeFromLastKg ?? 0) > 0.001
    }

    /// Whether the load came down relative to last time.
    public var isDecrease: Bool {
        (changeFromLastKg ?? 0) < -0.001
    }

    /// Compact description for a workout card: `"3 × 8 @ 82.5 kg"`.
    public func summary(in units: UnitSystem = .metric) -> String {
        let target = "\(sets) × \(reps)"
        guard let weightKg else { return target }
        return "\(target) @ \(Mass.formatted(weightKg, in: units))"
    }
}
