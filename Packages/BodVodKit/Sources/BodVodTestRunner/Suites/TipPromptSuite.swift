import BodVodCore
import Foundation

// The tip jar prompt is shown once, ever, so getting the rule wrong in either
// direction is noticed: too early nags a new user, and a bug that shows it twice
// breaks the one promise it makes.
let tipPromptSuite = TestSuite(
    "TipPrompt",
    [
        TestCase("waits two weeks and three workouts") { t in
            let policy = TipPromptPolicy.standard
            let start = Date(timeIntervalSince1970: 1_000_000)
            let day: TimeInterval = 24 * 60 * 60

            t.expect(
                !policy.isDue(firstLaunch: start, now: start + 13 * day, workoutCount: 10,
                              alreadyShown: false),
                "13 days is too soon"
            )
            t.expect(
                !policy.isDue(firstLaunch: start, now: start + 30 * day, workoutCount: 2,
                              alreadyShown: false),
                "two workouts is not enough use"
            )
            t.expect(
                policy.isDue(firstLaunch: start, now: start + 14 * day, workoutCount: 3,
                             alreadyShown: false),
                "14 days and 3 workouts is due"
            )
        },

        TestCase("never shows twice") { t in
            let start = Date(timeIntervalSince1970: 1_000_000)
            t.expect(
                !TipPromptPolicy.standard.isDue(
                    firstLaunch: start, now: start + 365 * 24 * 60 * 60, workoutCount: 100,
                    alreadyShown: true
                ),
                "once shown, never again"
            )
        },

        TestCase("an unrecorded first launch is never due") { t in
            t.expect(
                !TipPromptPolicy.standard.isDue(
                    firstLaunch: nil, now: .now, workoutCount: 100, alreadyShown: false
                ),
                "no first launch, no prompt"
            )
        },

        TestCase("a clock set backwards is not due") { t in
            let start = Date(timeIntervalSince1970: 1_000_000)
            t.expect(
                !TipPromptPolicy.standard.isDue(
                    firstLaunch: start, now: start - 30 * 24 * 60 * 60, workoutCount: 10,
                    alreadyShown: false
                ),
                "negative elapsed time"
            )
        },
    ]
)
