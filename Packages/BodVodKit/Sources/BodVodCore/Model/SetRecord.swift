import Foundation

/// What kind of set this is. Affects volume accounting, progression, and
/// personal-record detection.
public enum SetKind: String, CaseIterable, Codable, Sendable, Hashable {
    /// Ramp-up work. Deliberately excluded from volume and PR calculations —
    /// counting warmups would inflate weekly volume and make the recovery model
    /// think you did far more work than you did.
    case warmup
    /// A normal hard set. This is what volume is counted from.
    case working
    /// A lighter set after a top set, common in strength programming.
    case backoff
    /// Immediately after a working set with reduced load, no real rest.
    case dropSet = "drop_set"
    /// "As many reps as possible." Used to recalibrate strength estimates.
    case amrap
    /// Taken to genuine momentary muscular failure.
    case failure

    public var displayName: String {
        switch self {
        case .warmup: "Warm-up"
        case .working: "Working"
        case .backoff: "Back-off"
        case .dropSet: "Drop Set"
        case .amrap: "AMRAP"
        case .failure: "To Failure"
        }
    }

    /// Whether this set counts toward weekly volume and fatigue.
    public var countsTowardVolume: Bool {
        self != .warmup
    }

    /// Whether this set is eligible to set a personal record. Drop sets are
    /// excluded because they are performed pre-fatigued, so a "PR" there reflects
    /// the preceding set, not a genuine strength gain.
    public var eligibleForPR: Bool {
        switch self {
        case .working, .amrap, .failure: true
        case .warmup, .backoff, .dropSet: false
        }
    }
}

/// Which limb a unilateral set was performed with.
public enum Side: String, CaseIterable, Codable, Sendable, Hashable {
    case left, right
    /// Both limbs worked simultaneously, or the exercise is bilateral.
    case both

    public var displayName: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .both: "Both"
        }
    }
}

/// One set, performed or planned.
///
/// The same type covers both: a generated workout arrives as sets with
/// `isCompleted == false` holding *prescribed* values, and logging a set fills in
/// what actually happened. Keeping one type means the UI never has to reconcile
/// "planned" and "actual" models, and the diff between prescribed and achieved
/// stays available for the progression engine to learn from.
///
/// **`weightKg` is always kilograms.** See ``UnitSystem``.
public struct SetRecord: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID
    public var kind: SetKind

    /// Reps completed, or prescribed if not yet completed.
    public var reps: Int
    /// Load in kilograms. For ``LoadStyle/dumbbellPair`` this is per hand. For
    /// ``LoadStyle/bodyweightLoadable`` it is the *added* load, which may be
    /// negative for assisted work.
    public var weightKg: Double

    /// Reps in reserve — how many more you could have done. `0` means failure.
    ///
    /// Optional because demanding it would add friction to every single set, and
    /// friction is what stops people logging. But when present it is the single
    /// most useful number in the app: it turns "you lifted 80 kg for 8" into "you
    /// lifted 80 kg for 8 with 2 left", which is what actually determines whether
    /// the load should go up. Fitbod never asks, and so has to guess.
    public var rir: Double?

    public var isCompleted: Bool
    public var completedAt: Date?
    /// Actual rest taken before this set, in seconds. Recorded by the timer.
    public var restSecondsTaken: Int?

    /// For time-based work: planks, carries, sled pushes.
    public var durationSeconds: Int?
    /// For distance-based work: carries, sled, sprints.
    public var distanceMeters: Double?

    /// Which side, for unilateral exercises.
    public var side: Side?
    /// Resistance band colour or level, for banded work where weight is meaningless.
    public var bandLevel: String?
    public var notes: String?

    public init(
        id: UUID = UUID(),
        kind: SetKind = .working,
        reps: Int = 0,
        weightKg: Double = 0,
        rir: Double? = nil,
        isCompleted: Bool = false,
        completedAt: Date? = nil,
        restSecondsTaken: Int? = nil,
        durationSeconds: Int? = nil,
        distanceMeters: Double? = nil,
        side: Side? = nil,
        bandLevel: String? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.reps = max(0, reps)
        self.weightKg = weightKg
        self.rir = rir
        self.isCompleted = isCompleted
        self.completedAt = completedAt
        self.restSecondsTaken = restSecondsTaken
        self.durationSeconds = durationSeconds
        self.distanceMeters = distanceMeters
        self.side = side
        self.bandLevel = bandLevel
        self.notes = notes
    }
}

extension SetRecord {
    enum CodingKeys: String, CodingKey {
        case id, kind, reps, weightKg, rir, isCompleted, completedAt, restSecondsTaken
        case durationSeconds, distanceMeters, side, bandLevel, notes
    }

    /// Lenient decoding so that hand-edited or third-party-converted import files
    /// do not fail wholesale over a missing optional field.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decodeIfPresent(SetKind.self, forKey: .kind) ?? .working
        reps = max(0, try c.decodeIfPresent(Int.self, forKey: .reps) ?? 0)
        weightKg = try c.decodeIfPresent(Double.self, forKey: .weightKg) ?? 0
        rir = try c.decodeIfPresent(Double.self, forKey: .rir)
        isCompleted = try c.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        restSecondsTaken = try c.decodeIfPresent(Int.self, forKey: .restSecondsTaken)
        durationSeconds = try c.decodeIfPresent(Int.self, forKey: .durationSeconds)
        distanceMeters = try c.decodeIfPresent(Double.self, forKey: .distanceMeters)
        side = try c.decodeIfPresent(Side.self, forKey: .side)
        bandLevel = try c.decodeIfPresent(String.self, forKey: .bandLevel)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
    }

    /// Volume load for this set: reps × weight, the classic tonnage measure.
    ///
    /// Returns 0 for warmups and for sets that are not yet completed, so
    /// in-progress workouts never inflate today's numbers.
    public var volumeLoadKg: Double {
        guard isCompleted, kind.countsTowardVolume else { return 0 }
        return Double(reps) * max(0, weightKg)
    }

    /// Effort as a 0...1 fraction, derived from reps in reserve.
    ///
    /// A set with 0 RIR is maximally effortful; by roughly 5 RIR the set
    /// contributes little to hypertrophy. When RIR was not recorded, assume 2 —
    /// the middle of the productive range, and what most people actually do when
    /// told to "leave a couple in the tank".
    public var effort: Double {
        let reserve = rir ?? 2.0
        return min(max(1.0 - (reserve / 5.0), 0.1), 1.0)
    }

    /// Whether this set has enough information to estimate a 1RM from.
    public var isEstimable: Bool {
        isCompleted && reps > 0 && weightKg > 0
    }
}
