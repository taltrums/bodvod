import Foundation

/// The kind of best-ever result being tracked.
///
/// Four kinds rather than one, because "personal record" is ambiguous and the
/// ambiguity hides progress. Adding a rep at the same weight *is* progress even
/// though the weight did not go up, and a lifter grinding out a heavier single
/// while their estimated max falls is getting worse at a flattering number.
public enum PRKind: String, CaseIterable, Codable, Sendable, Hashable {
    /// Heaviest weight lifted for at least one rep.
    case heaviestWeight = "heaviest_weight"
    /// Best estimated one-rep max across any rep count.
    case estimatedOneRepMax = "estimated_one_rep_max"
    /// Most reps achieved at a given weight.
    case repsAtWeight = "reps_at_weight"
    /// Highest single-set volume load (reps × weight).
    case setVolume = "set_volume"

    public var displayName: String {
        switch self {
        case .heaviestWeight: "Heaviest Weight"
        case .estimatedOneRepMax: "Estimated 1RM"
        case .repsAtWeight: "Rep Record"
        case .setVolume: "Set Volume"
        }
    }
}

/// A best-ever result for one exercise.
public struct PersonalRecord: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID
    public var exerciseID: String
    public var kind: PRKind

    /// The record value. Kilograms for weight and e1RM records, reps for rep
    /// records, kilograms of volume load for set-volume records.
    public var value: Double
    /// Reps performed when the record was set. Gives `heaviestWeight` and
    /// `setVolume` records their context.
    public var reps: Int
    /// Weight used, in kilograms. Identifies which weight a `repsAtWeight` record
    /// belongs to.
    public var weightKg: Double

    public var achievedAt: Date
    /// The session the record came from, so the UI can link straight to it.
    public var sessionID: UUID?

    public init(
        id: UUID = UUID(),
        exerciseID: String,
        kind: PRKind,
        value: Double,
        reps: Int,
        weightKg: Double,
        achievedAt: Date,
        sessionID: UUID? = nil
    ) {
        self.id = id
        self.exerciseID = exerciseID
        self.kind = kind
        self.value = value
        self.reps = reps
        self.weightKg = weightKg
        self.achievedAt = achievedAt
        self.sessionID = sessionID
    }
}

extension PersonalRecord {
    enum CodingKeys: String, CodingKey {
        case id, exerciseID, kind, value, reps, weightKg, achievedAt, sessionID
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        exerciseID = try c.decode(String.self, forKey: .exerciseID)
        kind = try c.decode(PRKind.self, forKey: .kind)
        value = try c.decode(Double.self, forKey: .value)
        reps = try c.decodeIfPresent(Int.self, forKey: .reps) ?? 0
        weightKg = try c.decodeIfPresent(Double.self, forKey: .weightKg) ?? 0
        achievedAt = try c.decode(Date.self, forKey: .achievedAt)
        sessionID = try c.decodeIfPresent(UUID.self, forKey: .sessionID)
    }

    /// Whether `candidate` beats this record. Compares only like with like:
    /// a rep record at 80 kg says nothing about a rep record at 100 kg.
    public func isBeaten(by candidate: PersonalRecord) -> Bool {
        guard candidate.exerciseID == exerciseID, candidate.kind == kind else { return false }
        if kind == .repsAtWeight {
            guard abs(candidate.weightKg - weightKg) < 0.01 else { return false }
        }
        return candidate.value > value
    }
}
