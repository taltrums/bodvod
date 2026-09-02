import Foundation

/// A trainable muscle region.
///
/// Granularity is chosen so that each case is something you can meaningfully
/// bias training toward with exercise selection. Splitting finer than that
/// (individual triceps heads, say) would create volume targets you cannot
/// actually steer, and would make the recovery model noisier without making it
/// more useful.
///
/// Raw values are stable identifiers written to disk and to exports. **Never
/// rename one** — add a new case and migrate instead. See `docs/DATA-FORMAT.md`.
///
/// `CodingKeyRepresentable` so that `[Muscle: Double]` — weekly volume, per-muscle
/// fatigue, per-user recovery half-lives — encodes as a readable JSON object.
/// Without it Swift encodes non-`String`-keyed dictionaries as a flat alternating
/// array: valid, but unreadable in an export you are meant to be able to open.
/// Same reason ``Joint`` conforms. Raw values are unchanged, so this is not a
/// migration.
public enum Muscle:
    String, CaseIterable, Codable, Sendable, Hashable, CodingKeyRepresentable
{
    // Chest. Upper is separated because the clavicular head responds to a
    // distinct movement (incline pressing) and is a common weak point, so it is
    // worth being able to target and audit on its own.
    case upperChest = "upper_chest"
    case chest

    // Shoulders. The three deltoid heads get separate cases because they are
    // trained by genuinely different movements — pressing, raises, and rear-delt
    // work — and rear delts are the classic under-trained head.
    case frontDelts = "front_delts"
    case sideDelts = "side_delts"
    case rearDelts = "rear_delts"

    // Back.
    case lats
    case upperBack = "upper_back" // rhomboids, mid traps
    case traps                    // upper traps
    case lowerBack = "lower_back" // spinal erectors

    // Arms.
    case biceps
    case triceps
    case forearms // wrist flexors/extensors, brachioradialis, grip

    // Core.
    case abs
    case obliques

    // Legs.
    case glutes
    case quads
    case hamstrings
    case adductors
    case abductors // glute medius/minimus, hip stabilisers
    case calves

    case neck
}

// MARK: - Grouping

/// Coarse grouping used for UI (the body heatmap, filter chips) and for
/// summary charts. Purely presentational — the engine always reasons about
/// individual ``Muscle`` values.
public enum BodyRegion: String, CaseIterable, Codable, Sendable, Hashable {
    case chest, back, shoulders, arms, core, legs, other

    public var displayName: String {
        switch self {
        case .chest: "Chest"
        case .back: "Back"
        case .shoulders: "Shoulders"
        case .arms: "Arms"
        case .core: "Core"
        case .legs: "Legs"
        case .other: "Other"
        }
    }
}

/// How much tissue a muscle has, which drives how long it takes to recover and
/// how much weekly volume it can productively absorb.
public enum MuscleSize: String, Codable, Sendable {
    case large, medium, small
}

extension Muscle {
    public var displayName: String {
        switch self {
        case .upperChest: "Upper Chest"
        case .chest: "Chest"
        case .frontDelts: "Front Delts"
        case .sideDelts: "Side Delts"
        case .rearDelts: "Rear Delts"
        case .lats: "Lats"
        case .upperBack: "Upper Back"
        case .traps: "Traps"
        case .lowerBack: "Lower Back"
        case .biceps: "Biceps"
        case .triceps: "Triceps"
        case .forearms: "Forearms"
        case .abs: "Abs"
        case .obliques: "Obliques"
        case .glutes: "Glutes"
        case .quads: "Quads"
        case .hamstrings: "Hamstrings"
        case .adductors: "Adductors"
        case .abductors: "Abductors"
        case .calves: "Calves"
        case .neck: "Neck"
        }
    }

    public var region: BodyRegion {
        switch self {
        case .upperChest, .chest:
            .chest
        case .lats, .upperBack, .traps, .lowerBack:
            .back
        case .frontDelts, .sideDelts, .rearDelts:
            .shoulders
        case .biceps, .triceps, .forearms:
            .arms
        case .abs, .obliques:
            .core
        case .glutes, .quads, .hamstrings, .adductors, .abductors, .calves:
            .legs
        case .neck:
            .other
        }
    }

    /// Size class, used to derive default recovery half-lives and volume
    /// landmarks. Overridable per-user in `RecoveryProfile` (M2) because
    /// individual recovery varies far more than any table can capture.
    public var size: MuscleSize {
        switch self {
        case .quads, .hamstrings, .glutes, .lats, .chest:
            .large
        case .upperChest, .upperBack, .lowerBack, .traps, .frontDelts, .adductors:
            .medium
        case .sideDelts, .rearDelts, .biceps, .triceps, .forearms, .abs, .obliques,
             .abductors, .calves, .neck:
            .small
        }
    }

    /// Default time for accumulated fatigue in this muscle to halve, in hours.
    ///
    /// Larger muscles trained with heavy compound loading take longer to clear
    /// than small muscles doing isolation work — the practical reason a squat
    /// session costs you more days than a curl session does. These are
    /// population-level starting points derived from the 48–72h "trained muscle
    /// is recovered" heuristic in the hypertrophy literature, not measurements
    /// of you. `RecoveryProfile` (M2) scales them per-user.
    public var defaultRecoveryHalfLifeHours: Double {
        switch size {
        case .large: 30
        case .medium: 24
        case .small: 18
        }
    }

    /// Muscles in a stable display order: grouped by region, ordered head to toe
    /// within each. Used by the heatmap and by any list of all muscles, so that
    /// ordering never depends on `CaseIterable` declaration order by accident.
    public static let displayOrdered: [Muscle] = [
        .upperChest, .chest,
        .frontDelts, .sideDelts, .rearDelts,
        .lats, .upperBack, .traps, .lowerBack,
        .biceps, .triceps, .forearms,
        .abs, .obliques,
        .glutes, .quads, .hamstrings, .adductors, .abductors, .calves,
        .neck,
    ]

    /// All muscles in a given region, in display order.
    public static func inRegion(_ region: BodyRegion) -> [Muscle] {
        displayOrdered.filter { $0.region == region }
    }
}
