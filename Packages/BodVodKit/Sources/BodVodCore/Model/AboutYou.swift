import Foundation

// What the first-launch questions ask about you: age, gender, what you trained in
// the days before you installed the app, and which lifts you already do.
//
// Age, gender and bodyweight are asked for before onboarding goes on; the rest is
// optional. Every answer stays on the phone. Each one nudges the plan a little
// rather than reshaping it: training mostly responds the same way whoever you are,
// so the log you build up still does most of the work.

/// Gender, as you choose to describe it. Leaving it unanswered and "Prefer not to
/// say" mean the same thing to the engine: no adjustment.
///
/// Raw values are stable identifiers written to disk and to exports.
public enum Gender: String, CaseIterable, Codable, Sendable, Hashable {
    case woman
    case man
    case nonBinary = "non_binary"
    case preferNotToSay = "prefer_not_to_say"

    public var displayName: String {
        switch self {
        case .woman: "Woman"
        case .man: "Man"
        case .nonBinary: "Non-binary"
        case .preferNotToSay: "Prefer not to say"
        }
    }

    /// Multiplier on rest between sets.
    ///
    /// Slightly shorter for women, who tend to recover a little faster between sets
    /// at the same relative effort. Small on purpose: the rest timer is a starting
    /// point you can always extend. Every other answer leaves rest alone.
    public var restMultiplier: Double {
        switch self {
        case .woman: 0.9
        case .man, .nonBinary, .preferNotToSay: 1.0
        }
    }
}

/// Age, in the broad bands the engine reasons about. Finer than this would pretend
/// to a precision nobody has.
public enum AgeBand: String, CaseIterable, Sendable, Hashable {
    /// Under 18.
    case under18
    /// 18 to 49: the population defaults, unchanged.
    case adult
    /// 50 to 64.
    case fiftyPlus
    /// 65 and over.
    case sixtyFivePlus

    public init(age: Int) {
        switch age {
        case ..<18: self = .under18
        case 18..<50: self = .adult
        case 50..<65: self = .fiftyPlus
        default: self = .sixtyFivePlus
        }
    }

    public var displayName: String {
        switch self {
        case .under18: "Under 18"
        case .adult: "18–49"
        case .fiftyPlus: "50–64"
        case .sixtyFivePlus: "65+"
        }
    }

    /// Whether the plan may reach one skill level past your experience.
    ///
    /// Reaching is how a lift is learned, and it stays on for most people. Under 18
    /// and from 65 it is off, so the plan keeps to lifts at your level. Raising your
    /// experience level in Settings opens the next level up.
    public var allowsSkillReach: Bool {
        switch self {
        case .adult, .fiftyPlus: true
        case .under18, .sixtyFivePlus: false
        }
    }

    /// How much more weight joint stress carries when picking exercises.
    ///
    /// Joints take longer to settle than muscles, so from 50 the plan leans a little
    /// toward lifts that are easier on them, and a joint that has been worked hard
    /// lately holds back more of the work that loads it.
    public var jointCare: Double {
        switch self {
        case .under18, .adult: 1.0
        case .fiftyPlus: 1.25
        case .sixtyFivePlus: 1.5
        }
    }
}

/// Body parts as a person would name them, for the "what did you train lately"
/// question. Each one stands for the muscles it covers.
public enum BodyPart: String, CaseIterable, Codable, Sendable, Hashable {
    case chest, back, shoulders, biceps, triceps, core, quads, glutesAndHamstrings, calves

    public var displayName: String {
        switch self {
        case .chest: "Chest"
        case .back: "Back"
        case .shoulders: "Shoulders"
        case .biceps: "Biceps"
        case .triceps: "Triceps"
        case .core: "Core"
        case .quads: "Quads"
        case .glutesAndHamstrings: "Glutes & hamstrings"
        case .calves: "Calves"
        }
    }

    public var muscles: Set<Muscle> {
        switch self {
        case .chest: [.upperChest, .chest]
        case .back: [.lats, .upperBack, .traps, .lowerBack]
        case .shoulders: [.frontDelts, .sideDelts, .rearDelts]
        case .biceps: [.biceps, .forearms]
        case .triceps: [.triceps]
        case .core: [.abs, .obliques]
        case .quads: [.quads]
        case .glutesAndHamstrings: [.glutes, .hamstrings]
        case .calves: [.calves]
        }
    }
}

/// Training done before BodVod had any log of it, as you remember it.
///
/// Without this a new install reads every muscle as fully rested, so the first plan
/// could ask for chest the day after a hard chest session elsewhere. It counts as a
/// typical session's work on those muscles, fading on the same timer as logged sets,
/// so within a week or so it no longer has any effect.
public struct RecentTraining: Codable, Sendable, Hashable {
    public var muscles: Set<Muscle>
    /// Roughly when. A guess is fine: the answer is a day range, not a time.
    public var trainedOn: Date

    /// Effective sets assumed per muscle: a typical session's work on a body part,
    /// at a moderate effort.
    public static let assumedSets: Double = 4

    public init(muscles: Set<Muscle>, trainedOn: Date) {
        self.muscles = muscles
        self.trainedOn = trainedOn
    }

    public init(parts: Set<BodyPart>, trainedOn: Date) {
        self.init(
            muscles: parts.reduce(into: Set<Muscle>()) { $0.formUnion($1.muscles) },
            trainedOn: trainedOn
        )
    }
}

/// "Roughly when", as the question offers it.
public enum RecentTrainingWhen: String, CaseIterable, Sendable, Hashable {
    case yesterday, twoOrThreeDaysAgo, earlierThisWeek

    public var displayName: String {
        switch self {
        case .yesterday: "Yesterday"
        case .twoOrThreeDaysAgo: "2–3 days ago"
        case .earlierThisWeek: "4–7 days ago"
        }
    }

    /// The middle of the range, so a guess is never far out either way.
    public func date(before now: Date) -> Date {
        let days: Double = switch self {
        case .yesterday: 1
        case .twoOrThreeDaysAgo: 2.5
        case .earlierThisWeek: 5.5
        }
        return now.addingTimeInterval(-days * 24 * 3600)
    }
}

/// Common lifts for the "which lifts do you already do" question, grouped the way
/// people tend to think of them. Ids from the bundled catalog.
///
/// A short list on purpose: enough to cover most routines at a glance, without
/// turning a first-launch question into a catalogue to read.
public enum FamiliarLifts {
    public struct Group: Sendable, Hashable {
        public let title: String
        public let exerciseIDs: [String]
    }

    public static let groups: [Group] = [
        Group(title: "Legs", exerciseIDs: [
            "barbell-back-squat", "goblet-squat", "leg-press", "romanian-deadlift",
            "conventional-deadlift", "trap-bar-deadlift", "bulgarian-split-squat",
            "barbell-hip-thrust", "leg-extension", "lying-leg-curl", "standing-calf-raise",
        ]),
        Group(title: "Push", exerciseIDs: [
            "barbell-bench-press", "dumbbell-bench-press", "push-up",
            "barbell-overhead-press", "dumbbell-shoulder-press", "chest-dip",
            "dumbbell-lateral-raise", "cable-triceps-pushdown",
        ]),
        Group(title: "Pull", exerciseIDs: [
            "pull-up", "lat-pulldown", "barbell-row", "dumbbell-row", "seated-cable-row",
            "face-pull", "dumbbell-curl",
        ]),
        Group(title: "Core", exerciseIDs: ["plank"]),
    ]

    /// Whether a lift's working weight is worth asking for: it has a real weight,
    /// and it is not a bodyweight lift where "the weight" could mean added or
    /// assisted.
    public static func takesStartingWeight(_ exercise: Exercise) -> Bool {
        exercise.loadStyle.tracksWeight && exercise.loadStyle != .bodyweightLoadable
    }

    /// Working weights the app accepts, in kilograms. Anything outside is a typo.
    public static let startingWeightRangeKg: ClosedRange<Double> = 1...500
}

extension UserProfile {
    /// Ages the app accepts. Anything outside it is a typo.
    public static let ageRange: ClosedRange<Int> = 13...100

    /// Your age on a date, from the birth year. Can be a year high before your
    /// birthday, which no band boundary is sensitive enough to notice.
    public func age(on date: Date) -> Int? {
        guard let birthYear else { return nil }
        let year = Calendar(identifier: .gregorian).component(.year, from: date)
        return year - birthYear
    }

    /// Your age band on a date, or `nil` when no age was given.
    public func ageBand(on date: Date) -> AgeBand? {
        age(on: date).map(AgeBand.init(age:))
    }

    /// Set or clear your age. Stored as a birth year so it stays right as years
    /// pass. A value outside ``ageRange`` is refused, returning `false`.
    @discardableResult
    public mutating func setAge(_ age: Int?, on date: Date) -> Bool {
        guard let age else {
            birthYear = nil
            return true
        }
        guard Self.ageRange.contains(age) else { return false }
        birthYear = Calendar(identifier: .gregorian).component(.year, from: date) - age
        return true
    }

    /// Joint-care weight for exercise selection: 1.0 with no age given.
    public func jointCare(on date: Date) -> Double {
        ageBand(on: date)?.jointCare ?? 1.0
    }

    /// Rest multiplier from your goal and, when given, your gender.
    public var restMultiplier: Double {
        goal.restMultiplier * (gender?.restMultiplier ?? 1.0)
    }
}

/// What the first-launch questions collected, as changes to a profile.
///
/// Every field starts as "not touched", and only touched ones are written. The
/// questions can appear before a saved profile has finished loading, so writing the
/// defaults they showed would quietly replace a goal or bodyweight you set long ago.
public struct OnboardingAnswers: Sendable, Hashable {
    /// Typed text. Empty clears the age; text that is not an age in
    /// ``UserProfile/ageRange`` leaves it as it was.
    public var age: String?
    public var gender: Gender?
    /// Typed text in ``units`` (or the profile's units). Same rules as ``age``.
    public var bodyweight: String?
    public var units: UnitSystem?
    public var goal: TrainingGoal?
    public var experience: ExperienceLevel?
    public var daysPerWeek: Int?
    /// Body parts trained recently. Empty leaves any earlier answer alone.
    public var recentParts: Set<BodyPart>
    public var recentWhen: RecentTrainingWhen
    /// Exercise ids of lifts you already do. Added to any earlier answer.
    public var familiarExercises: Set<String>
    /// Typed working weights by exercise id, in ``units`` (or the profile's units).
    /// Only lifts in ``familiarExercises`` are saved; blank or unreadable text is
    /// left out.
    public var startingWeights: [String: String]
    /// What you train with.
    public var equipment: EquipmentPreset?
    /// How long a workout should be, in minutes.
    public var sessionMinutes: Int?

    public init(
        age: String? = nil,
        gender: Gender? = nil,
        bodyweight: String? = nil,
        units: UnitSystem? = nil,
        goal: TrainingGoal? = nil,
        experience: ExperienceLevel? = nil,
        daysPerWeek: Int? = nil,
        recentParts: Set<BodyPart> = [],
        recentWhen: RecentTrainingWhen = .twoOrThreeDaysAgo,
        familiarExercises: Set<String> = [],
        startingWeights: [String: String] = [:],
        equipment: EquipmentPreset? = nil,
        sessionMinutes: Int? = nil
    ) {
        self.age = age
        self.gender = gender
        self.bodyweight = bodyweight
        self.units = units
        self.goal = goal
        self.experience = experience
        self.daysPerWeek = daysPerWeek
        self.recentParts = recentParts
        self.recentWhen = recentWhen
        self.familiarExercises = familiarExercises
        self.startingWeights = startingWeights
        self.equipment = equipment
        self.sessionMinutes = sessionMinutes
    }

    /// Workout lengths offered, in minutes. The same range as Today's control.
    public static let sessionMinutesRange: ClosedRange<Int> = 20...120

    /// Whether typed working-weight text would be accepted in `units`. Empty counts.
    public static func isValidStartingWeight(_ text: String, units: UnitSystem) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        guard let value = NumberEntry.decimal(trimmed) else { return false }
        return FamiliarLifts.startingWeightRangeKg.contains(Mass.canonical(value, from: units))
    }

    /// Whether typed age text would be accepted. Empty counts: it means "not saying".
    public static func isValidAge(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        return NumberEntry.whole(trimmed).map(UserProfile.ageRange.contains) ?? false
    }

    /// Whether typed bodyweight text would be accepted in `units`.
    public static func isValidBodyweight(_ text: String, units: UnitSystem) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        guard let value = NumberEntry.decimal(trimmed) else { return false }
        return UserProfile.bodyweightRangeKg.contains(Mass.canonical(value, from: units))
    }

    /// Whether age, gender and bodyweight are all answered, counting what `profile`
    /// already holds for any left untouched. Onboarding needs these three before it
    /// moves on. "Prefer not to say" is an answer.
    public func hasRequiredAnswers(given profile: UserProfile, on date: Date) -> Bool {
        let hasAge: Bool = if let age {
            !age.trimmingCharacters(in: .whitespaces).isEmpty && Self.isValidAge(age)
        } else {
            profile.age(on: date) != nil
        }
        let hasBodyweight: Bool = if let bodyweight {
            !bodyweight.trimmingCharacters(in: .whitespaces).isEmpty
                && Self.isValidBodyweight(bodyweight, units: units ?? profile.units)
        } else {
            profile.bodyweightKg != nil
        }
        return hasAge && hasBodyweight && (gender ?? profile.gender) != nil
    }

    /// `profile` with the touched answers written in.
    public func applied(to profile: UserProfile, on date: Date) -> UserProfile {
        var updated = profile
        if let units { updated.units = units }
        if let goal { updated.goal = goal }
        if let experience { updated.experience = experience }
        if let daysPerWeek { updated.daysPerWeek = min(max(daysPerWeek, 1), 7) }
        if let gender { updated.gender = gender }
        if let equipment { updated.setAvailableEquipment(equipment.equipment) }
        if let sessionMinutes {
            updated.sessionMinutes = min(
                max(sessionMinutes, Self.sessionMinutesRange.lowerBound),
                Self.sessionMinutesRange.upperBound
            )
        }

        if let age {
            let trimmed = age.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                updated.setAge(nil, on: date)
            } else if let years = NumberEntry.whole(trimmed) {
                updated.setAge(years, on: date)
            }
        }

        if let bodyweight {
            let trimmed = bodyweight.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                updated.setBodyweight(nil)
            } else if let value = NumberEntry.decimal(trimmed) {
                updated.recordBodyweight(Mass.canonical(value, from: updated.units), on: date)
            }
        }

        if !recentParts.isEmpty {
            updated.recentTraining = RecentTraining(
                parts: recentParts, trainedOn: recentWhen.date(before: date)
            )
        }
        updated.familiarExerciseIDs.formUnion(familiarExercises)
        for (id, text) in startingWeights where familiarExercises.contains(id) {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard let value = NumberEntry.decimal(trimmed) else { continue }
            let kg = Mass.canonical(value, from: updated.units)
            if FamiliarLifts.startingWeightRangeKg.contains(kg) {
                updated.startingWeightsKg[id] = kg
            }
        }
        return updated
    }
}
