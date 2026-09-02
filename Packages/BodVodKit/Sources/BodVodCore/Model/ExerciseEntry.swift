import Foundation

/// One exercise within a workout, together with its sets.
public struct ExerciseEntry: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID
    /// References ``Exercise/id``. Stored as a slug rather than embedding the
    /// exercise so that improving a catalog entry retroactively improves history,
    /// and so a session row stays small.
    public var exerciseID: String
    /// Position within the workout.
    public var order: Int

    /// Sets in performed order, warmups included.
    public var sets: [SetRecord]

    /// Exercises sharing a superset group are alternated with no rest between
    /// them. `nil` means the exercise stands alone.
    ///
    /// A plain integer rather than a nested structure: supersets are a *grouping*
    /// of entries, and nesting them would make reordering, swapping, and deleting
    /// an exercise mid-workout far more fiddly than it needs to be.
    public var supersetGroup: Int?

    /// Rest target in seconds. Seeded from ``Exercise/defaultRestSeconds`` but
    /// editable per workout.
    public var targetRestSeconds: Int?
    public var notes: String?

    public init(
        id: UUID = UUID(),
        exerciseID: String,
        order: Int,
        sets: [SetRecord] = [],
        supersetGroup: Int? = nil,
        targetRestSeconds: Int? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.exerciseID = exerciseID
        self.order = order
        self.sets = sets
        self.supersetGroup = supersetGroup
        self.targetRestSeconds = targetRestSeconds
        self.notes = notes
    }
}

extension ExerciseEntry {
    enum CodingKeys: String, CodingKey {
        case id, exerciseID, order, sets, supersetGroup, targetRestSeconds, notes
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        exerciseID = try c.decode(String.self, forKey: .exerciseID)
        order = try c.decodeIfPresent(Int.self, forKey: .order) ?? 0
        sets = try c.decodeIfPresent([SetRecord].self, forKey: .sets) ?? []
        supersetGroup = try c.decodeIfPresent(Int.self, forKey: .supersetGroup)
        targetRestSeconds = try c.decodeIfPresent(Int.self, forKey: .targetRestSeconds)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
    }

    /// Sets that count toward volume and have actually been done.
    public var completedWorkingSets: [SetRecord] {
        sets.filter { $0.isCompleted && $0.kind.countsTowardVolume }
    }

    public var completedSetCount: Int {
        sets.count { $0.isCompleted }
    }

    /// True once every set has been logged.
    public var isFinished: Bool {
        !sets.isEmpty && sets.allSatisfy(\.isCompleted)
    }

    public var totalVolumeLoadKg: Double {
        sets.reduce(0) { $0 + $1.volumeLoadKg }
    }

    /// Heaviest completed working weight, for quick "top set" display.
    public var topSetWeightKg: Double? {
        completedWorkingSets.map(\.weightKg).max()
    }

    /// The next set awaiting completion, which is what the logging UI focuses on.
    public var nextPendingSet: SetRecord? {
        sets.first { !$0.isCompleted }
    }
}
