import Foundation

/// Weekly volume landmarks for one muscle, in **effective sets per week**.
///
/// The units matter. These are Renaissance-Periodization-style landmarks, and the
/// published numbers are quoted in *direct* sets — which is precisely why
/// ``Exercise/setCredit(for:)`` counts indirect work at a fraction and excludes
/// stabilisers entirely. Counting a bench press as a full set of triceps work
/// would overstate arm volume against these numbers and make the generator
/// under-prescribe arm work.
///
/// Population-level estimates, not measurements of any individual.
public struct VolumeLandmarks: Codable, Sendable, Hashable {
    /// Minimum effective volume — below this a muscle is maintaining at best.
    public let mev: Double
    /// Maximum adaptive volume — roughly where returns start flattening.
    public let mav: Double
    /// Maximum recoverable volume — past this you accumulate fatigue faster than
    /// you adapt.
    public let mrv: Double

    public init(mev: Double, mav: Double, mrv: Double) {
        // Tolerate misordered input rather than trapping: these can come from a
        // hand-edited settings file. Non-finite values are dropped to zero first,
        // because `sorted()` on a collection containing NaN has no defined ordering
        // and would leave the three landmarks in an arbitrary arrangement.
        func clean(_ value: Double) -> Double {
            value.isFinite ? Swift.max(0, value) : 0
        }
        let sorted = [clean(mev), clean(mav), clean(mrv)].sorted()
        self.mev = sorted[0]
        self.mav = sorted[1]
        self.mrv = sorted[2]
    }

    enum CodingKeys: String, CodingKey {
        case mev, mav, mrv
    }

    /// Decodes through the memberwise initialiser so the sort and the finite check
    /// apply. The synthesized decoder bypassed both.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            mev: try c.decode(Double.self, forKey: .mev),
            mav: try c.decode(Double.self, forKey: .mav),
            mrv: try c.decode(Double.self, forKey: .mrv)
        )
    }
}

/// Where a week's accumulated volume sits against the landmarks.
public enum VolumeStatus: String, CaseIterable, Codable, Sendable, Hashable {
    /// Below MEV. Not enough to drive growth.
    case underMinimum = "under_minimum"
    /// Between MEV and MAV. The productive band.
    case productive
    /// Between MAV and MRV. Still recoverable, diminishing returns.
    case diminishing
    /// Above MRV. Digging a hole.
    case overreaching

    public var displayName: String {
        switch self {
        case .underMinimum: "Under-trained"
        case .productive: "Productive"
        case .diminishing: "Diminishing"
        case .overreaching: "Overreaching"
        }
    }

    /// Whether volume should be added to this muscle.
    public var wantsMoreVolume: Bool {
        self == .underMinimum || self == .productive
    }
}

extension VolumeLandmarks {
    /// Base landmarks by muscle size, before any per-user scaling.
    ///
    /// Larger muscles absorb more weekly volume productively than small ones — the
    /// practical reason a quad program is built differently from a calf program.
    static func base(for size: MuscleSize) -> VolumeLandmarks {
        switch size {
        case .large: VolumeLandmarks(mev: 10, mav: 16, mrv: 22)
        case .medium: VolumeLandmarks(mev: 8, mav: 14, mrv: 20)
        case .small: VolumeLandmarks(mev: 6, mav: 12, mrv: 18)
        }
    }

    /// Landmarks for a muscle at a given training age.
    ///
    /// ``ExperienceLevel/volumeScale`` is applied multiplicatively so one table
    /// serves all three levels: beginners grow on notably less and tolerate less,
    /// advanced lifters need more to keep progressing.
    public static func landmarks(
        for muscle: Muscle,
        experience: ExperienceLevel
    ) -> VolumeLandmarks {
        let base = base(for: muscle.size)
        let scale = experience.volumeScale
        return VolumeLandmarks(
            mev: base.mev * scale,
            mav: base.mav * scale,
            mrv: base.mrv * scale
        )
    }

    /// Classify a week's volume against these landmarks.
    public func status(sets: Double) -> VolumeStatus {
        guard sets.isFinite else { return .underMinimum }
        if sets < mev { return .underMinimum }
        if sets <= mav { return .productive }
        if sets <= mrv { return .diminishing }
        return .overreaching
    }

    /// How far short of MEV this volume falls, in sets. Zero once MEV is met.
    ///
    /// The generator's primary hunger signal: the muscle furthest below its minimum
    /// is the one most worth training today.
    public func deficit(sets: Double) -> Double {
        guard sets.isFinite else { return mev }
        return max(0, mev - sets)
    }
}

/// Weekly volume accounting.
public enum VolumeAccounting {
    /// Effective sets per muscle over a date range.
    ///
    /// Counts only completed, volume-eligible sets — warmups are excluded upstream
    /// by ``SetKind/countsTowardVolume``, and in-progress sets by
    /// ``WorkoutSession/completedSets``, so today's half-finished workout never
    /// inflates the week.
    ///
    /// Sets referencing an exercise the catalog does not know are skipped rather
    /// than guessed at; a deleted custom exercise must not silently become volume
    /// for the wrong muscle.
    public static func weeklyVolume(
        sessions: [WorkoutSession],
        catalog: ExerciseCatalog,
        from start: Date,
        to end: Date
    ) -> [Muscle: Double] {
        var totals: [Muscle: Double] = [:]

        for session in sessions {
            for (entry, set) in session.completedSets {
                let performed = set.completedAt ?? session.endedAt ?? session.startedAt
                guard performed >= start, performed <= end else { continue }
                guard let exercise = catalog.exercise(id: entry.exerciseID) else { continue }

                // `setCredit` already excludes stabilisers, which is what keeps
                // these totals comparable to the published landmarks.
                for contribution in exercise.contributions where contribution.role != .stabiliser {
                    let credit = exercise.setCredit(for: contribution.muscle)
                    guard credit > 0 else { continue }
                    totals[contribution.muscle, default: 0] += credit
                }
            }
        }

        return totals
    }

    /// Effective sets per muscle over the seven days ending at `date`.
    public static func trailingWeek(
        sessions: [WorkoutSession],
        catalog: ExerciseCatalog,
        endingAt date: Date
    ) -> [Muscle: Double] {
        weeklyVolume(
            sessions: sessions,
            catalog: catalog,
            from: date.addingTimeInterval(-7 * 24 * 3600),
            to: date
        )
    }

    /// Volume status for every muscle over the trailing week.
    ///
    /// Muscles the user has excluded for injury are omitted entirely rather than
    /// reported as under-trained, which would nag them to train something they have
    /// explicitly ruled out.
    public static func statusByMuscle(
        sessions: [WorkoutSession],
        catalog: ExerciseCatalog,
        profile: UserProfile,
        endingAt date: Date
    ) -> [Muscle: VolumeStatus] {
        let volume = trailingWeek(sessions: sessions, catalog: catalog, endingAt: date)
        var result: [Muscle: VolumeStatus] = [:]
        for muscle in Muscle.allCases where !profile.excludedMuscles.contains(muscle) {
            let landmarks = VolumeLandmarks.landmarks(
                for: muscle, experience: profile.experience
            )
            result[muscle] = landmarks.status(sets: volume[muscle] ?? 0)
        }
        return result
    }

    /// Sets the generator aims for this week, per muscle.
    ///
    /// The minimum — MEV — for most muscles. MAV, the top of the productive band, for
    /// a muscle the user has flagged as a priority, since that is what "prioritise
    /// this" has to mean if it is to mean anything: the same minimum, only sooner,
    /// does nothing once you train regularly and every muscle reaches it. Excluded
    /// muscles target zero.
    public static func targetSets(for muscle: Muscle, profile: UserProfile) -> Double {
        guard !profile.excludedMuscles.contains(muscle) else { return 0 }
        let landmarks = VolumeLandmarks.landmarks(for: muscle, experience: profile.experience)
        return profile.priorityMuscles.contains(muscle) ? landmarks.mav : landmarks.mev
    }
}
