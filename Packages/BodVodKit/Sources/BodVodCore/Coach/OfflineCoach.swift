import Foundation

/// One answer from the offline coach, with a few questions worth asking next.
public struct OfflineCoachReply: Sendable, Hashable {
    public let text: String
    public let suggestions: [String]
    /// False when the question was off-topic or had no answer here.
    public let isAnswer: Bool

    public init(text: String, suggestions: [String] = [], isAnswer: Bool = true) {
        self.text = text
        self.suggestions = suggestions
        self.isAnswer = isAnswer
    }
}

/// The fitness chat for iPhones without Apple Intelligence.
///
/// No model: each question is matched against a fixed set of fitness topics and
/// the exercise catalog, and answered from short written guidance, the app's own
/// explanations (``InfoLibrary``) and the person's data. It can only say what is
/// written here, which is also why it can never drift off-topic.
public struct OfflineCoach: Sendable {
    public let context: FitnessChatContext
    public let profile: UserProfile
    public let recovery: RecoveryProfile
    public let catalog: ExerciseCatalog

    public init(
        context: FitnessChatContext,
        profile: UserProfile,
        recovery: RecoveryProfile,
        catalog: ExerciseCatalog
    ) {
        self.context = context
        self.profile = profile
        self.recovery = recovery
        self.catalog = catalog
    }

    /// Questions the offline coach answers well, for an empty chat.
    public static let starters: [String] = [
        "What should I train today?",
        "What should I focus on this week?",
        "How do I warm up?",
        "How much protein should I eat?",
    ]

    public static let unknownReply =
        "I don't have a ready answer for that one. I can help with your plan, recovery, "
        + "rest, warm-ups, sets and reps, form for an exercise, cardio, sleep and protein."

    public func reply(to question: String) -> OfflineCoachReply {
        if FitnessChatPolicy.soundsUrgent(question) {
            return OfflineCoachReply(text: FitnessChatPolicy.urgentReply, isAnswer: false)
        }
        let text = Self.normalized(question)
        let words = Self.words(text)

        let best = Topic.allCases
            .map { ($0, $0.score(text: text, words: words)) }
            .filter { $0.1 > 0 }
            // On a tie, a topic beats the generic "today".
            .max { ($0.1, $0.0 == .today ? 0 : 1) < ($1.1, $1.0 == .today ? 0 : 1) }

        // An exercise named in a "how do I" question, or with nothing else to go on,
        // gets its form cues.
        if let exercise = exercise(in: words) {
            let asksHow = Self.techniqueWords.contains { Self.has($0, text: text, words: words) }
            if asksHow || best == nil || best?.0 == .greeting {
                return formAnswer(exercise)
            }
        }

        guard let (topic, _) = best else {
            let aboutFitness = Self.fitnessWords.contains { Self.has($0, text: text, words: words) }
            return OfflineCoachReply(
                text: aboutFitness ? Self.unknownReply : FitnessChatPolicy.offTopicReply,
                suggestions: Array(Self.starters.prefix(3)),
                isAnswer: false
            )
        }
        return answer(topic)
    }

    // MARK: Matching

    static func normalized(_ text: String) -> String {
        let lowered = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let spaced = lowered.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "'" ? Character(scalar) : " "
        }
        let collapsed = String(spaced).split(separator: " ").joined(separator: " ")
        return " \(collapsed) "
    }

    static func words(_ normalized: String) -> [String] {
        normalized.split(separator: " ").map(String.init)
    }

    /// A phrase matches as a run of whole words; a single word of four letters or
    /// more also matches as the start of a word, so "stretch" finds "stretching".
    static func has(_ keyword: String, text: String, words: [String]) -> Bool {
        if keyword.contains(" ") { return text.contains(" \(keyword) ") }
        if keyword.count >= 4 { return words.contains { $0.hasPrefix(keyword) } }
        return words.contains(keyword)
    }

    static let techniqueWords = [
        "how do i", "how to", "how should i", "form", "technique", "cue", "proper", "tips",
        "correct", "properly", "do a", "perform",
    ]

    static let fitnessWords = [
        "gym", "workout", "exercis", "train", "lift", "muscle", "weight", "rep", "reps",
        "set", "sets", "cardio", "fitness", "fit", "body", "strong", "abs", "core", "leg",
        "legs", "arm", "arms", "chest", "back", "shoulder", "glute", "bicep", "tricep",
        "squat", "bench", "deadlift", "run", "health", "sport", "athlet",
    ]

    /// The catalog exercise the question names best, if any. Every word of the
    /// exercise's movement (its last word: squat, press, row) must appear, and the
    /// name whose other words match most wins.
    func exercise(in words: [String]) -> Exercise? {
        let asked = Set(words.map(Self.singular))
        var best: (exercise: Exercise, score: Double, length: Int)?
        for exercise in catalog.exercises {
            for name in [exercise.name] + exercise.aliases {
                let parts = Self.words(Self.normalized(name)).map(Self.singular)
                guard let movement = parts.last, asked.contains(movement) else { continue }
                let matched = parts.filter(asked.contains).count
                // "Up" in "pull up" says too little on its own.
                if movement.count < 4, matched < parts.count { continue }
                let score = Double(matched) / Double(parts.count)
                if best == nil || score > best!.score
                    || (score == best!.score && parts.count < best!.length)
                {
                    best = (exercise, score, parts.count)
                }
            }
        }
        return best?.exercise
    }

    static func singular(_ word: String) -> String {
        word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
    }

    // MARK: Topics

    enum Topic: CaseIterable {
        case today, week, tired, sore, restBetweenSets, warmUp, protein, sleep, water,
             fatLoss, muscleGain, strength, plateau, cardio, mobility, setsAndReps,
             beginner, motivation, deload, rir, oneRepMax, landmarks, supersets, rpe,
             pain, records, supplements, greeting

        var keywords: [String] {
            switch self {
            case .today: ["today", "train today", "workout today", "what should i do", "what should i train", "next workout", "my plan", "today's plan", "the plan"]
            case .week: ["this week", "focus on", "behind", "lagging", "weak point", "need more", "missing", "neglect"]
            case .tired: ["tired", "fatigue", "recover", "overtrain", "exhausted", "burnt out", "burned out", "rest day", "day off"]
            case .sore: ["sore", "doms", "aching", "achy", "stiff"]
            case .restBetweenSets: ["rest between", "between sets", "rest time", "how long should i rest", "how long to rest", "rest period"]
            case .warmUp: ["warm up", "warmup", "warm-up", "warming up"]
            case .protein: ["protein", "eat", "diet", "nutrition", "calorie", "food", "meal", "macro"]
            case .sleep: ["sleep", "nap", "insomnia"]
            case .water: ["water", "hydrat", "drink"]
            case .fatLoss: ["lose weight", "fat loss", "lose fat", "weight loss", "cutting", "belly", "lean", "burn fat"]
            case .muscleGain: ["build muscle", "gain muscle", "bigger", "hypertrophy", "bulk", "grow", "size", "gain weight"]
            case .strength: ["stronger", "strength", "get strong", "lift more", "heavier"]
            case .plateau: ["plateau", "stuck", "stall", "not progressing", "no progress", "not improving"]
            case .cardio: ["cardio", "running", "jog", "cycling", "walking", "steps", "conditioning", "stamina", "endurance", "hiit"]
            case .mobility: ["stretch", "mobility", "flexib", "yoga", "tight"]
            case .setsAndReps: ["how many sets", "how many reps", "volume", "rep range", "sets and reps", "sets per"]
            case .beginner: ["beginner", "new to", "first time", "getting started", "just started", "where do i start", "how do i start"]
            case .motivation: ["motivat", "lazy", "consisten", "habit", "don't feel like", "dont feel like", "skip", "discipline"]
            case .deload: ["deload", "lighter week", "easy week"]
            case .rir: ["rir", "reps in reserve", "close to failure", "to failure", "failure"]
            case .oneRepMax: ["1rm", "one rep max", "max", "e1rm"]
            case .landmarks: ["mev", "mav", "mrv", "landmark"]
            case .supersets: ["superset"]
            case .rpe: ["rpe", "how hard"]
            case .pain: ["pain", "hurt", "injur", "pulled", "strain", "sprain", "twinge", "tweak", "knee", "lower back"]
            case .records: ["record", "pr", "prs", "progress", "improv", "how am i doing"]
            case .supplements: ["creatine", "supplement", "pre workout", "preworkout", "caffeine", "whey", "vitamin"]
            case .greeting: ["hi", "hello", "hey", "thanks", "thank you", "good morning"]
            }
        }

        /// Longer keyword matches count for more, so "rest between sets" beats "sets".
        func score(text: String, words: [String]) -> Int {
            keywords.reduce(0) { total, keyword in
                OfflineCoach.has(keyword, text: text, words: words) ? total + keyword.count : total
            }
        }
    }

    private func guide(_ topic: InfoTopic) -> String {
        InfoLibrary.content(for: topic, profile: profile, recovery: recovery).summary
    }

    private func list(_ items: [String], limit: Int = 4) -> String {
        let shown = Array(items.prefix(limit))
        switch shown.count {
        case 0: return ""
        case 1: return shown[0]
        default: return shown.dropLast().joined(separator: ", ") + " and " + shown.last!
        }
    }

    func answer(_ topic: Topic) -> OfflineCoachReply {
        let goal = profile.goal
        let reps = goal.preferredRepRange.description
        switch topic {
        case .today:
            if context.isRestDay, context.todaysPlan.isEmpty {
                return OfflineCoachReply(
                    text: "Today is a rest day in your plan. A walk or some light mobility is a "
                        + "good choice if you want to move. Your next session will be built from "
                        + "what has recovered by then.",
                    suggestions: ["How do I recover better?", "What should I focus on this week?"]
                )
            }
            guard !context.todaysPlan.isEmpty else {
                return OfflineCoachReply(
                    text: "There's no workout suggested right now. Today's screen says why. You "
                        + "can still build your own workout from there.",
                    suggestions: ["What should I focus on this week?"]
                )
            }
            return OfflineCoachReply(
                text: "Today's suggested workout:\n"
                    + context.todaysPlan.prefix(6).map { "• \($0)" }.joined(separator: "\n")
                    + "\n\nIt's picked from what looks recovered and what this week still needs. "
                    + "Start it from Today, or swap anything that doesn't suit you.",
                suggestions: ["How long should I rest between sets?", "How do I warm up?"]
            )

        case .week:
            var text = "You've trained \(context.sessionsThisWeek) time"
                + (context.sessionsThisWeek == 1 ? "" : "s")
                + " in the last 7 days, against a plan of \(context.daysPerWeek)."
            if context.belowWeeklyMinimum.isEmpty {
                text += " No muscle is below its weekly minimum, so keeping your usual sessions "
                    + "going is a good focus."
            } else {
                text += " \(list(context.belowWeeklyMinimum)) "
                    + (context.belowWeeklyMinimum.count == 1 ? "is" : "are")
                    + " below the weekly minimum, so the next plans will lean towards "
                    + (context.belowWeeklyMinimum.count == 1 ? "it." : "them.")
            }
            if !context.aboveWeeklyMaximum.isEmpty {
                text += " \(list(context.aboveWeeklyMaximum)) may be getting more than "
                    + "you can recover from, so easing off there could help."
            }
            return OfflineCoachReply(text: text, suggestions: ["What should I train today?", "What are MEV, MAV and MRV?"])

        case .tired:
            var text = ""
            if !context.mostTired.isEmpty {
                text = "From what you've logged, the most tired muscles are \(list(context.mostTired)). "
            }
            text += "Recovery mostly comes from sleep, enough food and protein, and time. "
                + "If you feel run down for more than a few days, a lighter session or an extra "
                + "rest day is reasonable. Telling BodVod how you feel on Today shapes the plan too."
            return OfflineCoachReply(text: text, suggestions: ["How much sleep do I need?", "What is a deload?"])

        case .sore:
            return OfflineCoachReply(
                text: "Soreness a day or two after training is common, especially after new "
                    + "exercises or more volume than usual. Light movement, sleep and eating "
                    + "enough usually help. It's fine to train other muscles meanwhile. Sharp "
                    + "pain, swelling or soreness that gets worse is different: rest it and get "
                    + "it checked.",
                suggestions: ["How do I recover better?", "Should I stretch?"]
            )

        case .restBetweenSets:
            return OfflineCoachReply(
                text: guide(.rest) + " As a rough guide, many people rest 2–3 minutes on heavy "
                    + "compound lifts and 1–2 minutes on smaller exercises. Resting until you can "
                    + "do your next set well matters more than the exact time.",
                suggestions: ["How many sets and reps should I do?", "What is RIR?"]
            )

        case .warmUp:
            return OfflineCoachReply(
                text: "A simple warm-up: 5 minutes of easy movement to get warm, then a few "
                    + "lighter sets of your first exercise, building up towards your working "
                    + "weight. " + guide(.warmUps),
                suggestions: ["Should I stretch?", "How long should I rest between sets?"]
            )

        case .protein:
            return OfflineCoachReply(
                text: "For people who lift, a common guideline is about 1.6 g of protein per kg "
                    + "of bodyweight a day, spread over a few meals. Beyond that, mostly whole "
                    + "foods, enough fruit and vegetables, and total calories that fit your "
                    + "goal matter most. For a medical condition or a specific diet, a "
                    + "dietitian can help.",
                suggestions: ["How do I lose fat?", "How do I build muscle?"]
            )

        case .sleep:
            return OfflineCoachReply(
                text: "Most adults do best on 7–9 hours. Sleep is when much of recovery "
                    + "happens, so short nights can make training feel harder. A regular "
                    + "bedtime, a dark cool room and less caffeine late in the day help many "
                    + "people. Open Sleep & lifestyle on Today to see your watch readings, "
                    + "log sleep by hand or compare habits with the following night.",
                suggestions: ["How do I recover better?"]
            )

        case .water:
            return OfflineCoachReply(
                text: "Drinking regularly through the day and a little more around training "
                    + "and in hot weather is enough for most people. Pale yellow urine is a "
                    + "rough sign you're drinking enough.",
                suggestions: ["How much protein should I eat?"]
            )

        case .fatLoss:
            return OfflineCoachReply(
                text: "Fat loss mostly comes from eating a little less than you burn, "
                    + "steadily, over weeks. Keep lifting so you hold on to muscle, keep "
                    + "protein high, and add walking or cardio you enjoy. Losing around "
                    + "0.5–1% of bodyweight a week is a pace many people can keep up.",
                suggestions: ["How much protein should I eat?", "How much cardio should I do?"]
            )

        case .muscleGain:
            return OfflineCoachReply(
                text: "Muscle grows with enough hard sets each week, slowly adding weight or "
                    + "reps over time, enough protein and food, and sleep. Sets of about "
                    + "6–12 reps taken close to failure work well for most people. Your "
                    + "plan follows your goal (\(goal.displayName)) and adds load as you get "
                    + "stronger.",
                suggestions: ["How many sets and reps should I do?", "How much protein should I eat?"]
            )

        case .strength:
            return OfflineCoachReply(
                text: guide(.progression) + " Strength usually comes fastest from the same "
                    + "main lifts done regularly in lower rep ranges, with good form and "
                    + "enough rest between sets.",
                suggestions: ["What is my estimated 1RM?", "I'm stuck on a lift"]
            )

        case .plateau:
            return OfflineCoachReply(
                text: "Stalls are normal. Things that often help: check sleep and food first, "
                    + "take a lighter week, change the rep range for a few weeks, or swap to a "
                    + "close variation of the lift. Adding small amounts of weight, or one rep "
                    + "at a time, keeps progress going for longer.",
                suggestions: ["What is a deload?", "How do I get stronger?"]
            )

        case .cardio:
            return OfflineCoachReply(
                text: "General guidance for adults is about 150 minutes of moderate activity "
                    + "a week, like brisk walking or cycling, or 75 minutes of harder work. "
                    + "Cardio and lifting go well together; doing hard cardio after lifting, "
                    + "or on another day, keeps your lifts fresher.",
                suggestions: ["How do I lose fat?", "What should I train today?"]
            )

        case .mobility:
            return OfflineCoachReply(
                text: "Before lifting, moving through the exercise's range with lighter sets "
                    + "usually helps more than long static stretches. Longer stretching or "
                    + "mobility work fits well after training or on rest days, if a joint "
                    + "feels tight or a position is hard to reach.",
                suggestions: ["How do I warm up?"]
            )

        case .setsAndReps:
            return OfflineCoachReply(
                text: "For your goal (\(goal.displayName)) BodVod aims for about \(reps) reps "
                    + "a set. " + guide(.effectiveSets) + " Many people grow well on roughly "
                    + "10–20 hard sets per muscle a week, split over two or more sessions.",
                suggestions: ["What are MEV, MAV and MRV?", "What is RIR?"]
            )

        case .beginner:
            return OfflineCoachReply(
                text: "Start with a few basic exercises two or three times a week, using "
                    + "weights you can lift with good form, and add a little at a time. "
                    + "Consistency matters more than the perfect plan. Follow Today's "
                    + "suggestion, and open the form guide for any exercise you're unsure of.",
                suggestions: ["How do I warm up?", "How do I squat?"]
            )

        case .motivation:
            return OfflineCoachReply(
                text: "Most people find it easier with a fixed time each week, short sessions "
                    + "on low days rather than skipping, and noticing small wins like a rep "
                    + "more than last time. On a bad day, doing just the first exercise often "
                    + "turns into the whole workout.",
                suggestions: ["What should I train today?", "How am I progressing?"]
            )

        case .deload:
            return OfflineCoachReply(text: guide(.deload), suggestions: ["I'm stuck on a lift"])

        case .rir:
            return OfflineCoachReply(text: guide(.rir), suggestions: ["How many sets and reps should I do?"])

        case .oneRepMax:
            return OfflineCoachReply(text: guide(.estimatedMax), suggestions: ["How do I get stronger?"])

        case .landmarks:
            return OfflineCoachReply(text: guide(.volumeLandmarks), suggestions: ["What should I focus on this week?"])

        case .supersets:
            return OfflineCoachReply(text: guide(.supersets), suggestions: ["How long should I rest between sets?"])

        case .rpe:
            return OfflineCoachReply(text: guide(.sessionRPE), suggestions: ["What is RIR?"])

        case .pain:
            return OfflineCoachReply(
                text: "I can't assess pain or injuries. In general: stop any movement that "
                    + "hurts, train around it rather than through it, and see a doctor or "
                    + "physiotherapist if it's sharp, swollen, or still there after a few "
                    + "days. You can rule out an exercise or muscle in Settings, Injuries and "
                    + "limits, so BodVod won't suggest it.",
                suggestions: ["What should I train today?"]
            )

        case .records:
            if context.recentRecords.isEmpty {
                return OfflineCoachReply(
                    text: "There are no records yet. They appear as you log workouts, the "
                        + "first time a lift beats your best weight or estimated max. The "
                        + "Progress screen shows how each lift is trending.",
                    suggestions: ["How do I get stronger?"]
                )
            }
            return OfflineCoachReply(
                text: "Your recent records:\n"
                    + context.recentRecords.prefix(4).map { "• \($0)" }.joined(separator: "\n")
                    + "\n\nThe Progress screen shows how each lift is trending.",
                suggestions: ["How do I get stronger?", "I'm stuck on a lift"]
            )

        case .supplements:
            return OfflineCoachReply(
                text: "Supplements matter much less than training, food and sleep. Creatine "
                    + "monohydrate and protein powder are the most studied and are widely "
                    + "used; caffeine can help some people train harder. If you have a health "
                    + "condition or take medication, check with a doctor first.",
                suggestions: ["How much protein should I eat?"]
            )

        case .greeting:
            return OfflineCoachReply(
                text: "Hi. Ask me about your plan, recovery, an exercise, or training in general.",
                suggestions: Array(Self.starters.prefix(3))
            )
        }
    }

    func formAnswer(_ exercise: Exercise) -> OfflineCoachReply {
        let muscles = exercise.primaryMuscles.map(\.displayName)
        var lines = ["\(exercise.name)" + (muscles.isEmpty ? "" : " mainly works \(list(muscles))") + "."]
        let cues = exercise.cues
        if !cues.setup.isEmpty { lines.append("Set up: \(cues.setup)") }
        if !cues.execution.isEmpty { lines.append("Move: \(cues.execution)") }
        if !cues.mistake.isEmpty { lines.append("Watch for: \(cues.mistake)") }
        lines.append("Its form guide in Exercises has pictures.")
        return OfflineCoachReply(
            text: lines.joined(separator: "\n"),
            suggestions: ["How do I warm up?", "How many sets and reps should I do?"]
        )
    }
}
