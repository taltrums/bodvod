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

private func offline(_ context: FitnessChatContext = coachContext) -> OfflineCoach {
    OfflineCoach(
        context: context,
        profile: UserProfile(),
        recovery: .default,
        catalog: ExerciseCatalog.bundled
    )
}

private func offlineAnswer(_ question: String) -> OfflineCoachReply {
    offline().reply(to: question)
}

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
        TestCase("offline: every starter and follow-up gets a real answer") { t in
            var questions = OfflineCoach.starters
            for question in OfflineCoach.starters {
                questions += offlineAnswer(question).suggestions
            }
            for question in Set(questions) {
                let reply = offlineAnswer(question)
                t.expect(reply.isAnswer, "answered: \(question)")
                t.expect(reply.text != OfflineCoach.unknownReply, "not the unknown reply: \(question)")
            }
        },

        TestCase("offline: today's plan and the week come from the person's data") { t in
            let today = offlineAnswer("What should I train today?").text
            t.expect(today.contains("Bench Press: 3 × 5 at 80 kg"), "plan listed")

            var short = coachContext
            short.belowWeeklyMinimum = ["Hamstrings", "Calves"]
            let week = offline(short).reply(to: "What should I focus on this week?").text
            t.expect(week.contains("Hamstrings and Calves"), "short muscles named")
            t.expect(week.contains("2 times"), "sessions counted")

            var rest = coachContext
            rest.todaysPlan = []
            rest.isRestDay = true
            t.expect(
                offline(rest).reply(to: "what should I do today").text.contains("rest day"),
                "rest day"
            )
        },

        TestCase("offline: questions go to the right topic") { t in
            let cases: [(String, String)] = [
                ("How long should I rest between sets?", "minutes"),
                ("how much protein do i need", "1.6 g"),
                ("Best way to lose fat?", "eating a little less"),
                ("I'm stuck on my bench, not progressing", "Stalls are normal"),
                ("my knee hurts", "can't assess pain"),
                ("should I take creatine", "Creatine"),
                ("how much cardio per week", "150 minutes"),
                ("what is RIR", InfoLibrary.content(for: .rir, profile: UserProfile(), recovery: .default).summary),
            ]
            for (question, expected) in cases {
                let text = offlineAnswer(question).text
                t.expect(text.contains(expected), "\(question) -> \(text.prefix(60))")
            }
        },

        TestCase("offline: a named exercise gets its form cues") { t in
            let squat = offlineAnswer("How do I squat properly?")
            t.expect(squat.text.hasPrefix("Barbell Back Squat"), "squat: \(squat.text.prefix(40))")
            t.expect(squat.text.contains("Set up:") || squat.text.contains("Move:"), "cues")

            let bench = offlineAnswer("tips for bench press form")
            t.expect(bench.text.hasPrefix("Barbell Bench Press"), "bench: \(bench.text.prefix(40))")

            let pullUp = offlineAnswer("how to do a pull up")
            t.expect(pullUp.text.hasPrefix("Pull-Up"), "pull-up: \(pullUp.text.prefix(40))")
        },

        TestCase("offline: off-topic and urgent questions get fixed replies") { t in
            for question in ["Write me a poem", "What's the capital of France?", "plan my trip to Goa"] {
                let reply = offlineAnswer(question)
                t.expectEqual(reply.text, FitnessChatPolicy.offTopicReply, question)
                t.expect(!reply.isAnswer, "not an answer: \(question)")
            }
            t.expectEqual(
                offlineAnswer("which gym shoes are best").text, OfflineCoach.unknownReply,
                "fitness but unknown"
            )
            t.expectEqual(
                offlineAnswer("I get chest pain when I run").text, FitnessChatPolicy.urgentReply,
                "urgent"
            )
        },
    ]
)
