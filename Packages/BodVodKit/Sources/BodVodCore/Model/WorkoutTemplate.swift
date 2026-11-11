import Foundation

/// One exercise's place in a template.
public struct TemplateItem: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    /// References ``Exercise/id``.
    public var exerciseID: String
    public var order: Int
    /// How many working sets.
    public var sets: Int
    /// Target reps.
    ///
    /// A starting point, not a commitment: ``WorkoutTemplate/instantiate`` lets the
    /// progression engine override it from your history, because a template written six
    /// months ago should not hold you at the rep count you could manage then.
    public var reps: Int

    public init(
        id: UUID = UUID(),
        exerciseID: String,
        order: Int,
        sets: Int = 3,
        reps: Int = 8
    ) {
        self.id = id
        self.exerciseID = exerciseID
        self.order = order
        self.sets = min(max(1, sets), 20)
        self.reps = min(max(1, reps), 100)
    }
}

extension TemplateItem {
    enum CodingKeys: String, CodingKey {
        case id, exerciseID, order, sets, reps
    }

    /// Decodes through the memberwise initialiser so the bounds apply.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            exerciseID: try c.decode(String.self, forKey: .exerciseID),
            order: try c.decodeIfPresent(Int.self, forKey: .order) ?? 0,
            sets: try c.decodeIfPresent(Int.self, forKey: .sets) ?? 3,
            reps: try c.decodeIfPresent(Int.self, forKey: .reps) ?? 8
        )
    }
}

/// A reusable workout shape — "my push day".
///
/// **A template stores the shape, never the loads.**
///
/// That is the whole design. Freezing weights into a template would mean a routine
/// written in January still prescribing January's numbers in June, quietly capping your
/// progress at whatever you could lift when you wrote it — and progressive overload is
/// the entire point of the app. So a template records *which exercises, in what order,
/// for how many sets*, and the load is supplied fresh by ``ProgressionEngine`` every
/// time it is used, from your history as it stands that day.
///
/// The consequence worth knowing: the same template gets progressively harder on its
/// own. That is intended.
public struct WorkoutTemplate: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var name: String
    public var items: [TemplateItem]
    public var createdAt: Date
    /// When it was last turned into a workout, so the list can lead with what you
    /// actually use.
    public var lastUsedAt: Date?

    /// Longest name kept, so a pasted essay cannot break every list that shows it.
    public static let maximumNameLength = 60
    /// Most exercises in one template.
    public static let maximumItems = 20

    public init(
        id: UUID = UUID(),
        name: String,
        items: [TemplateItem],
        createdAt: Date,
        lastUsedAt: Date? = nil
    ) {
        self.id = id
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = String((trimmed.isEmpty ? "Untitled" : trimmed)
            .prefix(Self.maximumNameLength))
        // Renumbered densely on the way in, so `order` can never develop gaps or
        // duplicates however the array was assembled.
        self.items = Array(items.sorted { $0.order < $1.order }.prefix(Self.maximumItems))
            .enumerated()
            .map { index, item in
                var renumbered = item
                renumbered.order = index
                return renumbered
            }
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
    }
}

extension WorkoutTemplate {
    enum CodingKeys: String, CodingKey {
        case id, name, items, createdAt, lastUsedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            name: try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled",
            items: try c.decodeIfPresent([TemplateItem].self, forKey: .items) ?? [],
            createdAt: try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(
                timeIntervalSince1970: 0
            ),
            lastUsedAt: try c.decodeIfPresent(Date.self, forKey: .lastUsedAt)
        )
    }

    public var isEmpty: Bool { items.isEmpty }
    public var exerciseIDs: [String] { items.sorted { $0.order < $1.order }.map(\.exerciseID) }

    /// Capture a session's shape as a reusable template.
    ///
    /// Reads the sets that were actually *performed*, not the ones prescribed, so
    /// saving a workout where you dropped the last set records four sets rather than
    /// five. The template should reflect what you did, since that is what you are
    /// choosing to repeat.
    public static func capturing(
        _ session: WorkoutSession,
        name: String,
        createdAt: Date
    ) -> WorkoutTemplate {
        let items = session.orderedEntries.enumerated().compactMap {
            index, entry -> TemplateItem? in
            let performed = entry.completedWorkingSets
            // Warm-ups are not part of the shape: they are added fresh each time, for
            // whichever lifts need them that day.
            let planned = entry.sets.filter { $0.kind != .warmup }
            let sets = performed.isEmpty ? planned.count : performed.count
            guard sets > 0 else { return nil }
            let reps = performed.map(\.reps).min() ?? planned.first?.reps ?? 8
            return TemplateItem(
                exerciseID: entry.exerciseID,
                order: index,
                sets: sets,
                reps: max(1, reps)
            )
        }

        return WorkoutTemplate(name: name, items: items, createdAt: createdAt)
    }

    /// Turn this template into a loggable workout.
    ///
    /// Loads and rep targets come from ``ProgressionEngine`` rather than from the
    /// template, so using the same template next week gives you next week's numbers.
    /// The template's own `reps` is a fallback for exercises with no history, where the
    /// engine has nothing to work from and declines to invent a load.
    ///
    /// Items whose exercise is no longer in the catalog, or which the profile no longer
    /// permits — equipment sold, muscle injured — are **skipped rather than forced**,
    /// and the caller can compare `items.count` against the result to see what was
    /// dropped.
    public func instantiate(
        profile: UserProfile,
        history: [WorkoutSession],
        catalog: ExerciseCatalog,
        recovery: RecoveryProfile = .default,
        asOf date: Date
    ) -> WorkoutSession {
        var entries: [ExerciseEntry] = []

        for item in items.sorted(by: { $0.order < $1.order }) {
            guard let exercise = catalog.exercise(id: item.exerciseID) else { continue }
            guard exercise.supportsRepLogging, profile.permits(exercise, on: date)
            else { continue }

            let prescription = ProgressionEngine.prescribe(
                exercise: exercise, history: history, profile: profile,
                catalog: catalog, recovery: recovery, asOf: date
            )

            // The template decides how many sets — that is the shape you saved. The
            // engine decides the load, and the reps unless it has no history to go on.
            let reps = prescription.reason == .noHistory ? item.reps : prescription.reps

            entries.append(
                ExerciseEntry(
                    exerciseID: exercise.id,
                    order: entries.count,
                    sets: (0..<item.sets).map { _ in
                        SetRecord(
                            kind: .working,
                            reps: reps,
                            weightKg: prescription.weightKg ?? 0,
                            isCompleted: false
                        )
                    },
                    targetRestSeconds: prescription.restSeconds
                )
            )
        }

        return WorkoutSession(
            startedAt: date,
            title: name,
            entries: entries,
            bodyweightKg: profile.bodyweightKg,
            origin: .template(templateID: id)
        )
    }
}
