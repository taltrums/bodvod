import BodVodCore
import Foundation

// The fitness chat's rules that hold without a model: what is sent, what never
// reaches the model, and what the model is told.

private let coachContext = FitnessChatContext(
    goal: "Strength",
    experience: "Intermediate",
    ageRange: "30–39",
    daysPerWeek: 4,
    sessionMinutes: 60,
    units: "kg",
    sessionsThisWeek: 2,
    todaysPlan: ["Bench Press: 3 × 5 at 80 kg", "Barbell Row: 3 × 8 at 60 kg"],
    recentWorkouts: (1...10).map { "Day \($0): Squat" }
)

let coachSuite = TestSuite(
    "Coach",
    [
        TestCase("empty questions are not sent and long ones are cut") { t in
            t.expectEqual(FitnessChatPolicy.cleaned("   \n "), nil, "blank")
            t.expectEqual(FitnessChatPolicy.cleaned("  How long should I rest? "), "How long should I rest?", "trimmed")
            let long = String(repeating: "a", count: 2_000)
            t.expectEqual(
                FitnessChatPolicy.cleaned(long)?.count, FitnessChatPolicy.maxQuestionLength, "cut"
            )
        },

        TestCase("urgent symptoms get the fixed reply, training words do not") { t in
            t.expect(FitnessChatPolicy.soundsUrgent("I get chest pain when I run"), "chest pain")
            t.expect(FitnessChatPolicy.soundsUrgent("I can’t breathe after squats"), "curly apostrophe")
            t.expect(FitnessChatPolicy.soundsUrgent("I nearly passed out on deadlifts"), "passed out")
            t.expect(!FitnessChatPolicy.soundsUrgent("How do I improve my breaststroke?"), "swimming")
            t.expect(!FitnessChatPolicy.soundsUrgent("How do I breathe when I bench?"), "breathing cue")
            t.expect(!FitnessChatPolicy.soundsUrgent("Chest day tips?"), "chest day")
        },

        TestCase("the instructions keep the chat to fitness and carry the person's data") { t in
            let text = FitnessChatPolicy.instructions(context: coachContext)
            t.expect(text.contains("only talk about fitness"), "fitness only")
            t.expect(text.contains("isAboutFitness to false"), "off-topic flag")
            t.expect(text.contains("never a diagnosis"), "no diagnosis")
            t.expect(text.contains("Goal: Strength"), "goal")
            t.expect(text.contains("Bench Press: 3 × 5 at 80 kg"), "today's plan")
            t.expect(text.contains("Age range: 30–39"), "age range")
        },

        TestCase("context lists are capped and empty ones say so") { t in
            let text = coachContext.rendered()
            t.expect(text.contains("Day 6: Squat"), "sixth kept")
            t.expect(!text.contains("Day 7: Squat"), "seventh dropped")
            t.expect(text.contains("Muscles below their weekly minimum: none"), "empty list")
            t.expect(!text.contains("personal records"), "records left out when none")
        },

        TestCase("a follow-up carries the last few lines, not notices") { t in
            t.expectEqual(FitnessChatPolicy.prompt(question: "Hi?", history: []), "Hi?", "first question alone")
            var history: [ChatMessage] = []
            for n in 1...5 {
                history.append(ChatMessage(role: .user, text: "Question \(n)"))
                history.append(ChatMessage(role: .coach, text: "Answer \(n)"))
            }
            history.append(ChatMessage(role: .notice, text: FitnessChatPolicy.offTopicReply))
            let prompt = FitnessChatPolicy.prompt(question: "And for legs?", history: history)
            t.expect(prompt.hasSuffix("And for legs?"), "question last")
            t.expect(prompt.contains("Person: Question 3"), "recent kept")
            t.expect(!prompt.contains("Question 2"), "older dropped")
            t.expect(!prompt.contains(FitnessChatPolicy.offTopicReply), "notice left out")
        },
    ]
)
