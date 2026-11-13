import Foundation

/// A set said out loud, like "bench press, 60 kilos, 8 reps", read into numbers.
///
/// Every field is optional: people say as much as they need to. A missing exercise
/// means the one being worked on, and a missing weight or rep count keeps what the
/// set already holds.
public struct SpokenSet: Equatable, Sendable {
    public var exerciseID: String?
    public var reps: Int?
    /// Always kilograms, converted from what was said.
    public var weightKg: Double?
    public var rir: Double?
    /// "Done", "as planned", "same again": log the next set as it stands.
    public var confirmsPlanned: Bool

    public init(
        exerciseID: String? = nil,
        reps: Int? = nil,
        weightKg: Double? = nil,
        rir: Double? = nil,
        confirmsPlanned: Bool = false
    ) {
        self.exerciseID = exerciseID
        self.reps = reps
        self.weightKg = weightKg
        self.rir = rir
        self.confirmsPlanned = confirmsPlanned
    }

    /// Whether anything said would change or log a set.
    public var hasSetDetails: Bool {
        reps != nil || weightKg != nil || rir != nil || confirmsPlanned
    }
}

/// Reads a spoken set from a speech transcript. English only, like the rest of the app.
///
/// Deliberately forgiving: speech recognition writes "8 reps", "eight reps" and
/// "60kg" interchangeably, and people say "8 at 60" as often as "60 kilos for 8".
public enum SpokenSetParser {
    public static func parse(
        _ transcript: String,
        exercises: [Exercise],
        units: UnitSystem
    ) -> SpokenSet {
        let tokens = numberTokens(words(transcript))
        var result = SpokenSet()
        var consumed = Set<Int>()

        func number(at index: Int) -> Double? {
            guard tokens.indices.contains(index), !consumed.contains(index) else { return nil }
            if case .number(let value) = tokens[index] { return value }
            return nil
        }
        func word(at index: Int) -> String? {
            guard tokens.indices.contains(index) else { return nil }
            if case .word(let text) = tokens[index] { return text }
            return nil
        }

        // Numbers with their meaning spelled out next to them.
        for index in tokens.indices {
            guard let value = number(at: index) else { continue }
            let next = word(at: index + 1)
            let afterNext = word(at: index + 2)
            let previous = word(at: index - 1)

            if let next, repWords.contains(next), afterNext == "in",
               word(at: index + 3) == "reserve", result.rir == nil {
                // "2 reps in reserve"
                result.rir = value
                consumed.insert(index)
            } else if let next, repWords.contains(next), result.reps == nil {
                result.reps = Int(value.rounded())
                consumed.insert(index)
            } else if let next, let unit = weightUnit(next), result.weightKg == nil {
                result.weightKg = unit == .metric ? value : Mass.kg(fromPounds: value)
                consumed.insert(index)
            } else if next == "in", afterNext == "reserve" || afterNext == "the" || afterNext == "tank",
                      result.rir == nil {
                result.rir = value
                consumed.insert(index)
            } else if next == "left" || next == "spare", result.rir == nil {
                result.rir = value
                consumed.insert(index)
            } else if previous == "rir" || previous == "reserve", result.rir == nil {
                result.rir = value
                consumed.insert(index)
            }
        }

        // Numbers placed by the word before them: "for 8", "at 60".
        for index in tokens.indices {
            guard let value = number(at: index), let previous = word(at: index - 1) else { continue }
            if previous == "for" || previous == "of", result.reps == nil {
                result.reps = Int(value.rounded())
                consumed.insert(index)
            } else if previous == "at" || previous == "with", result.weightKg == nil {
                result.weightKg = Mass.canonical(value, from: units)
                consumed.insert(index)
            }
        }

        // Bare numbers left over: "bench 60 8". A whole number up to 30 reads as a rep
        // count when it stands alone; with two, weight comes first, as people say it,
        // unless only the first looks like reps ("8, 60").
        let bare = tokens.indices.compactMap { index in number(at: index) }
        func looksLikeReps(_ value: Double) -> Bool {
            value == value.rounded() && value > 0 && value <= 30
        }
        switch (result.weightKg, result.reps, bare.count) {
        case (_, _, 0):
            break
        case (nil, nil, 1):
            if looksLikeReps(bare[0]) {
                result.reps = Int(bare[0])
            } else {
                result.weightKg = Mass.canonical(bare[0], from: units)
            }
        case (nil, nil, _):
            let (first, second) = (bare[0], bare[1])
            let (weight, reps) = looksLikeReps(first) && !looksLikeReps(second)
                ? (second, first) : (first, second)
            result.weightKg = Mass.canonical(weight, from: units)
            result.reps = Int(reps.rounded())
        case (nil, _, _):
            result.weightKg = Mass.canonical(bare[0], from: units)
        case (_, nil, _):
            result.reps = Int(bare[0].rounded())
        default:
            break
        }

        let plain = tokens.compactMap { token -> String? in
            if case .word(let text) = token { return text }
            return nil
        }
        if plain.contains("bodyweight") || containsPhrase(plain, ["body", "weight"]) {
            result.weightKg = result.weightKg ?? 0
        }
        result.confirmsPlanned = confirmations.contains { containsPhrase(plain, $0) }
        result.exerciseID = matchExercise(in: namingWords(plain), among: exercises)
        return result
    }

    // MARK: Exercise matching

    /// The exercise named in the words, if one is named clearly.
    ///
    /// A full name or alias said out loud beats a partial one, and a longer one beats
    /// a shorter one, so "incline bench" picks the incline press over the flat bench.
    /// A tie between two different exercises names neither.
    public static func matchExercise(in words: [String], among exercises: [Exercise]) -> String? {
        let best = exerciseMatches(in: words, among: exercises)
        return best.ids.count == 1 ? best.ids.first : nil
    }

    /// Whether a transcript names any exercise in `exercises`, even unclearly, and
    /// which ones score best. Used to tell "that isn't in this workout" apart from
    /// "no exercise named".
    public static func exerciseMatches(
        inTranscript transcript: String,
        among exercises: [Exercise]
    ) -> (score: Int, ids: Set<String>) {
        let plain = numberTokens(words(transcript)).compactMap { token -> String? in
            if case .word(let text) = token { return text }
            return nil
        }
        return exerciseMatches(in: namingWords(plain), among: exercises)
    }

    static func exerciseMatches(
        in words: [String],
        among exercises: [Exercise]
    ) -> (score: Int, ids: Set<String>) {
        let said = words.filter { !fillerWords.contains($0) }.map(stem)
        guard !said.isEmpty else { return (0, []) }
        let saidSet = Set(said)

        var best: (score: Int, ids: Set<String>) = (0, [])
        for exercise in exercises {
            var score = 0
            for phrase in [exercise.name] + exercise.aliases {
                let phraseWords = Self.words(phrase).filter { !fillerWords.contains($0) }.map(stem)
                guard !phraseWords.isEmpty else { continue }
                if containsPhrase(said, phraseWords) {
                    score = max(score, phraseWords.count * 10 + 5)
                } else if phraseWords.allSatisfy(saidSet.contains) {
                    score = max(score, phraseWords.count * 10)
                } else {
                    let distinctive = phraseWords.filter { saidSet.contains($0) && !genericWords.contains($0) }
                    score = max(score, distinctive.count * 3)
                }
            }
            if score > best.score {
                best = (score, [exercise.id])
            } else if score == best.score, score > 0 {
                best.ids.insert(exercise.id)
            }
        }
        return best
    }

    /// The words that could name an exercise: not reps, units or set talk.
    static func namingWords(_ words: [String]) -> [String] {
        words.filter {
            !repWords.contains($0) && weightUnit($0) == nil && !setTalk.contains($0)
        }
    }

    static let setTalk: Set<String> = [
        "done", "planned", "same", "again", "finished", "it", "reserve", "rir", "tank",
        "left", "spare", "in", "as", "bodyweight", "body", "weight",
    ]

    // MARK: Words

    enum Token: Equatable {
        case word(String)
        case number(Double)
    }

    static let repWords: Set<String> = ["rep", "reps", "repetition", "repetitions", "times"]
    static let fillerWords: Set<String> = [
        "a", "an", "the", "and", "of", "for", "at", "with", "set", "sets", "did", "i",
        "just", "log", "logged", "um", "uh", "on", "my", "to",
    ]
    /// Words too common across the catalog to pick an exercise on their own.
    static let genericWords = Set(
        [
            "press", "barbell", "dumbbell", "machine", "cable", "seated", "standing", "grip",
            "single", "arm", "leg", "raise", "row", "curl", "extension", "flye", "fly",
        ].map { stem($0) }
    )
    static let confirmations: [[String]] = [
        ["done"], ["as", "planned"], ["same", "again"], ["same", "as", "planned"],
        ["log", "it"], ["finished"],
    ]

    static func weightUnit(_ word: String) -> UnitSystem? {
        switch word {
        case "kg", "kgs", "kilo", "kilos", "kilogram", "kilograms", "kilogramme", "kilogrammes":
            .metric
        case "lb", "lbs", "pound", "pounds":
            .imperial
        default:
            nil
        }
    }

    /// Lowercased words, with "60kg" split into "60 kg" and hyphens into spaces.
    static func words(_ text: String) -> [String] {
        var spaced = ""
        var previous: Character?
        for character in text.lowercased() {
            if let previous, previous.isNumber, character.isLetter { spaced.append(" ") }
            if let previous, previous.isLetter, character.isNumber { spaced.append(" ") }
            if character.isLetter || character.isNumber || character == "." {
                spaced.append(character)
            } else if character != "'" && character != "’" {
                spaced.append(" ")
            }
            previous = character
        }
        return spaced
            .split(separator: " ")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            .filter { !$0.isEmpty }
    }

    /// "Curls" and "curl", "pull ups" and "pull up" are the same exercise.
    static func stem(_ word: String) -> String {
        word.count >= 3 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
    }

    static func containsPhrase(_ haystack: [String], _ needle: [String]) -> Bool {
        guard !needle.isEmpty, needle.count <= haystack.count else { return false }
        for start in 0...(haystack.count - needle.count)
            where Array(haystack[start..<(start + needle.count)]) == needle {
            return true
        }
        return false
    }

    private static let units: [String: Double] = [
        "zero": 0, "oh": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
        "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
        "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Double] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70,
        "eighty": 80, "ninety": 90,
    ]

    /// A number written in digits, and only digits: `Double("nan")` would parse too.
    private static func digits(_ word: String) -> Double? {
        guard word.first?.isASCII == true, word.first?.isNumber == true else { return nil }
        return Double(word)
    }

    /// Joins spoken numbers into values: "one hundred and two point five" is 102.5,
    /// "sixty and a half" is 60.5, "62.5" stays 62.5.
    static func numberTokens(_ words: [String]) -> [Token] {
        var tokens: [Token] = []
        var index = 0

        func isNumberWord(_ word: String) -> Bool {
            units[word] != nil || tens[word] != nil || word == "hundred" || digits(word) != nil
        }

        while index < words.count {
            let word = words[index]
            guard isNumberWord(word), word != "oh" else {
                tokens.append(.word(word))
                index += 1
                continue
            }
            if let written = digits(word) {
                var value = written
                index += 1
                if words[safe: index] == "and", words[safe: index + 1] == "a",
                   words[safe: index + 2] == "half" {
                    value += 0.5
                    index += 3
                }
                tokens.append(.number(value))
                continue
            }

            var total = 0.0
            var current = 0.0
            while index < words.count {
                let word = words[index]
                if let value = units[word] {
                    current += value
                } else if let value = tens[word] {
                    current += value
                } else if word == "hundred" {
                    current = max(current, 1) * 100
                } else if word == "and", let next = words[safe: index + 1],
                          units[next] != nil || tens[next] != nil {
                    // "a hundred and five"
                } else {
                    break
                }
                index += 1
            }
            total += current

            if words[safe: index] == "point", let next = words[safe: index + 1] {
                if let digit = units[next], digit < 10 {
                    total += digit / 10
                    index += 2
                } else if let fraction = digits(next), !next.contains(".") {
                    total += fraction / pow(10, Double(next.count))
                    index += 2
                }
            } else if words[safe: index] == "and", words[safe: index + 1] == "a",
                      words[safe: index + 2] == "half" {
                total += 0.5
                index += 3
            }
            tokens.append(.number(total))
        }
        return tokens
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension WorkoutSession {
    /// The exercise with the most recently logged set, if any set is logged.
    public var lastLoggedEntryID: UUID? {
        entries.compactMap { entry -> (id: UUID, date: Date)? in
            guard let date = entry.sets.filter(\.isCompleted).compactMap(\.completedAt).max() else {
                return nil
            }
            return (entry.id, date)
        }
        .max { $0.date < $1.date }?
        .id
    }
}

/// What saying a set did to the workout.
public enum SpokenSetOutcome: Equatable, Sendable {
    /// A set was logged. `previous` is the set as it was before, or `nil` when the
    /// exercise had no set left and one was added, so it can be put back exactly.
    case logged(entryID: UUID, setID: UUID, previous: SetRecord?)
    /// Numbers were heard but no exercise in this workout has a set to log.
    case noExercise
    /// Nothing that reads as a set: no reps, weight, reserve or "done".
    case nothingToLog
}

extension WorkoutSession {
    /// Log a spoken set: into the exercise it names, or the one being worked on,
    /// filling the next set to do with what was said and keeping the rest as planned.
    public mutating func applySpokenSet(
        _ spoken: SpokenSet,
        catalog: ExerciseCatalog,
        at stamp: Date
    ) -> SpokenSetOutcome {
        guard spoken.hasSetDetails else { return .nothingToLog }
        let loggable = orderedEntries.filter {
            catalog.exercise(id: $0.exerciseID)?.supportsRepLogging ?? true
        }

        let target: ExerciseEntry?
        if let exerciseID = spoken.exerciseID {
            let named = loggable.filter { $0.exerciseID == exerciseID }
            target = named.first { $0.nextPendingSet != nil } ?? named.first
        } else {
            target = nextPendingEntry(after: lastLoggedEntryID).flatMap { next in
                loggable.contains { $0.id == next.id } ? next : nil
            } ?? loggable.first { $0.nextPendingSet != nil }
        }
        guard let target, let entryIndex = entries.firstIndex(where: { $0.id == target.id }) else {
            return .noExercise
        }

        var previous: SetRecord?
        let setIndex: Int
        if let pending = entries[entryIndex].sets.firstIndex(where: { !$0.isCompleted }) {
            previous = entries[entryIndex].sets[pending]
            setIndex = pending
        } else {
            let last = entries[entryIndex].sets.last
            entries[entryIndex].sets.append(
                SetRecord(kind: .working, reps: last?.reps ?? 8, weightKg: last?.weightKg ?? 0)
            )
            setIndex = entries[entryIndex].sets.count - 1
        }

        let tracksWeight = catalog.exercise(id: target.exerciseID)?.loadStyle.tracksWeight ?? true
        var record = entries[entryIndex].sets[setIndex]
        if let reps = spoken.reps { record.reps = max(0, reps) }
        if tracksWeight, let weight = spoken.weightKg { record.weightKg = max(0, weight) }
        if let rir = spoken.rir { record.rir = min(max(rir, 0), 10) }
        record.isCompleted = true
        record.completedAt = stamp
        entries[entryIndex].sets[setIndex] = record
        return .logged(entryID: target.id, setID: record.id, previous: previous)
    }

    /// Put a spoken set back the way it was: restore the set, or remove it when
    /// saying it added it.
    public mutating func undoSpokenSet(entryID: UUID, setID: UUID, previous: SetRecord?) {
        guard let entryIndex = entries.firstIndex(where: { $0.id == entryID }),
              let setIndex = entries[entryIndex].sets.firstIndex(where: { $0.id == setID })
        else { return }
        if let previous {
            entries[entryIndex].sets[setIndex] = previous
        } else {
            entries[entryIndex].sets.remove(at: setIndex)
        }
    }
}
