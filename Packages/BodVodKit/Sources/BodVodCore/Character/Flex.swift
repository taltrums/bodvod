import Foundation

// After a workout the character flexes the part of the body the workout trained most.
// This file picks which; the drawing and the animation live in BodVodUI.

/// A flex for one part of the body, or for all of it.
public enum FlexPose: String, CaseIterable, Sendable {
    case arms, chest, back, shoulders, legs, core
    /// Everything at once. Never picked for a workout; the character share uses it.
    case wholeBody

    public init(region: BodyRegion) {
        switch region {
        case .chest: self = .chest
        case .back: self = .back
        case .shoulders: self = .shoulders
        case .arms, .other: self = .arms
        case .core: self = .core
        case .legs: self = .legs
        }
    }

    public var title: String {
        switch self {
        case .arms: "Arms"
        case .chest: "Chest"
        case .back: "Back"
        case .shoulders: "Shoulders"
        case .legs: "Legs"
        case .core: "Core"
        case .wholeBody: "Whole body"
        }
    }

    /// The part of the body `session` trained most: each completed working set adds
    /// its exercise's muscle shares to their regions, and the largest total wins.
    /// Ties go to the region first in ``BodyRegion/allCases``. A workout with nothing
    /// the catalog knows flexes the arms.
    public static func pose(for session: WorkoutSession, catalog: ExerciseCatalog) -> FlexPose {
        var totals: [BodyRegion: Double] = [:]
        for entry in session.entries {
            let sets = Double(entry.completedWorkingSets.count)
            guard sets > 0, let exercise = catalog.exercise(id: entry.exerciseID) else { continue }
            for contribution in exercise.contributions {
                totals[contribution.muscle.region, default: 0] += sets * contribution.fraction
            }
        }
        var best: (region: BodyRegion, total: Double)?
        for region in BodyRegion.allCases where region != .other {
            let total = totals[region] ?? 0
            if total > 0, total > (best?.total ?? 0) {
                best = (region, total)
            }
        }
        return best.map { FlexPose(region: $0.region) } ?? .arms
    }
}
