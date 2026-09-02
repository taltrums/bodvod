import Foundation

/// Per-user recovery tuning.
///
/// Every number here is a **population-level starting point**, not a measurement
/// of anyone. Between-person variation in recovery is large — larger than any
/// published table can express — which is why all of it is overridable and why
/// ``recalibrated(comparing:rate:)`` exists to move it toward what you actually
/// report feeling. Pretending one table fits everyone is what makes recovery
/// features in other trackers feel wrong.
///
/// Not medical advice. A defensible starting point.
public struct RecoveryProfile: Codable, Sendable, Hashable {
    /// Per-muscle half-life overrides, in hours. Absent muscles fall back to
    /// ``Muscle/defaultRecoveryHalfLifeHours``.
    public var muscleHalfLifeHours: [Muscle: Double]

    /// Half-life of whole-body fatigue, in hours.
    ///
    /// Longer than the 24 h typical of a medium muscle: what a hard squat session
    /// takes out of you centrally outlasts the local soreness, which is the
    /// mechanism behind a session that feels fine per-muscle and awful in practice.
    public var systemicHalfLifeHours: Double

    /// Multiplier from the reference muscle half-life to a joint's, applied to
    /// ``jointReferenceHalfLifeHours``.
    ///
    /// Above 1 because connective tissue clears far more slowly than muscle. This
    /// is the whole reason joints are a separate axis: it is what catches "my chest
    /// feels fine but my shoulders ache after six weeks of pressing", a pattern a
    /// per-muscle model cannot represent at all.
    public var jointHalfLifeMultiplier: Double

    /// Global recovery speed. Above 1.0 means you recover **faster** than the
    /// population default, so it shortens every half-life.
    ///
    /// Sourced from ``UserProfile/recoveryScale`` and clamped to the same 0.5–2.0
    /// range, so an extreme value cannot make the model nonsensical.
    public var scale: Double

    /// Reference muscle half-life that the joint multiplier is applied to.
    ///
    /// Joints are not owned by a single muscle — a shoulder is loaded by pressing,
    /// pulling, and raising alike — so there is no per-muscle half-life to scale.
    /// The medium-muscle default is used as the reference instead.
    public static let jointReferenceHalfLifeHours: Double = 24

    public init(
        muscleHalfLifeHours: [Muscle: Double] = [:],
        systemicHalfLifeHours: Double = 36,
        jointHalfLifeMultiplier: Double = 2.5,
        scale: Double = 1.0
    ) {
        self.muscleHalfLifeHours = muscleHalfLifeHours.filter { $0.value > 0 && $0.value.isFinite }
        self.systemicHalfLifeHours = systemicHalfLifeHours > 0 ? systemicHalfLifeHours : 36
        self.jointHalfLifeMultiplier = jointHalfLifeMultiplier > 0 ? jointHalfLifeMultiplier : 2.5
        self.scale = min(max(scale, 0.5), 2.0)
    }

    /// Population defaults, with no per-user adjustment.
    public static let `default` = RecoveryProfile()

    /// Build from a user profile, picking up their recovery scale.
    public init(profile: UserProfile) {
        self.init(scale: profile.recoveryScale)
    }
}

extension RecoveryProfile {
    enum CodingKeys: String, CodingKey {
        case muscleHalfLifeHours, systemicHalfLifeHours, jointHalfLifeMultiplier, scale
    }

    /// Lenient, matching the rest of the model: a hand-edited or imported profile
    /// missing a field degrades to the default rather than failing the whole load.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = RecoveryProfile()
        self.init(
            muscleHalfLifeHours: try c.decodeIfPresent(
                [Muscle: Double].self, forKey: .muscleHalfLifeHours) ?? [:],
            systemicHalfLifeHours: try c.decodeIfPresent(
                Double.self, forKey: .systemicHalfLifeHours) ?? defaults.systemicHalfLifeHours,
            jointHalfLifeMultiplier: try c.decodeIfPresent(
                Double.self, forKey: .jointHalfLifeMultiplier) ?? defaults.jointHalfLifeMultiplier,
            scale: try c.decodeIfPresent(Double.self, forKey: .scale) ?? defaults.scale
        )
    }

    // MARK: Half-lives

    /// Hours for this muscle's accumulated fatigue to halve.
    public func halfLifeHours(for muscle: Muscle) -> Double {
        let base = muscleHalfLifeHours[muscle] ?? muscle.defaultRecoveryHalfLifeHours
        return base / scale
    }

    /// Hours for whole-body fatigue to halve.
    public var systemicHalfLife: Double {
        systemicHalfLifeHours / scale
    }

    /// Hours for accumulated joint stress to halve. The same for every joint: the
    /// literature does not support per-joint numbers, and inventing them would be
    /// precision the model has not earned.
    public func halfLifeHours(for joint: Joint) -> Double {
        Self.jointReferenceHalfLifeHours * jointHalfLifeMultiplier / scale
    }

    // MARK: Recalibration

    /// Move the recovery scale toward what the user actually reports.
    ///
    /// If the model keeps saying you are fresh and you keep reporting 9s, the model
    /// is wrong about you. Session RPE is one cheap, well-validated number per
    /// workout, and this is what it is collected for — see
    /// ``WorkoutSession/sessionRPE``.
    ///
    /// Sessions reported *harder* than predicted mean you are recovering more
    /// slowly than modelled, so the scale comes **down**. Deliberately gradual, and
    /// requires several samples: one brutal week, or one session logged while ill,
    /// must not be able to wreck the model. The result stays clamped to 0.5–2.0.
    ///
    /// - Parameters:
    ///   - samples: reported and model-predicted session RPE, both on the 1–10
    ///     scale. Fewer than ``minimumRecalibrationSamples`` leaves the profile
    ///     untouched.
    ///   - rate: how much of the observed error to absorb, 0…1.
    public func recalibrated(
        comparing samples: [(reportedRPE: Double, predictedRPE: Double)],
        rate: Double = 0.5
    ) -> RecoveryProfile {
        let usable = samples.filter {
            $0.reportedRPE.isFinite && $0.predictedRPE.isFinite && $0.reportedRPE > 0
        }
        guard usable.count >= Self.minimumRecalibrationSamples else { return self }
        guard rate.isFinite, rate > 0 else { return self }

        let meanError = usable
            .map { $0.reportedRPE - $0.predictedRPE }
            .reduce(0, +) / Double(usable.count)
        guard meanError.isFinite else { return self }

        // Error is on the 1–10 RPE scale, so normalise by 10 to get a fraction.
        // Harder-than-predicted (positive error) shortens nothing and slows
        // recovery, which means a smaller scale.
        let adjustment = 1 - rate * (meanError / 10)
        var updated = self
        updated.scale = min(max(scale * adjustment, 0.5), 2.0)
        return updated
    }

    /// Sessions needed before the scale will move at all.
    public static let minimumRecalibrationSamples = 3
}
