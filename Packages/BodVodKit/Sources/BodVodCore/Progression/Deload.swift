import Foundation

/// Whether to back off, and by how much.
public struct DeloadRecommendation: Codable, Sendable, Hashable {
    public let isRecommended: Bool
    /// Why, when recommended. `nil` when it is not.
    public let reason: ProgressionReason?
    /// Multiply prescribed load by this. 1.0 when no deload is needed.
    public let loadMultiplier: Double
    /// Multiply prescribed set count by this. 1.0 when no deload is needed.
    public let volumeMultiplier: Double

    public static let none = DeloadRecommendation(
        isRecommended: false, reason: nil, loadMultiplier: 1.0, volumeMultiplier: 1.0
    )
}

/// When to stop pushing.
///
/// A progression engine without this is a machine for grinding people into
/// injuries: every rule in ``ProgressionEngine`` points upward, and something has
/// to be able to say no. Two independent triggers, because the two failure modes
/// are independent — you can be buried in volume for one muscle while systemically
/// fine, and systemically wrecked while no single muscle is over its landmarks.
///
/// Thresholds are population-level starting points, exposed as tunables. Deloading
/// a week early costs you almost nothing; deloading three weeks late costs you the
/// block.
public enum Deload {
    /// Systemic fatigue above which loading hard is counterproductive.
    ///
    /// 0.75 on the saturated 0…1 scale — high enough that a normal hard session
    /// does not trip it, low enough to catch an accumulating hole before it
    /// becomes one you need a fortnight out of.
    public static let systemicFatigueThreshold: Double = 0.75

    /// How much to cut load on a fatigue-driven deload.
    ///
    /// Load is cut modestly and volume heavily, which is the well-supported way
    /// round: keeping intensity roughly intact preserves the training effect and
    /// your groove on the lift, while volume is what actually drives the fatigue.
    public static let fatigueLoadMultiplier: Double = 0.9
    public static let fatigueVolumeMultiplier: Double = 0.5

    /// How much to cut on a volume-driven deload. Volume is the thing that has
    /// overshot, so it takes the larger cut and load is left alone.
    public static let volumeLoadMultiplier: Double = 1.0
    public static let volumeVolumeMultiplier: Double = 0.5

    /// Whether to deload this exercise now.
    ///
    /// Checks the exercise's *primary* muscles against their MRV, not every muscle
    /// it touches: a bench press pushing the front delts past their landmark is not
    /// a reason to stop benching, it is a reason to stop doing lateral raises.
    ///
    /// Systemic fatigue is checked first, because it is the trigger that applies no
    /// matter which exercise is being considered.
    public static func recommendation(
        for exercise: Exercise,
        fatigue: FatigueState,
        weeklyVolume: [Muscle: Double],
        profile: UserProfile
    ) -> DeloadRecommendation {
        if fatigue.systemic >= systemicFatigueThreshold {
            return DeloadRecommendation(
                isRecommended: true,
                reason: .deloadFatigue,
                loadMultiplier: fatigueLoadMultiplier,
                volumeMultiplier: fatigueVolumeMultiplier
            )
        }

        for muscle in exercise.primaryMuscles {
            let landmarks = VolumeLandmarks.landmarks(
                for: muscle, experience: profile.experience
            )
            let sets = weeklyVolume[muscle] ?? 0
            if landmarks.status(sets: sets) == .overreaching {
                return DeloadRecommendation(
                    isRecommended: true,
                    reason: .deloadVolume,
                    loadMultiplier: volumeLoadMultiplier,
                    volumeMultiplier: volumeVolumeMultiplier
                )
            }
        }

        return .none
    }

    /// Convenience overload that derives fatigue and volume from history.
    public static func recommendation(
        for exercise: Exercise,
        history: [WorkoutSession],
        catalog: ExerciseCatalog,
        profile: UserProfile,
        recovery: RecoveryProfile = .default,
        asOf date: Date
    ) -> DeloadRecommendation {
        recommendation(
            for: exercise,
            fatigue: FatigueModel.state(
                at: date, sessions: history, catalog: catalog, recovery: recovery,
                recentTraining: profile.recentTraining
            ),
            weeklyVolume: VolumeAccounting.trailingWeek(
                sessions: history, catalog: catalog, endingAt: date
            ),
            profile: profile
        )
    }
}
