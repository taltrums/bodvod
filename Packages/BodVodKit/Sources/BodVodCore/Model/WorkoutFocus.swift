import Foundation

/// What a generated session concentrates on.
///
/// `.auto` is the generator's normal behaviour: every muscle is in play and
/// selection follows recovery and weekly volume alone. Every other narrowing case
/// limits the candidates to exercises whose **primary** muscles all belong to the
/// focus, so a push day never slips in a row and a chest day never slips in a squat.
/// Selection *within* the focus is unchanged — recovery, weekly deficits, pattern
/// variety, and goal fit still decide which chest exercises you get and how heavy.
///
/// Primary muscles only, and all of them. Secondaries are ignored because nearly
/// every press lists triceps and front delts as secondaries; testing those would push
/// a bench press out of a chest day. Requiring *every* primary keeps mixed lifts where
/// they belong: a close-grip bench press (triceps and chest) is push work, but it is
/// neither a chest-only nor an arms-only exercise.
///
/// Raw values are stable identifiers in case a focus is ever stored. **Never rename
/// one.**
public enum WorkoutFocus: String, CaseIterable, Sendable, Hashable {
    case auto
    // Splits.
    case push, pull, legs
    case upper, lower
    case fullBody = "full_body"
    // Single body parts. Legs doubles as the leg body part.
    case chest, back, shoulders, arms, core

    public var displayName: String {
        switch self {
        case .auto: "Auto"
        case .push: "Push"
        case .pull: "Pull"
        case .legs: "Legs"
        case .upper: "Upper"
        case .lower: "Lower"
        case .fullBody: "Full Body"
        case .chest: "Chest"
        case .back: "Back"
        case .shoulders: "Shoulders"
        case .arms: "Arms"
        case .core: "Core"
        }
    }

    /// What the focus covers, in words.
    public var summary: String {
        switch self {
        case .auto: "Picked from what you have recovered from and what this week still needs"
        case .push: "Chest, shoulders, and triceps"
        case .pull: "Back, rear delts, biceps, and forearms"
        case .legs: "Quads, hamstrings, glutes, calves, and lower back"
        case .upper: "Chest, back, shoulders, and arms"
        case .lower: "Legs and lower back, plus core"
        case .fullBody: "Upper and lower body in one session"
        case .chest: "Chest only"
        case .back: "Lats, upper back, traps, and lower back"
        case .shoulders: "Front, side, and rear delts"
        case .arms: "Biceps, triceps, and forearms"
        case .core: "Abs and obliques"
        }
    }

    /// Picker order, grouped: automatic, push/pull/legs, upper/lower/full body, then
    /// single body parts.
    public static let pickerGroups: [[WorkoutFocus]] = [
        [.auto],
        [.push, .pull, .legs],
        [.upper, .lower, .fullBody],
        [.chest, .back, .shoulders, .arms, .core],
    ]

    /// The muscles an exercise's primaries must all come from, or `nil` when every
    /// muscle is allowed (`.auto` and `.fullBody`).
    ///
    /// Lower back sits in both Pull and Legs on purpose: rack pulls belong on a pull
    /// day and deadlifts on a leg day, and each lists the lower back as a primary.
    public var muscles: Set<Muscle>? {
        switch self {
        case .auto, .fullBody:
            nil
        case .push:
            [.upperChest, .chest, .frontDelts, .sideDelts, .triceps]
        case .pull:
            [.lats, .upperBack, .traps, .lowerBack, .rearDelts, .biceps, .forearms]
        case .legs:
            Self.legMuscles.union([.lowerBack])
        case .upper:
            Self.upperMuscles
        case .lower:
            Self.legMuscles.union([.lowerBack, .abs, .obliques])
        case .chest:
            Set(Muscle.inRegion(.chest))
        case .back:
            Set(Muscle.inRegion(.back))
        case .shoulders:
            Set(Muscle.inRegion(.shoulders))
        case .arms:
            Set(Muscle.inRegion(.arms))
        case .core:
            Set(Muscle.inRegion(.core))
        }
    }

    /// Whether this focus narrows the candidate pool at all.
    public var narrowsSelection: Bool { muscles != nil }

    /// Whether an exercise belongs in a session with this focus.
    public func includes(_ exercise: Exercise) -> Bool {
        guard let muscles else { return true }
        let primaries = exercise.primaryMuscles
        return !primaries.isEmpty && primaries.allSatisfy(muscles.contains)
    }

    // MARK: Halves, for full-body balance

    static let legMuscles = Set(Muscle.inRegion(.legs))
    static let upperMuscles = Set(
        [BodyRegion.chest, .back, .shoulders, .arms].flatMap(Muscle.inRegion)
    )

    /// Every primary is an upper-body muscle.
    static func isUpperBody(_ exercise: Exercise) -> Bool {
        let primaries = exercise.primaryMuscles
        return !primaries.isEmpty && primaries.allSatisfy(upperMuscles.contains)
    }

    /// Every primary is a leg muscle or the lower back — squats, deadlifts, lunges.
    static func isLowerBody(_ exercise: Exercise) -> Bool {
        let primaries = exercise.primaryMuscles
        return !primaries.isEmpty
            && primaries.allSatisfy { legMuscles.contains($0) || $0 == .lowerBack }
    }
}

/// The split day the engine would choose, and why.
public struct FocusSuggestion: Sendable, Hashable {
    public let focus: WorkoutFocus
    public let reason: String
}
