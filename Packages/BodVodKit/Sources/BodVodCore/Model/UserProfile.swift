import Foundation

/// What you are training for. Sets rep ranges, rest, and how aggressively load
/// progresses.
public enum TrainingGoal: String, CaseIterable, Codable, Sendable {
    case strength
    case hypertrophy
    case endurance
    case fatLoss = "fat_loss"
    case generalFitness = "general_fitness"

    public var displayName: String {
        switch self {
        case .strength: "Strength"
        case .hypertrophy: "Muscle Growth"
        case .endurance: "Endurance"
        case .fatLoss: "Fat Loss"
        case .generalFitness: "General Fitness"
        }
    }

    /// Preferred rep range, intersected with each exercise's suitable range.
    public var preferredRepRange: RepRange {
        switch self {
        case .strength: RepRange(min: 3, max: 6)
        case .hypertrophy: RepRange(min: 6, max: 12)
        case .endurance: RepRange(min: 12, max: 20)
        // Moderate resistance-training ranges support muscle retention without
        // chasing fatigue with high-rep circuits.
        case .fatLoss: RepRange(min: 8, max: 12)
        case .generalFitness: RepRange(min: 8, max: 12)
        }
    }

    /// Reps to leave in reserve on working sets.
    ///
    /// Strength work stays further from failure so technique holds and fatigue
    /// stays manageable; hypertrophy work goes closer, since proximity to failure
    /// is a large part of the growth stimulus.
    public var targetRIR: Double {
        switch self {
        case .strength: 2.5
        case .hypertrophy: 1.5
        case .endurance: 2.0
        case .fatLoss: 2.0
        case .generalFitness: 2.0
        }
    }

    /// How much this goal favours heavy compound work over machine isolation, 0…1.
    ///
    /// The generator scores an exercise on how close its own character sits to this
    /// number, so a strength goal reaches for barbell compounds and an endurance goal
    /// tolerates cable work. Without it the goal had *no* influence on which exercises
    /// were chosen at all — only on reps, RIR, and rest — so a powerlifter and someone
    /// training for a marathon got the same exercise list.
    ///
    /// Not 1.0 even for strength: accessory and isolation work has a place in a
    /// strength program, and an axis that hard would refuse to ever prescribe a curl.
    public var compoundPreference: Double {
        switch self {
        case .strength: 0.85
        case .hypertrophy: 0.55
        // Higher-rep work on machines and cables is easier to take near failure
        // without technique becoming the limiter.
        case .endurance: 0.35
        // Favor efficient multi-joint lifts while retaining room for useful
        // accessories and the volume muscles need.
        case .fatLoss: 0.75
        case .generalFitness: 0.6
        }
    }

    /// Multiplier on default rest. Heavy strength work needs longer.
    public var restMultiplier: Double {
        switch self {
        case .strength: 1.3
        case .hypertrophy: 1.0
        case .endurance: 0.7
        case .fatLoss: 0.85
        case .generalFitness: 1.0
        }
    }
}

/// Training age, which drives volume tolerance and how fast load can climb.
public enum ExperienceLevel: String, CaseIterable, Codable, Sendable {
    /// Under roughly six months of consistent training.
    case beginner
    /// Six months to two years.
    case intermediate
    /// Multiple years of consistent, progressive training.
    case advanced

    public var displayName: String {
        switch self {
        case .beginner: "Beginner"
        case .intermediate: "Intermediate"
        case .advanced: "Advanced"
        }
    }

    public var rank: Int {
        switch self {
        case .beginner: 0
        case .intermediate: 1
        case .advanced: 2
        }
    }

    /// Scales the MEV/MAV/MRV volume landmarks.
    ///
    /// Beginners grow on notably less volume and tolerate less of it; advanced
    /// lifters need more to keep progressing. Applied multiplicatively in M2 so
    /// one table serves all three levels.
    public var volumeScale: Double {
        switch self {
        case .beginner: 0.7
        case .intermediate: 1.0
        case .advanced: 1.25
        }
    }

    /// Fraction of load to add when a progression is earned. A beginner can add
    /// 5% to a lift week over week; an advanced lifter adding 5% weekly would be
    /// squatting a car by Christmas.
    public var progressionRate: Double {
        switch self {
        case .beginner: 0.05
        case .intermediate: 0.025
        case .advanced: 0.0125
        }
    }
}

/// One denomination of plate you own.
///
/// A list rather than a `[Double: Int]` dictionary because dictionaries with
/// non-String keys encode to JSON as a flat alternating array, which is
/// unreadable in an export — and readable exports are a stated goal.
public struct PlateSpec: Codable, Sendable, Hashable, Comparable {
    public let weightKg: Double
    /// How many of this plate you have **per side** of the bar.
    public let countPerSide: Int

    public init(weightKg: Double, countPerSide: Int) {
        // Bounded, not merely floored. `PlateMath` multiplies weight by count while
        // computing its pruning ceiling, and an unbounded pair overflows `Int` and
        // traps. A hundred plates a side is already far past any real rack.
        self.weightKg = weightKg.isFinite && weightKg > 0 ? Swift.min(weightKg, 1000) : 0
        self.countPerSide = Swift.min(Swift.max(0, countPerSide), 100)
    }

    enum CodingKeys: String, CodingKey {
        case weightKg, countPerSide
    }

    /// Decodes through the memberwise initialiser so the bounds above apply to a
    /// stored or imported profile. The synthesized decoder skipped them, which made a
    /// crafted `plates` array a crash-on-launch.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            weightKg: try c.decode(Double.self, forKey: .weightKg),
            countPerSide: try c.decode(Int.self, forKey: .countPerSide)
        )
    }

    public static func < (lhs: PlateSpec, rhs: PlateSpec) -> Bool {
        lhs.weightKg < rhs.weightKg
    }
}

/// What gear you have and in what increments it can be loaded.
///
/// This exists so the app never prescribes a weight you cannot physically make.
/// "Add 2.5 kg" is useless advice if your smallest plate pair is 5 kg, and
/// "77.5 kg" is useless on a dumbbell rack that jumps in 2 kg steps.
public struct EquipmentProfile: Codable, Sendable, Hashable {
    public var available: Set<Equipment>

    /// Weight of your barbell. 20 kg is the standard men's Olympic bar; women's
    /// bars are 15 kg and many gym "fixed" bars are lighter.
    public var barbellKg: Double
    /// Weight of your EZ / curl bar.
    public var ezBarKg: Double
    /// Plates available per side.
    public var plates: [PlateSpec]

    /// Discrete dumbbell weights you have access to. When empty,
    /// ``dumbbellIncrementKg`` is used to model an adjustable set instead.
    public var fixedDumbbellsKg: [Double]
    public var dumbbellIncrementKg: Double
    public var dumbbellMaxKg: Double

    /// Pin increment on cable stacks and selectorised machines.
    public var cableIncrementKg: Double
    public var machineIncrementKg: Double

    public init(
        available: Set<Equipment> = Equipment.fullGym,
        barbellKg: Double = 20,
        ezBarKg: Double = 10,
        plates: [PlateSpec] = EquipmentProfile.standardMetricPlates,
        fixedDumbbellsKg: [Double] = [],
        dumbbellIncrementKg: Double = 2.5,
        dumbbellMaxKg: Double = 50,
        cableIncrementKg: Double = 5,
        machineIncrementKg: Double = 5
    ) {
        self.available = available
        self.barbellKg = barbellKg
        self.ezBarKg = ezBarKg
        self.plates = plates
        self.fixedDumbbellsKg = fixedDumbbellsKg
        self.dumbbellIncrementKg = dumbbellIncrementKg
        self.dumbbellMaxKg = dumbbellMaxKg
        self.cableIncrementKg = cableIncrementKg
        self.machineIncrementKg = machineIncrementKg
    }

    enum CodingKeys: String, CodingKey {
        case available, barbellKg, ezBarKg, plates
        case fixedDumbbellsKg, dumbbellIncrementKg, dumbbellMaxKg
        case cableIncrementKg, machineIncrementKg
    }

    /// Lenient, like the rest of the model.
    ///
    /// The synthesized decoder made **every** key mandatory, so a hand-edited export
    /// missing one equipment field failed the entire import — which contradicted the
    /// "every decoder is lenient" rule in `docs/DATA-FORMAT.md`. Absent fields now fall
    /// back to the defaults, so one missing key costs one field rather than your whole
    /// history.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = EquipmentProfile()
        self.init(
            available: try c.decodeIfPresent(Set<Equipment>.self, forKey: .available)
                ?? defaults.available,
            barbellKg: try c.decodeIfPresent(Double.self, forKey: .barbellKg)
                ?? defaults.barbellKg,
            ezBarKg: try c.decodeIfPresent(Double.self, forKey: .ezBarKg)
                ?? defaults.ezBarKg,
            plates: try c.decodeIfPresent([PlateSpec].self, forKey: .plates)
                ?? defaults.plates,
            fixedDumbbellsKg: try c.decodeIfPresent([Double].self, forKey: .fixedDumbbellsKg)
                ?? defaults.fixedDumbbellsKg,
            dumbbellIncrementKg: try c.decodeIfPresent(
                Double.self, forKey: .dumbbellIncrementKg) ?? defaults.dumbbellIncrementKg,
            dumbbellMaxKg: try c.decodeIfPresent(Double.self, forKey: .dumbbellMaxKg)
                ?? defaults.dumbbellMaxKg,
            cableIncrementKg: try c.decodeIfPresent(Double.self, forKey: .cableIncrementKg)
                ?? defaults.cableIncrementKg,
            machineIncrementKg: try c.decodeIfPresent(Double.self, forKey: .machineIncrementKg)
                ?? defaults.machineIncrementKg
        )
    }

    /// A typical metric commercial-gym plate set.
    public static let standardMetricPlates: [PlateSpec] = [
        PlateSpec(weightKg: 25, countPerSide: 4),
        PlateSpec(weightKg: 20, countPerSide: 2),
        PlateSpec(weightKg: 15, countPerSide: 1),
        PlateSpec(weightKg: 10, countPerSide: 2),
        PlateSpec(weightKg: 5, countPerSide: 2),
        PlateSpec(weightKg: 2.5, countPerSide: 2),
        PlateSpec(weightKg: 1.25, countPerSide: 2),
    ]

    /// A typical imperial plate set, expressed in kilograms since kilograms are
    /// canonical throughout.
    public static let standardImperialPlates: [PlateSpec] = [
        PlateSpec(weightKg: Mass.kg(fromPounds: 45), countPerSide: 4),
        PlateSpec(weightKg: Mass.kg(fromPounds: 35), countPerSide: 1),
        PlateSpec(weightKg: Mass.kg(fromPounds: 25), countPerSide: 2),
        PlateSpec(weightKg: Mass.kg(fromPounds: 10), countPerSide: 2),
        PlateSpec(weightKg: Mass.kg(fromPounds: 5), countPerSide: 2),
        PlateSpec(weightKg: Mass.kg(fromPounds: 2.5), countPerSide: 2),
    ]

    /// Smallest total weight change achievable on a barbell — twice the lightest
    /// plate, since plates go on in pairs.
    public var smallestBarbellIncrementKg: Double {
        guard let lightest = plates.filter({ $0.countPerSide > 0 }).map(\.weightKg).min() else {
            return 2.5
        }
        return lightest * 2
    }

    /// Smallest achievable change for a given load style.
    public func smallestIncrementKg(for style: LoadStyle) -> Double {
        switch style {
        case .barbell, .plateLoaded:
            smallestBarbellIncrementKg
        case .dumbbellPair, .dumbbellSingle:
            fixedDumbbellsKg.isEmpty
                ? dumbbellIncrementKg
                : smallestGap(in: fixedDumbbellsKg) ?? dumbbellIncrementKg
        case .cable:
            cableIncrementKg
        case .machineStack:
            machineIncrementKg
        case .bodyweightLoadable:
            smallestBarbellIncrementKg / 2 // a single plate on a dip belt
        case .bodyweight, .band, .timeOrDistance:
            0
        }
    }

    private func smallestGap(in weights: [Double]) -> Double? {
        let sorted = weights.sorted()
        guard sorted.count > 1 else { return nil }
        return zip(sorted, sorted.dropFirst()).map { $1 - $0 }.min()
    }

    /// A bodyweight-only setup.
    public static let bodyweightOnly = EquipmentProfile(
        available: Equipment.bodyweightOnly,
        plates: [],
        dumbbellIncrementKg: 0,
        dumbbellMaxKg: 0
    )
}

/// Everything the engine needs to know about you.
public struct UserProfile: Codable, Sendable, Hashable {
    public var goal: TrainingGoal
    public var experience: ExperienceLevel
    public var units: UnitSystem
    public var equipment: EquipmentProfile

    /// What Apple Health said when it was last read, when you turned that on.
    ///
    /// In memory only: it is not in ``CodingKeys``, so it is never written to disk or
    /// into an export, and it is read from Health afresh each time the app opens.
    public var health: HealthSnapshot? = nil

    /// Target session length in minutes. The generator treats this as a real
    /// budget and will not hand you a 90-minute workout when you said 45.
    public var sessionMinutes: Int
    /// Sessions per week you intend to train. Sets how weekly volume is spread.
    public var daysPerWeek: Int

    public var bodyweightKg: Double?

    /// Exercises never to suggest. Populated by "don't show me this again", which
    /// matters more than it sounds: one exercise that hurts your shoulder is
    /// enough to make a generated program unusable.
    public var excludedExerciseIDs: Set<String>
    /// Muscles to avoid loading entirely, for injuries.
    public var excludedMuscles: Set<Muscle>
    /// Muscles to bias volume toward — lagging areas you want prioritised.
    public var priorityMuscles: Set<Muscle>

    /// Per-user scaling of recovery speed, applied to every muscle's half-life.
    ///
    /// Above 1.0 means you recover faster than the population default. Exposed
    /// because between-individual variation in recovery is large, and because the
    /// alternative — pretending one table fits everyone — is what makes recovery
    /// features feel wrong to so many people. Recalibrated from your session-RPE
    /// reports in M2.
    public var recoveryScale: Double

    /// Recent daily self-reports, newest first, bounded to
    /// ``ReadinessReport/retentionDays``.
    ///
    /// Kept on the profile rather than given its own store table: they are tiny, they
    /// are written whenever settings are, and a separate table would mean a protocol
    /// change and a migration for a handful of integers.
    public var readinessReports: [ReadinessReport]

    /// User-entered habits, notes and manual sleep, newest day first.
    public var lifestyleEntries: [LifestyleEntry]

    /// Whether heavy lifts start with warm-up sets. On by default: see ``WarmUp`` for
    /// which lifts get them and why.
    public var warmUpSets: Bool

    /// Year of birth, from the age you gave. Optional; see ``AgeBand`` for what it
    /// changes.
    public var birthYear: Int?
    /// Optional; see ``Gender`` for what it changes.
    public var gender: Gender?
    /// What you trained just before installing, if you said. See ``RecentTraining``.
    public var recentTraining: RecentTraining?
    /// Lifts you said you already do, by exercise id.
    ///
    /// Until you have logged them, plans lean toward these over lifts you have never
    /// done, and they are allowed whatever your experience level, since you already
    /// know them. Once logged, your history takes over.
    public var familiarExerciseIDs: Set<String>
    /// Working weights you said you use, by exercise id, in kilograms.
    ///
    /// Used only for a lift's first prescription, so it starts from your number
    /// rather than a blank. Once you log the lift, your log takes over.
    public var startingWeightsKg: [String: Double]
    /// Your own notes on exercises, by exercise id: a seat height, a grip, a cue
    /// that works for you. Shown on the exercise in every workout. See
    /// ``setNote(_:for:)``.
    public var exerciseNotes: [String: String]
    /// Your bodyweight over time, one entry a day, oldest first. See
    /// ``recordBodyweight(_:on:)``.
    public var bodyweightLog: [BodyweightEntry]
    /// The place you picked for where you train, when you picked one. Kept because two
    /// places can have the same equipment (the beach and bodyweight only); see
    /// ``usualPlace``, which is what to read.
    public var trainingPlace: EquipmentPreset?
    /// When you plan to train, once you have said: your usual days and time, and the
    /// days that differ. See ``TrainingSchedule``.
    public var schedule: TrainingSchedule?

    public init(
        goal: TrainingGoal = .hypertrophy,
        experience: ExperienceLevel = .intermediate,
        units: UnitSystem = .metric,
        equipment: EquipmentProfile = EquipmentProfile(),
        sessionMinutes: Int = 60,
        daysPerWeek: Int = 4,
        bodyweightKg: Double? = nil,
        excludedExerciseIDs: Set<String> = [],
        excludedMuscles: Set<Muscle> = [],
        priorityMuscles: Set<Muscle> = [],
        recoveryScale: Double = 1.0,
        readinessReports: [ReadinessReport] = [],
        lifestyleEntries: [LifestyleEntry] = [],
        warmUpSets: Bool = true,
        birthYear: Int? = nil,
        gender: Gender? = nil,
        recentTraining: RecentTraining? = nil,
        familiarExerciseIDs: Set<String> = [],
        startingWeightsKg: [String: Double] = [:],
        exerciseNotes: [String: String] = [:],
        bodyweightLog: [BodyweightEntry] = [],
        trainingPlace: EquipmentPreset? = nil,
        schedule: TrainingSchedule? = nil
    ) {
        self.goal = goal
        self.experience = experience
        self.units = units
        self.equipment = equipment
        self.sessionMinutes = max(10, sessionMinutes)
        self.daysPerWeek = min(max(1, daysPerWeek), 7)
        self.bodyweightKg = bodyweightKg
        self.excludedExerciseIDs = excludedExerciseIDs
        self.excludedMuscles = excludedMuscles
        self.priorityMuscles = priorityMuscles
        self.recoveryScale = min(max(recoveryScale, 0.5), 2.0)
        self.readinessReports = Array(
            readinessReports.sorted { $0.day > $1.day }.prefix(ReadinessReport.retentionDays)
        )
        self.lifestyleEntries = lifestyleEntries.normalizedJournal()
        self.warmUpSets = warmUpSets
        self.birthYear = birthYear
        self.gender = gender
        self.recentTraining = recentTraining
        self.familiarExerciseIDs = familiarExerciseIDs
        self.startingWeightsKg = startingWeightsKg
        self.exerciseNotes = exerciseNotes
        self.bodyweightLog = bodyweightLog
        self.trainingPlace = trainingPlace
        self.schedule = schedule
    }
}

extension UserProfile {
    enum CodingKeys: String, CodingKey {
        case goal, experience, units, equipment, sessionMinutes, daysPerWeek, bodyweightKg
        case excludedExerciseIDs, excludedMuscles, priorityMuscles, recoveryScale
        case readinessReports, lifestyleEntries, warmUpSets
        case birthYear, gender, recentTraining, familiarExerciseIDs, startingWeightsKg
        case exerciseNotes, bodyweightLog, trainingPlace, schedule
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = UserProfile()
        goal = try c.decodeIfPresent(TrainingGoal.self, forKey: .goal) ?? defaults.goal
        experience = try c.decodeIfPresent(ExperienceLevel.self, forKey: .experience)
            ?? defaults.experience
        units = try c.decodeIfPresent(UnitSystem.self, forKey: .units) ?? defaults.units
        equipment = try c.decodeIfPresent(EquipmentProfile.self, forKey: .equipment)
            ?? defaults.equipment
        sessionMinutes = try c.decodeIfPresent(Int.self, forKey: .sessionMinutes)
            ?? defaults.sessionMinutes
        daysPerWeek = try c.decodeIfPresent(Int.self, forKey: .daysPerWeek) ?? defaults.daysPerWeek
        bodyweightKg = try c.decodeIfPresent(Double.self, forKey: .bodyweightKg)
        excludedExerciseIDs = try c.decodeIfPresent(
            Set<String>.self, forKey: .excludedExerciseIDs) ?? []
        excludedMuscles = try c.decodeIfPresent(Set<Muscle>.self, forKey: .excludedMuscles) ?? []
        priorityMuscles = try c.decodeIfPresent(Set<Muscle>.self, forKey: .priorityMuscles) ?? []
        recoveryScale = try c.decodeIfPresent(Double.self, forKey: .recoveryScale) ?? 1.0
        readinessReports = try c.decodeIfPresent(
            [ReadinessReport].self, forKey: .readinessReports) ?? []
        lifestyleEntries = try c.decodeIfPresent(
            [LifestyleEntry].self, forKey: .lifestyleEntries)?.normalizedJournal() ?? []
        // Absent in anything saved before warm-ups existed; those get the default.
        warmUpSets = try c.decodeIfPresent(Bool.self, forKey: .warmUpSets) ?? true
        // Absent in anything saved before the first-launch questions existed. An
        // unknown gender from a newer version reads as unanswered rather than failing
        // the whole profile.
        birthYear = try c.decodeIfPresent(Int.self, forKey: .birthYear)
        gender = try? c.decodeIfPresent(Gender.self, forKey: .gender)
        recentTraining = try? c.decodeIfPresent(RecentTraining.self, forKey: .recentTraining)
        familiarExerciseIDs = (try? c.decodeIfPresent(
            Set<String>.self, forKey: .familiarExerciseIDs)) ?? []
        startingWeightsKg = (try? c.decodeIfPresent(
            [String: Double].self, forKey: .startingWeightsKg)) ?? [:]
        exerciseNotes = (try? c.decodeIfPresent(
            [String: String].self, forKey: .exerciseNotes)) ?? [:]
        bodyweightLog = (try? c.decodeIfPresent(
            [BodyweightEntry].self, forKey: .bodyweightLog)) ?? []
        trainingPlace = try? c.decodeIfPresent(EquipmentPreset.self, forKey: .trainingPlace)
        // Absent in anything saved before the schedule existed.
        schedule = try? c.decodeIfPresent(TrainingSchedule.self, forKey: .schedule)
    }

    /// Rep range to actually prescribe for an exercise: the user's goal range
    /// clamped into the range where the exercise works.
    ///
    /// This is why an endurance-goal user gets 12–20 rep cable flyes but still
    /// gets 6–8 rep deadlifts, instead of being handed a set of 20 deadlifts.
    public func repRange(for exercise: Exercise) -> RepRange {
        let goalRange = goal.preferredRepRange
        let exerciseRange = exercise.suitableRepRange
        let low = max(goalRange.min, exerciseRange.min)
        let high = min(goalRange.max, exerciseRange.max)
        // No overlap: the exercise's own range wins, since it reflects a physical
        // constraint rather than a preference.
        guard low <= high else { return exerciseRange }
        return RepRange(min: low, max: high)
    }

    /// Today's self-report, if one was filed.
    public func readiness(on date: Date) -> ReadinessReport? {
        readinessReports.report(on: date)
    }

    /// Fatigue multiplier for a given day. 1.0 when nothing was reported — an absent
    /// report means "no information", not "I feel terrible".
    ///
    /// Manual sleep and same-day Apple Health readings contribute at half
    /// strength until you check in.
    public func fatigueMultiplier(on date: Date) -> Double {
        readiness(on: date)?.fatigueMultiplier
            ?? healthReadiness(on: date)?.fatigueMultiplier
            ?? 1.0
    }

    /// Workouts from other apps and devices that BodVod did not log, plus yesterday's
    /// walking beyond your usual, for the recovery model. Empty unless Apple Health
    /// is in use.
    public func outsideWorkouts(given sessions: [WorkoutSession]) -> [OutsideWorkout] {
        guard let health else { return [] }
        return health.unlogged(given: sessions) + [health.extraWalking].compactMap { $0 }
    }

    /// Whether the user has declared this a rest day.
    public func isRestDay(_ date: Date) -> Bool {
        readiness(on: date)?.isRestDay ?? false
    }

    /// Whether an exercise is allowed for this user, accounting for equipment,
    /// explicit exclusions, injuries, and technical skill.
    public func permits(_ exercise: Exercise) -> Bool {
        permits(exercise, on: Date())
    }

    /// ``permits(_:)`` on a given day, which matters only for the age rules.
    public func permits(_ exercise: Exercise, on date: Date) -> Bool {
        if excludedExerciseIDs.contains(exercise.id) { return false }
        if !exercise.isAvailable(with: equipment.available) { return false }
        if exercise.trainedMuscles.contains(where: excludedMuscles.contains) { return false }
        // A lift you said you already do needs no skill check: you know it.
        if familiarExerciseIDs.contains(exercise.id) { return true }
        // Allow one level of reach beyond current experience — that is how you
        // learn a lift — but not two. Not at all for some ages: see
        // `AgeBand.allowsSkillReach`.
        let reach = ageBand(on: date)?.allowsSkillReach == false ? 0 : 1
        if exercise.skill.rank > experience.rank + reach { return false }
        return true
    }
}
