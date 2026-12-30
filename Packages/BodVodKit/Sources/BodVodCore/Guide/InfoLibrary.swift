import Foundation

// "What is this number?" — for every metric the app shows.
//
// In the core module, beside the constants it quotes, rather than in the UI: when a
// constant changes, the explanation of it is one import away, and the test runner can
// check the two still agree.
//
// The explanations are built from the engine's own constants and from the user's
// profile, not typed in as prose, so they cannot drift from what the code does. A
// help screen that says "halves every 36 hours" while the model uses 30 would be
// worse than no help screen: it would teach you to trust a number you cannot check.

/// Every metric or mechanism the app can explain.
public enum InfoTopic: String, CaseIterable, Identifiable, Hashable, Sendable {
    // Your plan
    case howPlansWork, focus, readiness, progression, deload, rest, sessionLength,
         trainingDays, schedule, whyThisExercise, warmUps, supersets
    // Recovery
    case muscleFatigue, systemicFatigue, jointStress, sessionRPE
    // Volume
    case effectiveSets, volumeLandmarks
    // Strength
    case rir, estimatedMax, plates, records, history, progress
    // Profile
    case goal, experience, aboutYou, bodyweight, equipment, exclusions, priorityMuscles
    // Privacy and data
    case backups, appLock

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .howPlansWork: "How today's plan is built"
        case .focus: "Focus"
        case .readiness: "How do you feel today?"
        case .progression: "Load up, add a rep, repeat"
        case .deload: "Deload"
        case .rest: "Rest times"
        case .warmUps: "Warm-up sets"
        case .supersets: "Supersets"
        case .sessionLength: "Session length"
        case .trainingDays: "Sessions per week"
        case .schedule: "Planning when you train"
        case .whyThisExercise: "Why this exercise"
        case .muscleFatigue: "Muscle fatigue and recovery"
        case .systemicFatigue: "Systemic fatigue"
        case .jointStress: "Joint stress"
        case .sessionRPE: "Session RPE and recovery scale"
        case .effectiveSets: "Effective sets"
        case .volumeLandmarks: "MEV, MAV and MRV"
        case .rir: "Reps in reserve (RIR)"
        case .estimatedMax: "Estimated 1RM"
        case .plates: "Plate loading"
        case .records: "Personal records"
        case .history: "Editing your history"
        case .progress: "Progress over time"
        case .goal: "Training goal"
        case .experience: "Experience level"
        case .aboutYou: "Age and gender"
        case .bodyweight: "Bodyweight"
        case .equipment: "Equipment"
        case .exclusions: "Injuries and exclusions"
        case .priorityMuscles: "Priority muscles"
        case .backups: "Backups and your recovery key"
        case .appLock: "App lock and data protection"
        }
    }

    public var symbolName: String {
        switch self {
        case .howPlansWork: "wand.and.stars"
        case .focus: "scope"
        case .readiness: "battery.50percent"
        case .progression: "arrow.up.right"
        case .deload: "arrow.down.circle"
        case .rest: "timer"
        case .warmUps: "flame"
        case .supersets: "link"
        case .sessionLength: "clock"
        case .trainingDays: "calendar"
        case .schedule: "calendar.badge.clock"
        case .whyThisExercise: "text.bubble"
        case .muscleFatigue: "waveform.path.ecg"
        case .systemicFatigue: "figure.walk"
        case .jointStress: "bandage"
        case .sessionRPE: "slider.horizontal.3"
        case .effectiveSets: "chart.bar"
        case .volumeLandmarks: "ruler"
        case .rir: "gauge"
        case .estimatedMax: "scalemass"
        case .plates: "circle.circle"
        case .records: "trophy"
        case .history: "clock.arrow.circlepath"
        case .progress: "chart.line.uptrend.xyaxis"
        case .goal: "target"
        case .experience: "chart.line.uptrend.xyaxis"
        case .aboutYou: "person"
        case .bodyweight: "figure.stand"
        case .equipment: "dumbbell"
        case .exclusions: "hand.raised"
        case .priorityMuscles: "star"
        case .backups: "key"
        case .appLock: "lock"
        }
    }

    /// The guide's sections. Every topic appears exactly once — a test holds it to that.
    public static let groups: [InfoGroup] = [
        InfoGroup(
            title: "Your plan",
            topics: [
                .howPlansWork, .focus, .readiness, .whyThisExercise, .progression,
                .deload, .rest, .warmUps, .supersets, .sessionLength, .trainingDays,
                .schedule,
            ]
        ),
        InfoGroup(
            title: "Recovery",
            topics: [.muscleFatigue, .systemicFatigue, .jointStress, .sessionRPE]
        ),
        InfoGroup(title: "Weekly volume", topics: [.effectiveSets, .volumeLandmarks]),
        InfoGroup(
            title: "Lifting",
            topics: [.rir, .estimatedMax, .plates, .records, .history, .progress]
        ),
        InfoGroup(
            title: "Your profile",
            topics: [
                .goal, .experience, .aboutYou, .bodyweight, .equipment, .exclusions,
                .priorityMuscles,
            ]
        ),
        InfoGroup(title: "Privacy and your data", topics: [.backups, .appLock]),
    ]
}

public struct InfoGroup: Identifiable, Sendable {
    public let title: String
    public let topics: [InfoTopic]
    public var id: String { title }
}

/// One labelled fact: a number, a rule, or a step.
public struct InfoFact: Identifiable, Hashable, Sendable {
    public let label: String
    public let value: String
    public var id: String { label + value }

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

public struct InfoSection: Identifiable, Sendable {
    public let heading: String
    public var body: String = ""
    public var facts: [InfoFact] = []
    public var id: String { heading }

    public init(heading: String, body: String = "", facts: [InfoFact] = []) {
        self.heading = heading
        self.body = body
        self.facts = facts
    }
}

public struct InfoContent: Sendable {
    public let summary: String
    public let sections: [InfoSection]
    public let related: [InfoTopic]

    public init(summary: String, sections: [InfoSection], related: [InfoTopic]) {
        self.summary = summary
        self.sections = sections
        self.related = related
    }

    /// Every piece of text in the explanation, for searching and for tests.
    public var allText: String {
        ([summary] + sections.flatMap { section in
            [section.heading, section.body] + section.facts.flatMap { [$0.label, $0.value] }
        }).joined(separator: "\n")
    }
}

// MARK: - The explanations

public enum InfoLibrary {
    private static func number(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)))
    }

    private static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    private static func hours(_ value: Double) -> String {
        "\(Int(value.rounded())) h"
    }

    private static func landmarks(_ muscle: Muscle, _ experience: ExperienceLevel) -> String {
        let l = VolumeLandmarks.landmarks(for: muscle, experience: experience)
        return "MEV \(number(l.mev, digits: 0)) · MAV \(number(l.mav, digits: 0)) · "
            + "MRV \(number(l.mrv, digits: 0)) sets a week"
    }

    /// The explanation for `topic`, using this user's own numbers where they differ
    /// between people — landmarks for their experience, half-lives at their recovery
    /// scale, the rep range and RIR for their goal.
    public static func content(
        for topic: InfoTopic, profile: UserProfile, recovery: RecoveryProfile
    ) -> InfoContent {
        let goal = profile.goal
        let experience = profile.experience

        switch topic {
        case .howPlansWork:
            return InfoContent(
                summary: "Each session is chosen fresh from an estimate of what has recovered, "
                    + "based on what you log, and what this week still needs, then fitted to your session length.",
                sections: [
                    InfoSection(
                        heading: "What each exercise is scored on",
                        body: "Every exercise you can do with your equipment gets a score "
                            + "made of six parts, weighted like this:",
                        facts: [
                            InfoFact(label: "Volume still owed this week",
                                     value: percent(CandidateScore.volumeDeficitWeight)),
                            InfoFact(label: "Freshness of its muscles and joints",
                                     value: percent(CandidateScore.freshnessWeight)),
                            InfoFact(label: "Push/pull balance and variety",
                                     value: percent(CandidateScore.patternBalanceWeight)),
                            InfoFact(label: "Fit with your goal",
                                     value: percent(CandidateScore.goalFitWeight)),
                            InfoFact(label: "How recently you did it",
                                     value: percent(CandidateScore.noveltyWeight)),
                            InfoFact(label: "Work done for the fatigue it costs",
                                     value: percent(CandidateScore.efficiencyWeight)),
                        ]
                    ),
                    InfoSection(
                        heading: "One pick at a time",
                        body: "The best-scoring exercise goes in, then everything is scored "
                            + "again as if you had already done it. That is what stops five "
                            + "exercises in a row for the same muscle: once a muscle's work is "
                            + "covered, other muscles move up. Repeating a movement pattern "
                            + "halves its score each time."
                    ),
                    InfoSection(
                        heading: "Your first few weeks",
                        body: "For your first \(WorkoutGenerator.settlingInWorkouts) workouts, "
                            + "a lift you have never done counts for less on recency, so plans "
                            + "come back more often to the lifts you have done — and can suggest "
                            + "a weight for them. It rises to count the same as a lift you did a "
                            + "week ago."
                    ),
                    InfoSection(
                        heading: "Spread across your week",
                        body: "Each muscle's weekly minimum is shared out over the "
                            + "\(profile.daysPerWeek) session"
                            + "\(profile.daysPerWeek == 1 ? "" : "s") a week you train, so "
                            + "once today has covered a muscle's share, other muscles move "
                            + "up. That way each muscle tends to come up two or three times a "
                            + "week rather than all in one go."
                    ),
                    InfoSection(
                        heading: "Fitted to your time",
                        body: "Picks stop when the session fills your "
                            + "\(profile.sessionMinutes) minutes, with between "
                            + "\(WorkoutGenerator.minimumExercises) and "
                            + "\(WorkoutGenerator.maximumExercises) exercises."
                    ),
                    InfoSection(
                        heading: "Rules, not scores",
                        body: "Equipment you do not have, exercises or muscles you have "
                            + "excluded, lifts more than one level beyond your experience, and "
                            + "a declared rest day are never weighed up — they are simply out."
                    ),
                    InfoSection(
                        heading: "What it cannot know",
                        body: "BodVod knows nothing about illness or medical history. "
                            + "Everything comes from what you log, the daily \"How do you "
                            + "feel?\" answer, and, only if you turn it on, sleep, heart "
                            + "readings and other workouts from Apple Health. It is not "
                            + "medical advice."
                    ),
                ],
                related: [
                    .focus, .whyThisExercise, .trainingDays, .readiness, .sessionLength,
                    .progression, .exclusions,
                ]
            )

        case .focus:
            return InfoContent(
                summary: "Narrows today's plan to a split or a body part. Auto leaves the "
                    + "choice to recovery and this week's volume.",
                sections: [
                    InfoSection(
                        heading: "What counts as in the focus",
                        body: "An exercise is included only when all of its main (primary) "
                            + "muscles belong to the focus. Bench press is Push and Chest; "
                            + "close-grip bench is Push, but not Chest or Arms; deadlifts go on "
                            + "Legs and rack pulls on Pull."
                    ),
                    InfoSection(
                        heading: "What still decides",
                        body: "Inside the focus, the usual scoring picks the exercises, and "
                            + "progression sets the weights."
                    ),
                    InfoSection(
                        heading: "Limits",
                        facts: [
                            InfoFact(
                                label: "Single area (Chest, Arms…)",
                                value: "at most \(Int(WorkoutGenerator.focusedSessionSetCap)) "
                                    + "direct sets per muscle in one session, so one muscle "
                                    + "does not take over"
                            ),
                            InfoFact(
                                label: "Full Body",
                                value: "always includes at least one upper-body and one "
                                    + "lower-body exercise"
                            ),
                        ]
                    ),
                    InfoSection(
                        heading: "The suggestion",
                        body: "On Auto, BodVod suggests a day that fits how often you train — "
                            + "Full Body at up to three sessions a week, Upper or Lower at "
                            + "four, Push, Pull, or Legs at five or more — picking whichever "
                            + "one's muscles are the most recovered and the furthest under this "
                            + "week's minimum. Tapping it is optional. It rotates naturally: "
                            + "yesterday's pull day leaves your back tired, so today it points "
                            + "elsewhere."
                    ),
                    InfoSection(
                        heading: "Not saved",
                        body: "The focus applies to today's plan and goes back to Auto when "
                            + "the app restarts."
                    ),
                ],
                related: [.howPlansWork, .trainingDays, .volumeLandmarks, .muscleFatigue]
            )

        case .readiness:
            let reports = (1...5).map { ReadinessReport(day: .now, feeling: $0) }
            return InfoContent(
                summary: "Your daily check-in takes priority over sleep and heart readings "
                    + "when BodVod adjusts your plan.",
                sections: [
                    InfoSection(
                        heading: "What each answer does",
                        facts: reports.reversed().map { report in
                            let fatigue = report.fatigueMultiplier == 1
                                ? "fatigue counted as logged"
                                : "fatigue counted ×\(number(report.fatigueMultiplier, digits: 2))"
                            let sets = report.workingSetReduction == 0
                                ? ""
                                : ", \(report.workingSetReduction) fewer working "
                                    + "set\(report.workingSetReduction == 1 ? "" : "s") per exercise"
                            let reserve = report.rirIncrease == 0
                                ? ""
                                : ", \(number(report.rirIncrease, digits: 0)) more rep in "
                                    + "reserve on every set"
                            return InfoFact(
                                label: report.displayName, value: fatigue + sets + reserve
                            )
                        }
                    ),
                    InfoSection(
                        heading: "Rest day",
                        body: "Marking a rest day means no workout is planned at all. "
                            + "Recovery keeps ticking over in the background."
                    ),
                    InfoSection(
                        heading: "If you skip a check-in",
                        body: "Manual sleep or Apple Health readings can suggest a lighter day. "
                            + "Without either, the plan uses your training history alone."
                    ),
                    InfoSection(
                        heading: "Why only one question",
                        body: "One quick question is easier to keep answering than a long form, "
                            + "and the plan only uses today's answer."
                    ),
                ],
                related: [.muscleFatigue, .systemicFatigue, .howPlansWork]
            )

        case .progression:
            let rate = percent(experience.progressionRate)
            return InfoContent(
                summary: "Double progression: reps climb through a range at the same weight, "
                    + "and reaching the top with reps to spare earns more weight.",
                sections: [
                    InfoSection(
                        heading: "The label on each exercise, in priority order",
                        facts: [
                            InfoFact(label: "Deload",
                                     value: "lighter and shorter; overrides everything below"),
                            InfoFact(label: "Back off",
                                     value: "you fell short of the rep range, so the weight "
                                        + "comes down"),
                            InfoFact(label: "Load up",
                                     value: "top of the range with at least your target RIR "
                                        + "left: weight up about \(rate), reps back to the bottom"),
                            InfoFact(label: "Repeat",
                                     value: "top of the range, but it was a grind: do it "
                                        + "again first"),
                            InfoFact(label: "Add a rep",
                                     value: "in the range and it felt easy: one more rep, "
                                        + "same weight"),
                            InfoFact(label: "First time",
                                     value: "no history for this lift, so the weight is "
                                        + "yours to choose — BodVod will not guess one"),
                        ]
                    ),
                    InfoSection(
                        heading: "Your weakest set decides",
                        body: "Finishing 12, 12 and 6 is not finishing the range. The lowest "
                            + "set is the one that counts, so the weight goes up once every "
                            + "set gets there."
                    ),
                    InfoSection(
                        heading: "Only weights you can load",
                        body: "Every weight is rounded to something your plates, dumbbells, or "
                            + "stack can make. If the next possible jump is bigger than you "
                            + "have earned, you get Add a rep instead; if nothing heavier "
                            + "exists, it says Equipment limit."
                    ),
                ],
                related: [.rir, .deload, .plates, .estimatedMax, .rest, .whyThisExercise]
            )

        case .deload:
            return InfoContent(
                summary: "The one rule that can say no. Every other rule points upward.",
                sections: [
                    InfoSection(
                        heading: "Two triggers",
                        facts: [
                            InfoFact(
                                label: "Systemic fatigue over "
                                    + percent(Deload.systemicFatigueThreshold),
                                value: "weights ×\(number(Deload.fatigueLoadMultiplier)), "
                                    + "sets ×\(number(Deload.fatigueVolumeMultiplier))"
                            ),
                            InfoFact(
                                label: "A main muscle past its MRV this week",
                                value: "weights ×\(number(Deload.volumeLoadMultiplier)), "
                                    + "sets ×\(number(Deload.volumeVolumeMultiplier))"
                            ),
                        ]
                    ),
                    InfoSection(
                        heading: "Why sets take the cut",
                        body: "The weight stays close to normal so the lifts still feel "
                            + "familiar, and the cut comes mostly from fewer sets."
                    ),
                    InfoSection(
                        heading: "Main muscles only",
                        body: "A bench press burying your front delts is not a reason to stop "
                            + "benching. It is a reason to skip the lateral raises."
                    ),
                ],
                related: [.systemicFatigue, .volumeLandmarks, .progression]
            )

        case .rest:
            return InfoContent(
                summary: "How long to rest between sets: set per exercise, then adjusted "
                    + "for your goal.",
                sections: [
                    InfoSection(
                        heading: "How it is set",
                        body: "Each exercise has a starting rest, longer for lifts that tax "
                            + "your whole body — heavy squats need more than curls. Your goal "
                            + "then stretches or shortens it."
                    ),
                    InfoSection(
                        heading: "Your goal",
                        facts: [
                            InfoFact(
                                label: goal.displayName,
                                value: "rest ×\(number(goal.restMultiplier, digits: 2))"
                            ),
                        ]
                    ),
                    InfoSection(
                        heading: "The timer",
                        body: "Starts when you tick off a set. If that set was closer to "
                            + "failure than your target — fewer reps in reserve — it runs "
                            + "\(percent(RestAdvice.extraPerRepUnderTarget)) longer per rep "
                            + "under, up to \(percent(RestAdvice.maximumExtra)) longer. It "
                            + "never runs shorter. It is a guide: start the next set when you "
                            + "are ready."
                    ),
                    InfoSection(
                        heading: "After a warm-up, and in a superset",
                        body: "A warm-up set gets \(WarmUp.restSeconds) seconds. Inside a "
                            + "superset there is no rest between the exercises — the timer "
                            + "starts once the round is done."
                    ),
                    InfoSection(
                        heading: "With the phone locked",
                        body: "A notification tells you when rest is up, if BodVod is not on "
                            + "screen. It is scheduled on the phone itself and can be switched "
                            + "off in Settings → During a workout."
                    ),
                ],
                related: [.rir, .sessionLength, .goal, .warmUps, .supersets]
            )

        case .warmUps:
            func percents(_ steps: [WarmUp.Step]) -> String {
                steps.map { "\(percent($0.fraction)) × \($0.reps)" }.joined(separator: ", ")
            }
            let units = profile.units
            return InfoContent(
                summary: "A few lighter sets that build up to a heavy lift, so the first "
                    + "hard set of the day is not also the first set.",
                sections: [
                    InfoSection(
                        heading: "The build-up",
                        facts: [
                            InfoFact(
                                label: "Barbell lifts",
                                value: "the empty bar × \(WarmUp.emptyBarReps), then "
                                    + percents(WarmUp.barbellSteps) + " of the working weight"
                            ),
                            InfoFact(
                                label: "Dumbbells and machines",
                                value: percents(WarmUp.shortSteps) + " of the working weight"
                            ),
                            InfoFact(label: "Rest after each", value: "\(WarmUp.restSeconds) s"),
                        ]
                    ),
                    InfoSection(
                        heading: "Which lifts get them",
                        body: "Compound lifts heavy enough that starting cold means starting at "
                            + "the hardest set: "
                            + Mass.formatted(WarmUp.barbellThresholdKg, in: units)
                            + " or more over the bar, "
                            + Mass.formatted(WarmUp.machineThresholdKg, in: units)
                            + " on a machine, "
                            + Mass.formatted(WarmUp.dumbbellThresholdKg, in: units)
                            + " per dumbbell. And only when nothing earlier in the session has "
                            + "worked its main muscles — after benching, an incline press is "
                            + "already warm."
                    ),
                    InfoSection(
                        heading: "What they count for",
                        body: "Nothing: warm-ups never count toward weekly volume, fatigue, or "
                            + "records, so they cannot make a week look bigger than it was. Every "
                            + "weight is one your plates or dumbbells can make. Switch them off in "
                            + "Settings → During a workout."
                    ),
                ],
                related: [.rest, .effectiveSets, .plates]
            )

        case .supersets:
            return InfoContent(
                summary: "Two or more exercises done back to back, resting after the round "
                    + "instead of after every set.",
                sections: [
                    InfoSection(
                        heading: "Making one",
                        body: "In a workout, open ⋯ on an exercise and choose Superset with the "
                            + "next exercise. Do it again to add a third. Take one out the same "
                            + "way."
                    ),
                    InfoSection(
                        heading: "How the timer follows it",
                        body: "Log a set and you are sent straight to the next exercise in the "
                            + "superset that is behind; when every exercise has done its set, "
                            + "the round is over and the rest starts. If one exercise has more "
                            + "sets than the others, it carries on with normal rests."
                    ),
                    InfoSection(
                        heading: "What it changes",
                        body: "Only the order and the rests. Every set counts toward volume, "
                            + "fatigue, and records exactly as it would on its own."
                    ),
                ],
                related: [.rest, .sessionLength]
            )

        case .sessionLength:
            return InfoContent(
                summary: "A real budget. The plan is sized to fit it instead of handing you "
                    + "90 minutes when you said 45.",
                sections: [
                    InfoSection(
                        heading: "What is counted",
                        facts: [
                            InfoFact(label: "Each rep",
                                     value: "\(number(TimeBudget.secondsPerRep, digits: 0)) s"),
                            InfoFact(label: "Rest",
                                     value: "between sets, not after the last one"),
                            InfoFact(label: "Setup",
                                     value: "a fixed allowance per exercise for loading and "
                                        + "warm-ups — longest for barbell lifts"),
                        ]
                    ),
                    InfoSection(
                        heading: "A little slack",
                        body: "The last exercise may run up to "
                            + "\(percent(WorkoutGenerator.budgetTolerance)) over, rather than "
                            + "dropping a whole exercise to save a minute."
                    ),
                    InfoSection(
                        heading: "Yours",
                        body: "\(profile.sessionMinutes) minutes. Change it in Settings → "
                            + "Training → Session length."
                    ),
                ],
                related: [.howPlansWork, .trainingDays, .rest]
            )

        case .trainingDays:
            let days = profile.daysPerWeek
            let spread = min(max(days, 1), WorkoutGenerator.maximumSpread)
            let suggested = WorkoutGenerator.suggestableFoci(daysPerWeek: days)
                .map(\.displayName)
                .joined(separator: ", ")
            func share(_ muscle: Muscle) -> String {
                let mev = VolumeLandmarks.landmarks(for: muscle, experience: experience).mev
                let sets = WorkoutGenerator.sessionShare(
                    deficit: mev, weeklyTarget: mev, daysPerWeek: days
                )
                return "about \(number(sets, digits: 0)) sets a session"
            }
            return InfoContent(
                summary: "How often you plan to train. It decides how each muscle's weekly "
                    + "minimum is shared out, and which split Auto suggests.",
                sections: [
                    InfoSection(
                        heading: "Spreading the week",
                        body: spread == 1
                            ? "At one session a week, each session covers the whole week's "
                                + "minimum."
                            : "At \(days) sessions a week, each muscle's weekly minimum is "
                                + "shared across \(spread) of them, so each session covers "
                                + "its share and then moves on to other muscles. If time is "
                                + "left once every share is covered, it goes back for more.",
                        facts: [
                            InfoFact(label: "Large muscles", value: share(.quads)),
                            InfoFact(label: "Medium muscles", value: share(.upperBack)),
                            InfoFact(label: "Small muscles", value: share(.biceps)),
                        ]
                    ),
                    InfoSection(
                        heading: "The suggested split",
                        facts: [
                            InfoFact(label: "1–3 a week", value: "Full Body"),
                            InfoFact(label: "4 a week", value: "Upper or Lower"),
                            InfoFact(label: "5 or more", value: "Push, Pull, or Legs"),
                            InfoFact(label: "Yours (\(days))", value: suggested),
                        ]
                    ),
                    InfoSection(
                        heading: "Change it",
                        body: "Settings → Training → Sessions per week. Picking the days you "
                            + "usually train in Today → Schedule sets it to match."
                    ),
                ],
                related: [.howPlansWork, .focus, .volumeLandmarks, .schedule]
            )

        case .schedule:
            let defaults = ScheduleReminderSettings()
            let morning = ReminderPlanner.morningAskTime.formatted()
            let evening = ReminderPlanner.eveningAskTime.formatted()
            let quiet = "\(ReminderPlanner.quietStart.formatted()) and "
                + "\(ReminderPlanner.quietEnd.formatted())"
            return InfoContent(
                summary: "The days and time you usually train, and any day that's different. "
                    + "BodVod can ask about each day and remind you before a session; each "
                    + "reminder is off until you turn it on.",
                sections: [
                    InfoSection(
                        heading: "The calendar",
                        body: "Days gone by show what you logged and your rest days. From today "
                            + "on, they show what's planned. A planned day that passes with "
                            + "nothing logged shows nothing: missed days aren't marked. The "
                            + "week at the top of Today shows the same marks, and tapping a "
                            + "day there from today on plans it."
                    ),
                    InfoSection(
                        heading: "The daily question",
                        body: "Yes keeps the plan, Not today leaves the day free, and Other "
                            + "time… opens BodVod to pick another. Not today isn't a rest day: "
                            + "only what you log and the check-in change your recovery. Being a "
                            + "morning or evening person only decides when you're asked; the "
                            + "plan is the same either way.",
                        facts: [
                            InfoFact(label: MorningOrEvening.morning.displayName,
                                     value: "asked the evening before, at \(evening)"),
                            InfoFact(label: "\(MorningOrEvening.evening.displayName) or "
                                        + MorningOrEvening.inBetween.displayName.lowercased(),
                                     value: "asked that morning, at \(morning)"),
                            InfoFact(label: "An early session",
                                     value: "asked the evening before when \(morning) is less "
                                        + "than \(ReminderPlanner.askMarginMinutes) minutes before "
                                        + "the session or its first reminder"),
                            InfoFact(label: "No usual week",
                                     value: "asked about every day you haven't ruled out"),
                        ]
                    ),
                    InfoSection(
                        heading: "Before a session",
                        body: "A meal a couple of hours before training is a common suggestion, "
                            + "not a rule, and the reminder is only a nudge. It isn't medical or "
                            + "nutrition advice: if you have diabetes, are pregnant, or follow a "
                            + "diet for health reasons, go with your doctor's or dietitian's "
                            + "advice. BodVod doesn't track what you eat.",
                        facts: [
                            InfoFact(label: "Meal reminder",
                                     value: ScheduleReminderSettings.leadText(defaults.mealLeadMinutes)
                                        + " before, suggesting a meal with some carbs and "
                                        + "protein; none when that falls between \(quiet)"),
                            InfoFact(label: "Starting soon",
                                     value: ScheduleReminderSettings.leadText(defaults.startLeadMinutes)
                                        + " before, however early"),
                            InfoFact(label: "Snooze",
                                     value: "\(ReminderPlanner.snoozeMinutes) minutes, while the "
                                        + "session is still ahead"),
                            InfoFact(label: "1 hour later",
                                     value: "moves that day's session, and its reminders with it"),
                        ]
                    ),
                    InfoSection(
                        heading: "What stops a reminder",
                        body: "Logging or starting a workout, a rest day in the check-in, or "
                            + "saying you're not training that day. Questions and meal reminders "
                            + "never come between \(quiet). If \(ReminderPlanner.unansweredLimit) "
                            + "questions in a row go unanswered, Today asks whether to keep them."
                    ),
                    InfoSection(
                        heading: "Two weeks at a time",
                        body: "Reminders are set up \(ReminderPlanner.windowDays) days ahead and "
                            + "topped up whenever you open BodVod, so they stop if you stop "
                            + "opening it."
                    ),
                    InfoSection(
                        heading: "On this phone",
                        body: "Your schedule is saved with your profile, so it's in the backups "
                            + "you make. Which reminders are on is this phone's own setting, and "
                            + "isn't. Reminders are scheduled on the phone, and nothing is sent "
                            + "anywhere."
                    ),
                    InfoSection(
                        heading: "Change it",
                        body: "Today → Schedule for the calendar and your usual week, and "
                            + "Settings → Reminders for the reminders."
                    ),
                ],
                related: [.trainingDays, .readiness, .sessionLength]
            )

        case .whyThisExercise:
            return InfoContent(
                summary: "The line under each exercise names what actually drove the pick, "
                    + "not everything it considered.",
                sections: [
                    InfoSection(
                        heading: "What the phrases mean",
                        facts: [
                            InfoFact(label: "“Quads 6 sets under the weekly minimum”",
                                     value: "this week still owes that muscle work"),
                            InfoFact(label: "“Chest 4 sets short of MAV (a priority)”",
                                     value: "past its minimum, a priority is worked up to MAV"),
                            InfoFact(label: "“92% recovered”",
                                     value: "the muscles it trains are fresh"),
                            InfoFact(label: "“only 40% recovered”",
                                     value: "picked anyway, because little else was fresher"),
                            InfoFact(label: "“you are short on pulling”",
                                     value: "your week leans towards pushing, or the reverse"),
                            InfoFact(label: "“not done in a fortnight”",
                                     value: "a lift you have not done for two weeks"),
                            InfoFact(label: "“never logged”",
                                     value: "your first time, so choose your own weight"),
                            InfoFact(label: "“Rounds out the session”",
                                     value: "nothing stood out; it fills the time well"),
                        ]
                    ),
                ],
                related: [.howPlansWork, .volumeLandmarks, .muscleFatigue]
            )

        case .muscleFatigue:
            return InfoContent(
                summary: "How tired each muscle is right now, worked out from the sets you "
                    + "have logged. 0% is fresh.",
                sections: [
                    InfoSection(
                        heading: "How it builds",
                        body: "Each set adds fatigue to the muscles it works, weighted by how "
                            + "close to failure it was (from your RIR) and how heavy it was "
                            + "(from the rep count). Muscles that only stabilise get tired too, "
                            + "even though they earn no volume. It levels off: about "
                            + "\(number(FatigueModel.saturationSets, digits: 0)) hard sets reads "
                            + "as roughly 63%, so one big session does not peg everything at 100%."
                    ),
                    InfoSection(
                        heading: "How it fades",
                        body: "Fatigue halves on a timer rather than vanishing after a fixed "
                            + "48 hours. At your recovery scale of "
                            + "\(number(recovery.scale, digits: 2)):",
                        facts: [
                            InfoFact(label: "Large (quads, glutes, hamstrings, lats, chest)",
                                     value: hours(recovery.halfLifeHours(for: .quads))),
                            InfoFact(label: "Medium (upper back, traps, front delts…)",
                                     value: hours(recovery.halfLifeHours(for: .upperBack))),
                            InfoFact(label: "Small (arms, side and rear delts, calves, abs…)",
                                     value: hours(recovery.halfLifeHours(for: .biceps))),
                        ]
                    ),
                    InfoSection(
                        heading: "How it is used",
                        body: "Freshness is \(percent(CandidateScore.freshnessWeight)) of each "
                            + "exercise's score, so tired muscles are steered away from rather "
                            + "than banned. Your \"How do you feel?\" answer scales it for the day."
                    ),
                    InfoSection(
                        heading: "Looking ahead",
                        body: "On the Body tab's Recovery view, +12h, +1d and so on show when a muscle "
                            + "comes back."
                    ),
                ],
                related: [.systemicFatigue, .jointStress, .sessionRPE, .readiness]
            )

        case .systemicFatigue:
            return InfoContent(
                summary: "Whole-body fatigue, separate from any one muscle — the kind a heavy "
                    + "day of squats and deadlifts can leave behind.",
                sections: [
                    InfoSection(
                        heading: "How it builds",
                        body: "Every set adds to it in proportion to how taxing the exercise is "
                            + "overall: heavy barbell lifts far more than machine or cable work."
                    ),
                    InfoSection(
                        heading: "How it fades",
                        body: "It halves every \(hours(recovery.systemicHalfLife)) at your "
                            + "recovery scale."
                    ),
                    InfoSection(
                        heading: "What it triggers",
                        body: "Above \(percent(Deload.systemicFatigueThreshold)), BodVod suggests "
                            + "easing off with a deload until it comes back down."
                    ),
                ],
                related: [.deload, .muscleFatigue, .sessionRPE]
            )

        case .jointStress:
            return InfoContent(
                summary: "Load on your shoulders, elbows, wrists, spine, hips, knees, and "
                    + "ankles — which you may not notice the way you notice sore muscles.",
                sections: [
                    InfoSection(
                        heading: "How it builds",
                        body: "Each movement stresses particular joints, scaled by how it is "
                            + "loaded: pressing loads shoulders and elbows, squatting loads "
                            + "knees and hips."
                    ),
                    InfoSection(
                        heading: "How it fades",
                        body: "Joints are estimated to recover more slowly than muscle: joint "
                            + "stress halves every \(hours(recovery.halfLifeHours(for: .shoulder))) "
                            + "at your recovery scale. It is the same for every joint, to keep "
                            + "the estimate simple."
                    ),
                    InfoSection(
                        heading: "How it is used",
                        body: "An exercise's freshness is marked down by its most stressed "
                            + "joint, so a shoulder that has been pressed for weeks steers you "
                            + "away from more pressing even when your chest feels fine."
                    ),
                ],
                related: [.muscleFatigue, .systemicFatigue]
            )

        case .sessionRPE:
            return InfoContent(
                summary: "One number after each workout — how hard it felt, 1 to 10 — that "
                    + "BodVod checks its recovery model against.",
                sections: [
                    InfoSection(
                        heading: "The recovery scale",
                        body: "Yours is \(number(recovery.scale, digits: 2)). Above 1.0 means "
                            + "you recover faster than the starting estimate, below 1.0 "
                            + "slower. It stretches or shrinks every recovery time in the app."
                    ),
                    InfoSection(
                        heading: "How it adjusts",
                        body: "BodVod predicts how hard each session should feel. If you keep "
                            + "rating sessions harder than predicted, you are recovering more "
                            + "slowly than it thinks. After at least "
                            + "\(RecoveryProfile.minimumRecalibrationSamples) rated sessions it "
                            + "suggests a new scale — the \"RPE suggests\" figure. It moves "
                            + "gradually and stays between 0.5 and 2.0, so one bad week does not "
                            + "throw it off."
                    ),
                    InfoSection(
                        heading: "Nothing changes on its own",
                        body: "Settings → Recovery → Apply the RPE-recalibrated value. Until "
                            + "then, the suggestion is only shown."
                    ),
                ],
                related: [.muscleFatigue, .systemicFatigue]
            )

        case .effectiveSets:
            return InfoContent(
                summary: "Weekly volume per muscle, counted in direct sets, the way most "
                    + "training guides count it.",
                sections: [
                    InfoSection(
                        heading: "How a set counts",
                        body: "A set gives its main muscles a full set and its helpers a "
                            + "fraction: a bench press counts 1.0 for chest and about 0.5 for "
                            + "triceps and front delts. Muscles that only stabilise — abs "
                            + "under a heavy squat — get tired but earn no volume."
                    ),
                    InfoSection(
                        heading: "Which week",
                        body: "The last 7 days, rolling, so there is no Monday reset. Only "
                            + "sets you have ticked off count."
                    ),
                ],
                related: [.volumeLandmarks, .muscleFatigue]
            )

        case .volumeLandmarks:
            return InfoContent(
                summary: "Three weekly set counts per muscle that tell BodVod when volume is "
                    + "too little, about right, or too much.",
                sections: [
                    InfoSection(
                        heading: "The three landmarks",
                        facts: [
                            InfoFact(label: "MEV — minimum effective volume",
                                     value: "below this, a muscle is probably getting "
                                        + "too little work"),
                            InfoFact(label: "MAV — maximum adaptive volume",
                                     value: "roughly where more sets start to add less"),
                            InfoFact(label: "MRV — maximum recoverable volume",
                                     value: "past this, the work may be more than you "
                                        + "can recover from"),
                        ]
                    ),
                    InfoSection(
                        heading: "Yours, as \(experience.displayName.lowercased())",
                        facts: [
                            InfoFact(label: "Large muscles", value: landmarks(.quads, experience)),
                            InfoFact(label: "Medium muscles",
                                     value: landmarks(.upperBack, experience)),
                            InfoFact(label: "Small muscles", value: landmarks(.biceps, experience)),
                        ]
                    ),
                    InfoSection(
                        heading: "What the colours mean",
                        facts: [
                            InfoFact(label: VolumeStatus.underMinimum.displayName,
                                     value: "below MEV — what the plan tries to fix first"),
                            InfoFact(label: VolumeStatus.productive.displayName,
                                     value: "between MEV and MAV"),
                            InfoFact(label: VolumeStatus.diminishing.displayName,
                                     value: "between MAV and MRV: more sets likely add less"),
                            InfoFact(label: VolumeStatus.overreaching.displayName,
                                     value: "past MRV: lifts where it is a main muscle deload"),
                        ]
                    ),
                    InfoSection(
                        heading: "Where the numbers come from",
                        body: "General starting points, scaled by experience and adjustable "
                            + "to you. They describe people in general, not you."
                    ),
                ],
                related: [.effectiveSets, .deload, .experience]
            )

        case .rir:
            return InfoContent(
                summary: "How many more reps you could have done. 0 means none — you were at "
                    + "your limit; 2 means two left in the tank.",
                sections: [
                    InfoSection(
                        heading: "Your target",
                        body: "For \(goal.displayName.lowercased()), about "
                            + "\(number(goal.targetRIR)) reps in reserve on each working set — "
                            + "one more on a day you said you felt rough or wrecked."
                    ),
                    InfoSection(
                        heading: "Why it is worth logging",
                        body: "It is what makes progression fair: 12 reps with 3 left earns "
                            + "more weight, 12 reps with nothing left means repeat it. It also "
                            + "tells the recovery model how hard the set really was."
                    ),
                    InfoSection(
                        heading: "If you do not log it",
                        body: "You are assumed to have hit your target: enough to earn weight "
                            + "at the top of the range, but not an early extra rep."
                    ),
                    InfoSection(
                        heading: "Rough is fine",
                        body: "An honest guess within a rep is plenty. Guessing low to look "
                            + "tough only makes the plan too easy."
                    ),
                ],
                related: [.progression, .muscleFatigue]
            )

        case .estimatedMax:
            return InfoContent(
                summary: "The most you could lift once, estimated from an ordinary set — "
                    + "shown as a range, because the formulas disagree.",
                sections: [
                    InfoSection(
                        heading: "How it is worked out",
                        body: "Three published formulas — Epley, Brzycki, and Lombardi — each "
                            + "estimate it from your weight and reps, counting the reps you left "
                            + "in reserve. BodVod shows their average and the spread between "
                            + "them."
                    ),
                    InfoSection(
                        heading: "How far to trust it",
                        body: "At low reps the formulas stay close together; at high reps "
                            + "they spread further apart. Heavier, lower-rep sets give the "
                            + "tightest estimate."
                    ),
                    InfoSection(
                        heading: "What it is used for",
                        body: "Reference and personal records. Your prescribed weights come "
                            + "from progression, not from this number."
                    ),
                ],
                related: [.records, .progression]
            )

        case .plates:
            return InfoContent(
                summary: "Every weight BodVod gives you is one you can actually load.",
                sections: [
                    InfoSection(
                        heading: "How",
                        body: "Weights are rounded to what your bar and plates, dumbbells, or "
                            + "cable stack can make, and the card shows what goes on each side "
                            + "of the bar."
                    ),
                    InfoSection(
                        heading: "When it cannot step up",
                        body: "If the smallest possible jump is bigger than you have earned, "
                            + "you get Add a rep instead. If nothing heavier exists, the label "
                            + "says Equipment limit."
                    ),
                ],
                related: [.progression, .equipment]
            )

        case .records:
            return InfoContent(
                summary: "Your all-time bests, worked out from your log rather than stored — "
                    + "so fixing a mis-logged set fixes the record too.",
                sections: [
                    InfoSection(
                        heading: "Four kinds",
                        facts: [
                            InfoFact(label: "Heaviest weight",
                                     value: "the most weight on any completed set"),
                            InfoFact(label: "Estimated 1RM",
                                     value: "the best estimated one-rep max"),
                            InfoFact(label: "Reps at a weight",
                                     value: "the most reps at each weight"),
                            InfoFact(label: "Set volume",
                                     value: "reps × weight in a single set"),
                        ]
                    ),
                    InfoSection(
                        heading: "Spotted as you go",
                        body: "Tick off a set that beats one, and it is flagged straight away."
                    ),
                    InfoSection(
                        heading: "Your first time",
                        body: "The first time you do a lift, its numbers become its bests — "
                            + "there is nothing yet to beat. They are listed with your records, "
                            + "but not flagged or celebrated as new ones: beat them next time."
                    ),
                ],
                related: [.estimatedMax, .history]
            )

        case .goal:
            let leaning = goal.compoundPreference >= 0.7
                ? "mostly multi-joint compound lifts"
                : goal.compoundPreference <= 0.4
                    ? "more isolation and machine work"
                    : "a mix of compound and isolation work"
            return InfoContent(
                summary: "Colours the plan rather than driving it: most of every decision "
                    + "still comes from your log.",
                sections: [
                    InfoSection(
                        heading: goal.displayName,
                        facts: [
                            InfoFact(label: "Rep range", value: goal.preferredRepRange.description),
                            InfoFact(label: "Target RIR", value: number(goal.targetRIR)),
                            InfoFact(label: "Rest",
                                     value: "×\(number(goal.restMultiplier, digits: 2))"),
                            InfoFact(label: "Leans towards", value: leaning),
                        ]
                    ),
                    InfoSection(
                        heading: "How much it matters",
                        body: "Goal fit is \(percent(CandidateScore.goalFitWeight)) of each "
                            + "exercise's score. An exercise's own rep range comes first, so you "
                            + "will not be handed 20-rep deadlifts."
                    ),
                ],
                related: [.rir, .rest, .howPlansWork]
            )

        case .experience:
            return InfoContent(
                summary: "Scales the weekly volume targets and how fast weights go up.",
                sections: [
                    InfoSection(
                        heading: experience.displayName,
                        facts: [
                            InfoFact(label: "Weekly volume",
                                     value: "×\(number(experience.volumeScale, digits: 2)) the "
                                        + "standard landmarks"),
                            InfoFact(label: "Weight increase when earned",
                                     value: percent(experience.progressionRate)),
                            InfoFact(label: "Exercises offered",
                                     value: "up to one skill level beyond yours, so there "
                                        + "is room to learn new lifts"),
                        ]
                    ),
                ],
                related: [.volumeLandmarks, .progression]
            )

        case .history:
            let rir = SetRecord.rirRange
            let rpe = WorkoutSession.sessionRPERange
            return InfoContent(
                summary: "Every workout you have logged, newest first — and any of it can be "
                    + "corrected: a wrong weight, a set that never happened, a workout logged "
                    + "by mistake.",
                sections: [
                    InfoSection(
                        heading: "Nothing downstream is stored",
                        body: "Records, recovery, weekly volume, and the next plan are worked "
                            + "out from the log every time. So fixing a mis-logged set fixes "
                            + "everything that came from it: a record it wrongly earned goes, "
                            + "and the next prescription stops building on it."
                    ),
                    InfoSection(
                        heading: "What you can change",
                        facts: [
                            InfoFact(
                                label: "A set",
                                value: "reps, weight, and reps in reserve from "
                                    + "\(number(rir.lowerBound, digits: 0)) to "
                                    + "\(number(rir.upperBound, digits: 0))"
                            ),
                            InfoFact(
                                label: "A set that never happened",
                                value: "remove it — an exercise goes with its last set"
                            ),
                            InfoFact(
                                label: "How hard it felt",
                                value: "the session RPE from \(number(rpe.lowerBound, digits: 0)) "
                                    + "to \(number(rpe.upperBound, digits: 0)), or no rating"
                            ),
                            InfoFact(label: "A whole workout", value: "delete it"),
                        ]
                    ),
                    InfoSection(
                        heading: "What is kept",
                        body: "Weights are stored in kilograms whatever units you display, so "
                            + "switching units never rewrites history. A workout with nothing "
                            + "left in it is deleted rather than kept empty, and a deleted "
                            + "workout only comes back from a backup that has it."
                    ),
                ],
                related: [.records, .sessionRPE, .progression, .backups]
            )

        case .bodyweight:
            let units = profile.units
            let range = UserProfile.bodyweightRangeKg
            // Round numbers in the unit being read, not 154.3 lb.
            let lighter = units == .metric ? 70 : Mass.kg(fromPounds: 155)
            let heavier = units == .metric ? 85 : Mass.kg(fromPounds: 185)
            return InfoContent(
                summary: "Used for lifts where you move your own body and can add weight "
                    + "to it — pull-ups, chin-ups, dips, weighted push-ups.",
                sections: [
                    InfoSection(
                        heading: "Why it matters",
                        body: "Eight pull-ups at \(Mass.formatted(lighter, in: units)) and eight "
                            + "at \(Mass.formatted(heavier, in: units)) are not the same work. "
                            + "For these lifts your bodyweight is added to whatever you log "
                            + "when your one-rep max is estimated, and so to your estimated-1RM "
                            + "record — progress can show even when the number on the "
                            + "belt stays the same. Without a bodyweight, these lifts get no "
                            + "strength estimate at all."
                    ),
                    InfoSection(
                        heading: "Yours",
                        facts: [
                            InfoFact(
                                label: "Bodyweight",
                                value: profile.bodyweightKg.map { Mass.formatted($0, in: units) }
                                    ?? "not set"
                            ),
                            InfoFact(
                                label: "Accepted",
                                value: "\(Mass.formatted(range.lowerBound, in: units)) to "
                                    + Mass.formatted(range.upperBound, in: units)
                            ),
                        ]
                    ),
                    InfoSection(
                        heading: "Each workout keeps its own",
                        body: "A workout records your bodyweight when it starts. Changing it "
                            + "here affects workouts from now on, so an old estimate is still "
                            + "worked out at what you weighed then. Workouts logged without "
                            + "one use the value here."
                    ),
                ],
                related: [.estimatedMax, .records]
            )

        case .equipment:
            let units = profile.units
            let gear = profile.equipment
            let catalog = ExerciseCatalog.bundled
            let dumbbells: String
            if !gear.available.contains(.dumbbell) {
                dumbbells = "none"
            } else if !gear.fixedDumbbellsKg.isEmpty {
                dumbbells = "\(gear.fixedDumbbellsKg.count) fixed pairs"
            } else {
                dumbbells = "\(Mass.formatted(gear.dumbbellIncrementKg, in: units)) steps up to "
                    + Mass.formatted(gear.dumbbellMaxKg, in: units)
            }
            return InfoContent(
                summary: "What you can train with. An exercise is offered only when you have "
                    + "everything it needs — a bench press needs a bar and a bench, not "
                    + "either one.",
                sections: [
                    InfoSection(
                        heading: "Quick setups",
                        facts: EquipmentPreset.allCases.map { preset in
                            InfoFact(
                                label: preset.displayName,
                                value: "\(preset.summary) — "
                                    + "\(catalog.exercises(availableWith: preset.equipment).count) "
                                    + "exercises"
                            )
                        }
                    ),
                    InfoSection(
                        heading: "Only weights you can make",
                        body: "Your equipment also decides which weights exist, and the plan "
                            + "only prescribes loads you can put together. When the smallest "
                            + "jump is bigger than you have earned it says “"
                            + ProgressionReason.incrementTooCoarse.displayName
                            + "”; at your heaviest dumbbell, “"
                            + ProgressionReason.atEquipmentCeiling.displayName + "”.",
                        facts: [
                            InfoFact(label: "Barbell", value: Mass.formatted(gear.barbellKg, in: units)),
                            InfoFact(
                                label: "Smallest barbell jump",
                                value: Mass.formatted(gear.smallestBarbellIncrementKg, in: units)
                            ),
                            InfoFact(label: "Dumbbells", value: dumbbells),
                            InfoFact(
                                label: "Cable and machine pins",
                                value: "\(Mass.formatted(gear.cableIncrementKg, in: units)) and "
                                    + Mass.formatted(gear.machineIncrementKg, in: units)
                            ),
                        ]
                    ),
                    InfoSection(
                        heading: "Changing it",
                        body: "Switching setups keeps your bar, plates, and dumbbell range, and "
                            + "puts standard plates and dumbbell steps back, in your units, if a "
                            + "bodyweight-only setup had cleared them. A routine that needs "
                            + "something you no longer have says so, and skips it."
                    ),
                ],
                related: [.plates, .exclusions, .howPlansWork]
            )

        case .exclusions:
            let muscles = profile.excludedMuscles.count
            let exercises = profile.excludedExerciseIDs.count
            return InfoContent(
                summary: "For injuries, and for exercises you will not do. Anything ruled out "
                    + "is never offered — not by the plan, not when you build your own "
                    + "workout, and not by a routine.",
                sections: [
                    InfoSection(
                        heading: "Ruling out a muscle",
                        body: "Removes every exercise that works it as a main or a helper "
                            + "muscle, so ruling out Front Delts removes every press, not only "
                            + "front raises. Muscles that only steady the body do not count. "
                            + "The muscle also leaves the weekly volume targets, so nothing "
                            + "asks you to train it."
                    ),
                    InfoSection(
                        heading: "Ruling out one exercise",
                        body: "Removes only that exercise. Use the ⋯ menu on it in today's "
                            + "plan, the button in its form guide, or Settings."
                    ),
                    InfoSection(
                        heading: "What stays",
                        body: "Your history is untouched: past sets still count toward records "
                            + "and recovery. Allow something again and it can be in the very "
                            + "next plan.",
                        facts: [
                            InfoFact(
                                label: "Ruled out now",
                                value: "\(muscles) muscle\(muscles == 1 ? "" : "s"), "
                                    + "\(exercises) exercise\(exercises == 1 ? "" : "s")"
                            ),
                        ]
                    ),
                ],
                related: [.equipment, .priorityMuscles, .howPlansWork]
            )

        case .priorityMuscles:
            let chosen = Muscle.displayOrdered.filter { profile.priorityMuscles.contains($0) }
            return InfoContent(
                summary: "Muscles you want more of — a lagging area. The plan gets each one to "
                    + "its weekly minimum first, then keeps adding work up to MAV, its upper "
                    + "target.",
                sections: [
                    InfoSection(
                        heading: "What it changes",
                        body: "A priority aims for MAV each week instead of stopping at its "
                            + "minimum. Under the minimum its shortfall is more urgent than an "
                            + "ordinary one; past it, it keeps a pull of its own:",
                        facts: [
                            InfoFact(
                                label: "Full urgency",
                                value: "at "
                                    + number(WorkoutGenerator.priorityDeficitSaturationSets, digits: 0)
                                    + " sets short, rather than "
                                    + number(WorkoutGenerator.deficitSaturationSets, digits: 0)
                            ),
                            InfoFact(
                                label: "In the score",
                                value: "×"
                                    + number(WorkoutGenerator.priorityDeficitMultiplier, digits: 1)
                                    + " the weight of an ordinary shortfall"
                            ),
                            InfoFact(
                                label: "Past the minimum",
                                value: "pulls like an ordinary muscle "
                                    + number(
                                        WorkoutGenerator.priorityTargetWeight
                                            * WorkoutGenerator.deficitSaturationSets,
                                        digits: 0
                                    )
                                    + " sets short — half that until the session has covered "
                                    + "its share of every minimum — easing off to nothing at MAV"
                            ),
                            InfoFact(
                                label: "The cost",
                                value: "some time from the other muscles, mostly ones close to "
                                    + "their minimum — what specialising in one means"
                            ),
                            InfoFact(
                                label: "Marked",
                                value: "with a star on the recovery grid and the volume list"
                            ),
                        ]
                    ),
                    InfoSection(
                        heading: "What it does not change",
                        body: "Recovery still decides the day: a tired priority waits. The extra "
                            + "is spread across the week's sessions like the rest, and it stops "
                            + "at MAV, so it does not push a muscle past that target. It "
                            + "changes which exercises are chosen, not how many sets each one "
                            + "gets."
                    ),
                    InfoSection(
                        heading: chosen.isEmpty ? "None chosen yet" : "Yours",
                        body: chosen.isEmpty
                            ? "Pick them in Settings. One or two is a good place to start: "
                                + "prioritise everything and nothing stands out."
                            : "",
                        facts: chosen.map { muscle in
                            InfoFact(label: muscle.displayName, value: landmarks(muscle, experience))
                        }
                    ),
                ],
                related: [.volumeLandmarks, .howPlansWork, .exclusions]
            )

        case .aboutYou:
            let band = profile.ageBand(on: Date())
            let gender = profile.gender
            return InfoContent(
                summary: "Both optional. Each makes a small adjustment to the plan; your log "
                    + "still decides most of it.",
                sections: [
                    InfoSection(
                        heading: "Age",
                        facts: [
                            InfoFact(label: "Under 18 and 65+",
                                     value: "keeps to lifts at your experience level"),
                            InfoFact(label: "50 and over",
                                     value: "leans a little toward lifts that are easier on "
                                        + "your joints"),
                            InfoFact(label: "18–49", value: "no change"),
                        ]
                    ),
                    InfoSection(
                        heading: "Gender",
                        facts: [
                            InfoFact(label: "Woman",
                                     value: "rest ×\(number(Gender.woman.restMultiplier, digits: 2))"),
                            InfoFact(label: "Anything else, or not saying", value: "no change"),
                        ]
                    ),
                    InfoSection(
                        heading: "Lifts you already do",
                        body: "Until you log them, plans lean toward these over lifts you "
                            + "have never done, whatever your experience level, and a working "
                            + "weight you gave is where a lift's first workout starts. After "
                            + "that, your log decides."
                    ),
                    InfoSection(
                        heading: "Yours",
                        facts: [
                            InfoFact(label: "Age", value: band?.displayName ?? "not set"),
                            InfoFact(label: "Gender", value: gender?.displayName ?? "not set"),
                            InfoFact(label: "Lifts you already do",
                                     value: profile.familiarExerciseIDs.isEmpty
                                        ? "none given"
                                        : "\(profile.familiarExerciseIDs.count)"),
                        ]
                    ),
                    InfoSection(
                        heading: "Where it goes",
                        body: "Nowhere. Like the rest of your profile, it stays on this phone "
                            + "and is only in a backup or export if you make one."
                    ),
                ],
                related: [.experience, .jointStress, .rest]
            )

        case .progress:
            return InfoContent(
                summary: "How training is going over weeks and months, worked out from your "
                    + "log each time — so a corrected set corrects these too.",
                sections: [
                    InfoSection(
                        heading: "Strength",
                        body: "Each line is one lift's best estimated one-rep max in each "
                            + "workout it was done in, worked out the way the plan's Est. 1RM "
                            + "is — with each workout's own bodyweight for bodyweight lifts. A "
                            + "lift needs \(Trends.minimumPoints) workouts in the period to get "
                            + "a line, and the ones you log most come first."
                    ),
                    InfoSection(
                        heading: "Each week",
                        body: "Effective sets across every muscle — the count weekly volume "
                            + "uses — for each calendar week, and how many workouts. Weeks "
                            + "without training stay in as gaps: they are part of the story."
                    ),
                    InfoSection(
                        heading: "Records and bodyweight",
                        facts: [
                            InfoFact(
                                label: "Records",
                                value: "all-time bests set in the period that still stand"
                            ),
                            InfoFact(
                                label: "Bodyweight",
                                value: "as each workout recorded it, the last of each day"
                            ),
                        ]
                    ),
                    InfoSection(
                        heading: "Sharing a workout",
                        body: "Saving a workout opens its summary, with the way to share "
                            + "it; any workout in History has Share too. Pick a look — Bold, "
                            + "Minimal, a see-through Sticker to lay over your own picture, "
                            + "or Photo, over one you take or choose — and send it as an image "
                            + "or as a short video where the numbers count up. You can also "
                            + "film a set or pick a clip and have your numbers put on top. "
                            + "Everything is made on the phone, goes only where you send it, "
                            + "and never shows your bodyweight."
                    ),
                ],
                related: [.estimatedMax, .effectiveSets, .records, .history]
            )

        case .backups:
            return InfoContent(
                summary: "Your history lives only on this phone. A backup is a file you make "
                    + "and keep; the recovery key is what opens it anywhere else.",
                sections: [
                    InfoSection(
                        heading: "Two kinds of export",
                        facts: [
                            InfoFact(label: "Export JSON",
                                     value: "readable in any text editor — and by anyone "
                                        + "who has the file"),
                            InfoFact(label: "Encrypted backup (.bodvod)",
                                     value: "sealed so only your recovery key opens it; the "
                                        + "one to keep in iCloud Drive or email to yourself"),
                        ]
                    ),
                    InfoSection(
                        heading: "The recovery key",
                        body: "55 characters in groups of five, shown in Settings → Your data → "
                            + "Show recovery key after Face ID. Write it on paper and keep it "
                            + "somewhere safe. It never leaves this phone on its own — not even "
                            + "in an iCloud backup of the phone."
                    ),
                    InfoSection(
                        heading: "Moving to a new phone",
                        facts: [
                            InfoFact(label: "1", value: "On the old phone, make an encrypted "
                                + "backup and save it where the new phone can reach it: iCloud "
                                + "Drive, Files, or AirDrop."),
                            InfoFact(label: "2", value: "On the new phone, open BodVod → "
                                + "Settings → Your data → Import, and pick the file."),
                            InfoFact(label: "3", value: "Enter the recovery key, then tap Open "
                                + "backup."),
                            InfoFact(label: "4", value: "Check what will be added, and tap "
                                + "Import. The new phone keeps the same recovery key."),
                        ]
                    ),
                    InfoSection(
                        heading: "Typing it in",
                        body: "Capitals, spaces, and hyphens do not matter; O reads as zero and "
                            + "I or L as one; a mistyped character is caught and flagged."
                    ),
                    InfoSection(
                        heading: "If you lose it",
                        body: "Nobody can open an encrypted backup without its recovery key — "
                            + "including you. Lose both the phone and the key, and those "
                            + "backups are gone for good. A plain JSON export is always "
                            + "there as a readable fallback."
                    ),
                ],
                related: [.appLock]
            )

        case .appLock:
            return InfoContent(
                summary: "Two separate protections: iOS encrypts your history whenever the "
                    + "phone is locked, and the optional app lock asks for Face ID when you "
                    + "open BodVod.",
                sections: [
                    InfoSection(
                        heading: "Always on",
                        body: "Your workout database is stored with iOS Data Protection, so iOS "
                            + "keeps it encrypted while the phone is locked."
                    ),
                    InfoSection(
                        heading: "The app lock (optional)",
                        body: "Settings → Privacy. Asks for Face ID, or your passcode, when you "
                            + "open BodVod — immediately, or after 1, 5, or 15 minutes away — "
                            + "and hides your log in the app switcher."
                    ),
                    InfoSection(
                        heading: "What it does not do",
                        body: "It encrypts nothing extra. It keeps someone with your unlocked "
                            + "phone out of your log."
                    ),
                ],
                related: [.backups]
            )
        }
    }
}

