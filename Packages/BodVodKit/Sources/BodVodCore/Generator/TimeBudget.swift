import Foundation

/// How long a workout will actually take.
///
/// Exists because `UserProfile.sessionMinutes` is a promise. Handing someone a
/// 90-minute workout when they said 45 is the single fastest way to make a generated
/// program useless — they abandon it halfway and the log ends up worse than if the
/// app had planned for 45 in the first place.
public enum TimeBudget {
    /// Seconds per rep under load. Roughly 2 s up, 1 s down for a controlled rep.
    public static let secondsPerRep: Double = 3

    /// Fixed overhead per exercise: finding the equipment, loading the bar, setting
    /// up, and the warm-up sets that are not in the prescription.
    ///
    /// Larger for barbell work, where loading plates and adjusting a rack is real
    /// time that a cable stack does not cost.
    public static func setupSeconds(for exercise: Exercise) -> Double {
        switch exercise.loadStyle {
        case .barbell: 180
        case .plateLoaded: 120
        case .dumbbellPair, .dumbbellSingle: 90
        case .machineStack, .cable: 75
        case .bodyweight, .bodyweightLoadable, .band: 45
        case .timeOrDistance: 60
        }
    }

    /// Estimated seconds for a prescription: the sets, the rest between them, and
    /// the setup.
    ///
    /// Rest is counted between sets, not after the last one — you walk away from the
    /// final set rather than standing there waiting.
    public static func seconds(for prescription: Prescription, exercise: Exercise) -> Double {
        let sets = Double(max(1, prescription.sets))
        let work = sets * Double(prescription.reps) * secondsPerRep
        let rest = max(0, sets - 1) * Double(prescription.restSeconds)
        return setupSeconds(for: exercise) + work + rest
    }

    public static func minutes(for prescription: Prescription, exercise: Exercise) -> Double {
        seconds(for: prescription, exercise: exercise) / 60
    }
}
