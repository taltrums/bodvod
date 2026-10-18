import Foundation

// The edits Settings makes to your profile, as plain functions.
//
// Here rather than in the UI so the rules they keep are testable without one: a
// muscle you have ruled out cannot also be a priority, "no equipment" is always
// available, and a bodyweight has to be one a person could weigh.

extension UserProfile {
    /// Bodyweights the app accepts, in kilograms. Wide enough for anyone; anything
    /// outside it is a typo, and a typo here would skew every bodyweight lift.
    public static let bodyweightRangeKg: ClosedRange<Double> = 25...350

    /// Rule a muscle out — for an injury — or back in.
    ///
    /// Ruling one out also drops it from the priorities: asking for more of a muscle
    /// you cannot train is a contradiction the generator would otherwise have to
    /// settle quietly.
    public mutating func setMuscle(_ muscle: Muscle, excluded: Bool) {
        if excluded {
            excludedMuscles.insert(muscle)
            priorityMuscles.remove(muscle)
        } else {
            excludedMuscles.remove(muscle)
        }
    }

    /// Ask for more of a muscle, or stop. Refused, returning `false`, for a muscle
    /// that is ruled out.
    @discardableResult
    public mutating func setMuscle(_ muscle: Muscle, prioritised: Bool) -> Bool {
        if prioritised {
            guard !excludedMuscles.contains(muscle) else { return false }
            priorityMuscles.insert(muscle)
        } else {
            priorityMuscles.remove(muscle)
        }
        return true
    }

    /// Never suggest an exercise again, or allow it back.
    public mutating func setExercise(_ exerciseID: String, excluded: Bool) {
        if excluded {
            excludedExerciseIDs.insert(exerciseID)
        } else {
            excludedExerciseIDs.remove(exerciseID)
        }
    }

    /// Change the equipment you have.
    ///
    /// "No equipment" is always kept, since it is what bodyweight exercises need,
    /// and loading is restored where the new equipment needs it, in your units — see
    /// ``EquipmentProfile/with(available:restoringFrom:)``.
    public mutating func setAvailableEquipment(_ available: Set<Equipment>) {
        equipment = equipment.with(
            available: available.union([.none]),
            restoringFrom: .standard(for: units)
        )
    }

    /// Train at a place: its usual equipment becomes yours, and the place is kept so
    /// the beach still reads as the beach rather than bodyweight only.
    public mutating func setPlace(_ place: EquipmentPreset) {
        trainingPlace = place
        setAvailableEquipment(place.equipment)
    }

    /// Where you usually train: the place you picked while your equipment still
    /// matches it, otherwise the first place with exactly your equipment, or `nil`
    /// for a custom set.
    public var usualPlace: EquipmentPreset? {
        let owned = equipment.available.subtracting([.none])
        if let trainingPlace, trainingPlace.equipment.subtracting([.none]) == owned {
            return trainingPlace
        }
        return EquipmentPreset.matching(equipment.available)
    }

    /// This profile as it would be for a workout at `place`: the place's equipment in
    /// place of yours, everything else the same. `nil` keeps your own equipment.
    public func training(at place: EquipmentPreset?) -> UserProfile {
        guard let place, place != usualPlace else { return self }
        var away = self
        away.setPlace(place)
        return away
    }

    /// Set or clear your bodyweight. A value outside ``bodyweightRangeKg`` is refused,
    /// returning `false`, and the old one is kept.
    @discardableResult
    public mutating func setBodyweight(_ kg: Double?) -> Bool {
        guard let kg else {
            bodyweightKg = nil
            return true
        }
        guard kg.isFinite, Self.bodyweightRangeKg.contains(kg) else { return false }
        bodyweightKg = kg
        return true
    }

    /// Exercises ruled out one by one, in name order. An id no longer in the catalog
    /// is left out rather than shown as a bare slug.
    public func excludedExercises(in catalog: ExerciseCatalog) -> [Exercise] {
        excludedExerciseIDs
            .compactMap { catalog.exercise(id: $0) }
            .sorted { $0.name < $1.name }
    }
}

extension ExerciseCatalog {
    /// What ruling a muscle out would take away: every exercise that trains it as a
    /// main or a helper muscle. Stabilisers do not count, the same rule
    /// ``UserProfile/permits(_:)`` applies.
    public func exercises(ruledOutBy muscle: Muscle) -> [Exercise] {
        exercises.filter { $0.trainedMuscles.contains(muscle) }
    }
}

/// Numbers typed by hand.
///
/// Stricter than `Double(_:)`, which also accepts "1e3", "inf", and "nan" — none of
/// which anyone means in a weight field — and more forgiving about the decimal
/// separator, since a comma is what half the world types.
public enum NumberEntry {
    /// Digits with at most one "." or "," as the decimal separator; spaces around it
    /// are ignored. `nil` for empty text and for anything else.
    public static func decimal(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty, trimmed != "." else { return nil }

        var separators = 0
        for character in trimmed {
            if character == "." {
                separators += 1
            } else if !(character.isASCII && character.isWholeNumber) {
                return nil
            }
        }
        guard separators <= 1 else { return nil }
        // "80." and ".5" are what people type mid-number; spell them out so parsing
        // never depends on how lenient `Double(_:)` is about a bare separator.
        let spelled = (trimmed.hasPrefix(".") ? "0" : "") + trimmed
            + (trimmed.hasSuffix(".") ? "0" : "")
        guard let value = Double(spelled), value.isFinite else { return nil }
        return value
    }

    /// Digits only; spaces around them are ignored. `nil` for empty text, anything
    /// else, and a number too large to hold.
    public static func whole(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              trimmed.allSatisfy({ $0.isASCII && $0.isWholeNumber })
        else { return nil }
        return Int(trimmed)
    }
}

extension UserProfile {
    /// Longest note kept on an exercise. A line or two, read mid-workout.
    public static let exerciseNoteLimit = 200

    /// Set or clear your note on an exercise. Whitespace-only clears it; anything
    /// past ``exerciseNoteLimit`` characters is cut.
    public mutating func setNote(_ text: String, for exerciseID: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        exerciseNotes[exerciseID] = trimmed.isEmpty
            ? nil
            : String(trimmed.prefix(Self.exerciseNoteLimit))
    }
}
