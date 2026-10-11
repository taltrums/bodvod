import Foundation

/// An indexed, validated collection of exercises.
///
/// The shipped catalog lives in JSON resources rather than Swift source for three
/// reasons: a few hundred exercises as Swift literals would slow every compile,
/// JSON diffs are readable when a muscle weighting is corrected, and the same
/// decoder handles your custom exercises and any file you import.
public struct ExerciseCatalog: Sendable {
    public let exercises: [Exercise]
    private let byID: [String: Exercise]

    public init(exercises: [Exercise]) {
        // Later entries win on duplicate id, which is what lets custom exercises
        // override a bundled one without the catalog having to know about them.
        var index: [String: Exercise] = [:]
        for exercise in exercises {
            index[exercise.id] = exercise
        }
        self.byID = index
        self.exercises = index.values.sorted { $0.name < $1.name }
    }

    public var count: Int { exercises.count }
    public var isEmpty: Bool { exercises.isEmpty }

    // MARK: - Lookup

    public func exercise(id: String) -> Exercise? {
        byID[id]
    }

    public subscript(id: String) -> Exercise? {
        byID[id]
    }

    /// Resolve several ids at once, silently skipping unknown ones.
    ///
    /// Skipping rather than throwing is deliberate: if a future catalog revision
    /// drops an exercise, an old session referencing it should still render the
    /// sets it can, not fail to open at all.
    public func exercises(ids: [String]) -> [Exercise] {
        ids.compactMap { byID[$0] }
    }

    /// Exercises that train a muscle, best contributors first.
    public func exercises(training muscle: Muscle, minimumCredit: Double = 0.01) -> [Exercise] {
        exercises
            .filter { $0.setCredit(for: muscle) >= minimumCredit }
            .sorted { $0.setCredit(for: muscle) > $1.setCredit(for: muscle) }
    }

    /// Exercises for which the muscle is the main target.
    public func exercises(primarilyTraining muscle: Muscle) -> [Exercise] {
        exercises.filter { $0.primaryMuscles.contains(muscle) }
    }

    public func exercises(pattern: MovementPattern) -> [Exercise] {
        exercises.filter { $0.pattern == pattern }
    }

    /// Exercises performable with the given equipment.
    public func exercises(availableWith equipment: Set<Equipment>) -> [Exercise] {
        exercises.filter { $0.isAvailable(with: equipment) }
    }

    /// Everything this user is allowed to be shown — equipment, injuries,
    /// exclusions, and skill all applied.
    public func exercises(permittedBy profile: UserProfile) -> [Exercise] {
        exercises.filter { profile.permits($0) }
    }

    /// Substring search over names and aliases, exact-prefix matches first so
    /// typing "bench" surfaces "Bench Press" ahead of "Close-Grip Bench Press".
    public func search(_ query: String) -> [Exercise] {
        let needle = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !needle.isEmpty else { return exercises }

        let matches = exercises.filter { $0.searchText.contains(needle) }
        return matches.sorted { lhs, rhs in
            let lhsPrefix = lhs.name.lowercased().hasPrefix(needle)
            let rhsPrefix = rhs.name.lowercased().hasPrefix(needle)
            if lhsPrefix != rhsPrefix { return lhsPrefix }
            return lhs.name.count < rhs.name.count
        }
    }

    /// Add or replace exercises, returning a new catalog. Used to fold in the
    /// user's custom exercises on top of the bundled set.
    public func merging(_ additional: [Exercise]) -> ExerciseCatalog {
        ExerciseCatalog(exercises: exercises + additional)
    }

    // MARK: - Coverage

    /// How many exercises train each muscle, given some equipment.
    ///
    /// Feeds the catalog integrity tests. A muscle that no available exercise
    /// trains is a hole the generator cannot fill, and it is far better to learn
    /// that from a failing test than from a workout that quietly skips your
    /// hamstrings forever.
    public func coverage(with equipment: Set<Equipment>) -> [Muscle: Int] {
        var counts: [Muscle: Int] = [:]
        for muscle in Muscle.allCases {
            counts[muscle] = exercises.count {
                $0.isAvailable(with: equipment) && $0.primaryMuscles.contains(muscle)
            }
        }
        return counts
    }
}

// MARK: - Bundled catalog

/// Outcome of loading the shipped catalog.
///
/// Carries the failure reason instead of trapping or silently returning nothing:
/// an app that launches with an empty exercise list and no explanation is far
/// worse to debug than one that can say why.
public struct CatalogLoadResult: Sendable {
    public let catalog: ExerciseCatalog
    /// Human-readable failure description, or `nil` on success.
    public let error: String?
    /// Resource files that were read, for diagnostics.
    public let sourceFiles: [String]
}

extension ExerciseCatalog {
    /// Filename prefix identifying catalog resources, so unrelated JSON in the
    /// bundle is never parsed as exercises.
    static let resourcePrefix = "catalog-"

    /// The shipped catalog, loaded once.
    public static let bundledResult: CatalogLoadResult = loadBundled()

    /// Convenience accessor. Empty if loading failed — check
    /// ``bundledResult`` for the reason.
    public static var bundled: ExerciseCatalog { bundledResult.catalog }

    private struct CatalogFile: Decodable {
        let schemaVersion: Int
        let exercises: [Exercise]
    }

    static func loadBundled() -> CatalogLoadResult {
        let bundle = Bundle.module
        guard
            let urls = bundle.urls(forResourcesWithExtension: "json", subdirectory: nil),
            !urls.isEmpty
        else {
            return CatalogLoadResult(
                catalog: ExerciseCatalog(exercises: []),
                error: "no JSON resources found in \(bundle.bundlePath)",
                sourceFiles: []
            )
        }

        let catalogURLs = urls
            .filter { $0.lastPathComponent.hasPrefix(resourcePrefix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        guard !catalogURLs.isEmpty else {
            return CatalogLoadResult(
                catalog: ExerciseCatalog(exercises: []),
                error: "no '\(resourcePrefix)*.json' resources in \(bundle.bundlePath)",
                sourceFiles: urls.map(\.lastPathComponent)
            )
        }

        let decoder = JSONDecoder()
        var all: [Exercise] = []
        var problems: [String] = []
        var read: [String] = []

        for url in catalogURLs {
            do {
                let data = try Data(contentsOf: url)
                let file = try decoder.decode(CatalogFile.self, from: data)
                guard file.schemaVersion <= BodVod.schemaVersion else {
                    problems.append(
                        "\(url.lastPathComponent): schema v\(file.schemaVersion) is newer "
                            + "than supported v\(BodVod.schemaVersion)"
                    )
                    continue
                }
                all.append(contentsOf: file.exercises)
                read.append(url.lastPathComponent)
            } catch {
                problems.append("\(url.lastPathComponent): \(error)")
            }
        }

        return CatalogLoadResult(
            catalog: ExerciseCatalog(exercises: all),
            error: problems.isEmpty ? nil : problems.joined(separator: "; "),
            sourceFiles: read
        )
    }
}

// MARK: - Validation

/// A problem found in catalog data.
public struct CatalogIssue: Sendable, Hashable, CustomStringConvertible {
    public enum Severity: String, Sendable {
        /// Broken data. The exercise will misbehave.
        case error
        /// Suspicious but usable.
        case warning
    }

    public let severity: Severity
    public let exerciseID: String
    public let message: String

    public var description: String {
        "[\(severity.rawValue)] \(exerciseID.isEmpty ? "<catalog>" : exerciseID): \(message)"
    }
}

extension ExerciseCatalog {
    /// Check the catalog for internal consistency.
    ///
    /// Run as part of the test suite. Hand-authored training data is exactly the
    /// kind of thing that rots quietly — a typo in a muscle weighting produces no
    /// crash, just subtly wrong workouts for months — so it is checked mechanically.
    public func validate() -> [CatalogIssue] {
        var issues: [CatalogIssue] = []

        for exercise in exercises {
            let id = exercise.id

            // Ids are used in file names, URLs, and CSV columns, so keep them to a
            // conservative slug alphabet.
            if !id.allSatisfy({ $0.isLowercase && $0.isLetter || $0.isNumber || $0 == "-" }) {
                issues.append(.init(
                    severity: .error, exerciseID: id,
                    message: "id must be a lowercase kebab-case slug"
                ))
            }
            if exercise.name.isEmpty {
                issues.append(.init(severity: .error, exerciseID: id, message: "name is empty"))
            }
            if exercise.contributions.isEmpty {
                issues.append(.init(
                    severity: .error, exerciseID: id, message: "no muscle contributions"
                ))
            }
            if exercise.primaryMuscles.isEmpty {
                issues.append(.init(
                    severity: .error, exerciseID: id,
                    message: "no primary muscle — the generator cannot target this"
                ))
            }
            if exercise.equipment.isEmpty {
                issues.append(.init(
                    severity: .error, exerciseID: id,
                    message: "empty equipment set; use [\"none\"] for bodyweight"
                ))
            }

            // A duplicated muscle would double-count volume for it.
            let muscles = exercise.contributions.map(\.muscle)
            if Set(muscles).count != muscles.count {
                issues.append(.init(
                    severity: .error, exerciseID: id, message: "duplicate muscle in contributions"
                ))
            }

            for contribution in exercise.contributions {
                if contribution.fraction <= 0 {
                    issues.append(.init(
                        severity: .error, exerciseID: id,
                        message: "\(contribution.muscle.rawValue) has non-positive fraction"
                    ))
                }
                // A "primary" muscle receiving less than half credit is a
                // mislabelled role, and it would distort volume targets.
                if contribution.role == .primary, contribution.fraction < 0.5 {
                    issues.append(.init(
                        severity: .warning, exerciseID: id,
                        message: "primary \(contribution.muscle.rawValue) credited only "
                            + "\(contribution.fraction); expected ≥ 0.5"
                    ))
                }
                if contribution.role == .secondary, contribution.fraction > 0.75 {
                    issues.append(.init(
                        severity: .warning, exerciseID: id,
                        message: "secondary \(contribution.muscle.rawValue) credited "
                            + "\(contribution.fraction); consider marking it primary"
                    ))
                }
            }

            if exercise.cues.isEmpty {
                issues.append(.init(
                    severity: .warning, exerciseID: id, message: "no coaching cues"
                ))
            }

            // Cross-checks between fields that must agree.
            if exercise.loadStyle == .barbell,
               !exercise.equipment.contains(where: {
                   [.barbell, .ezBar, .trapBar, .smithMachine, .landmine].contains($0)
               })
            {
                issues.append(.init(
                    severity: .warning, exerciseID: id,
                    message: "barbell load style but no bar in equipment"
                ))
            }
            if exercise.loadStyle == .bodyweight, exercise.equipment.contains(.dumbbell) {
                issues.append(.init(
                    severity: .warning, exerciseID: id,
                    message: "bodyweight load style but requires dumbbells"
                ))
            }
            if exercise.mechanics == .isolation, exercise.trainedMuscles.count > 3 {
                issues.append(.init(
                    severity: .warning, exerciseID: id,
                    message: "isolation exercise trains \(exercise.trainedMuscles.count) muscles"
                ))
            }
        }

        return issues
    }

    public var errors: [CatalogIssue] {
        validate().filter { $0.severity == .error }
    }
}
