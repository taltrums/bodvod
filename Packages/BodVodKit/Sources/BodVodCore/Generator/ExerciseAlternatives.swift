import Foundation

/// Stand-ins for an exercise — for when the rack is taken, the machine is broken, or
/// a movement does not feel right today.
///
/// Ranked by how alike the two exercises are in what they train, not by the
/// generator's full score: a swap mid-workout should replace *this* exercise, not
/// re-plan the session around whatever is most owed.
public enum ExerciseAlternatives {
    /// What likeness is made of: mostly the muscles, then the movement, then whether
    /// both are loaded with weight. The three add up to 1.
    public static let muscleWeight = 0.7
    public static let samePatternWeight = 0.15
    public static let sameLoadingWeight = 0.15

    /// How alike two exercises are, 0…1.
    ///
    /// Mostly the overlap in the muscles they train, weighted by how much each trains
    /// them — the cosine of their set-credit profiles, so a bench press and a
    /// dumbbell press score close to 1 and a bench press and a curl near 0. Then a
    /// share for being the same movement, and one for being loaded the same way: when
    /// the squat rack is taken, a leg press stands in for a back squat better than a
    /// bodyweight squat does.
    public static func similarity(_ a: Exercise, _ b: Exercise) -> Double {
        let muscles = Set(a.trainedMuscles).union(b.trainedMuscles)
        var dot = 0.0
        var aSquared = 0.0
        var bSquared = 0.0
        for muscle in muscles {
            let x = a.setCredit(for: muscle)
            let y = b.setCredit(for: muscle)
            dot += x * y
            aSquared += x * x
            bSquared += y * y
        }
        let overlap = aSquared > 0 && bSquared > 0 ? dot / (aSquared.squareRoot() * bSquared.squareRoot()) : 0
        let pattern = a.pattern == b.pattern ? 1.0 : 0.0
        let loading = isWeighted(a.loadStyle) == isWeighted(b.loadStyle) ? 1.0 : 0.0
        let score = muscleWeight * overlap + samePatternWeight * pattern
            + sameLoadingWeight * loading
        return min(max(score, 0), 1)
    }

    /// Whether a load style puts external weight in your hands or on the machine.
    private static func isWeighted(_ style: LoadStyle) -> Bool {
        switch style {
        case .barbell, .dumbbellPair, .dumbbellSingle, .machineStack, .plateLoaded, .cable,
             .bodyweightLoadable:
            true
        case .bodyweight, .band, .timeOrDistance:
            false
        }
    }

    /// The closest stand-ins for `exercise`, most alike first.
    ///
    /// Only exercises this profile allows — equipment, exclusions, experience — that
    /// share at least one of its main muscles, and none of `ids`, which is where the
    /// exercises already in the workout go. `missing` is gear you have said is not
    /// there today, on top of what the profile lists: nothing that needs any of it is
    /// offered. Ties go to the name, so the list is the same every time.
    public static func alternatives(
        to exercise: Exercise,
        profile: UserProfile,
        catalog: ExerciseCatalog,
        excluding ids: Set<String> = [],
        missing: Set<Equipment> = [],
        limit: Int = 3
    ) -> [Exercise] {
        let targets = Set(exercise.primaryMuscles)
        let candidates = catalog.exercises.filter { candidate in
            candidate.id != exercise.id
                && candidate.supportsRepLogging
                && !ids.contains(candidate.id)
                && candidate.equipment.isDisjoint(with: missing)
                && profile.permits(candidate)
                && !targets.isDisjoint(with: candidate.primaryMuscles)
        }
        let ranked = candidates
            .map { (exercise: $0, score: similarity(exercise, $0)) }
            .sorted {
                $0.score != $1.score ? $0.score > $1.score : $0.exercise.name < $1.exercise.name
            }
        return ranked.prefix(max(0, limit)).map { $0.exercise }
    }
}
