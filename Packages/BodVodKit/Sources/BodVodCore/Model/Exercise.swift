import Foundation

// MARK: - Muscle involvement

/// What part a muscle plays in an exercise.
public enum MuscleRole: String, CaseIterable, Codable, Sendable, Hashable {
    /// The muscle the exercise exists to train.
    case primary
    /// Meaningfully loaded and contributing to growth, but not the target.
    case secondary
    /// Working isometrically to hold position. Counts toward fatigue, but not
    /// toward growth volume — bracing your abs during a squat is not ab training.
    case stabiliser
}

/// How much a single set of an exercise counts toward one muscle's volume.
///
/// `fraction` is *effective set credit*: a set of barbell bench press is 1.0 sets
/// for the chest, roughly 0.5 for the front delts, and 0.4 for the triceps. This
/// follows the common convention of counting direct work fully and indirect work
/// at a partial rate, and it is what lets weekly volume be compared against the
/// MEV/MAV/MRV landmarks in the literature — those numbers are quoted in
/// *direct* sets, so counting a bench press as a full set of triceps work would
/// systematically overstate arm volume.
public struct MuscleContribution: Codable, Sendable, Hashable {
    public let muscle: Muscle
    /// Effective set credit, 0...1.
    public let fraction: Double
    public let role: MuscleRole

    public init(muscle: Muscle, fraction: Double, role: MuscleRole) {
        self.muscle = muscle
        self.fraction = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        self.role = role
    }

    enum CodingKeys: String, CodingKey {
        case muscle, fraction, role
    }

    /// Decodes *through* the memberwise initialiser, so the clamp above actually
    /// applies to stored and imported data.
    ///
    /// The synthesized decoder assigns the stored properties directly and skips it
    /// entirely — which meant a `fraction` of `1e6` decoded happily and multiplied one
    /// muscle's volume and fatigue credit by a million. Silent corruption, no crash,
    /// and far harder to notice than a trap. Validation that only runs when Swift code
    /// constructs the value is validation that never runs on the path that matters.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            muscle: try c.decode(Muscle.self, forKey: .muscle),
            fraction: try c.decode(Double.self, forKey: .fraction),
            role: try c.decode(MuscleRole.self, forKey: .role)
        )
    }
}

/// Joints that accumulate wear independently of muscle fatigue.
///
/// Tracked separately because connective tissue recovers on a different, slower
/// timescale than muscle does. This is the mechanism behind the classic pattern
/// where your chest feels fine but your shoulders ache after weeks of heavy
/// pressing — per-muscle fatigue alone cannot see it, which is why Fitbod's model
/// will happily keep prescribing pressing straight into a shoulder problem.
/// `CodingKeyRepresentable` so that `[Joint: Double]` encodes as a readable JSON
/// object. Without it, Swift encodes non-String-keyed dictionaries as a flat
/// alternating array — valid, but unreadable in an export you are meant to be
/// able to open and understand.
public enum Joint: String, CaseIterable, Codable, Sendable, Hashable, CodingKeyRepresentable {
    case shoulder, elbow, wrist, spine, hip, knee, ankle

    public var displayName: String {
        switch self {
        case .shoulder: "Shoulder"
        case .elbow: "Elbow"
        case .wrist: "Wrist"
        case .spine: "Spine"
        case .hip: "Hip"
        case .knee: "Knee"
        case .ankle: "Ankle"
        }
    }
}

/// How technically demanding an exercise is.
public enum SkillLevel: String, CaseIterable, Codable, Sendable, Hashable {
    case beginner, intermediate, advanced

    /// Numeric rank, so skill can be compared against a user's experience level.
    public var rank: Int {
        switch self {
        case .beginner: 0
        case .intermediate: 1
        case .advanced: 2
        }
    }
}

/// An inclusive rep range in which an exercise works well.
///
/// Not every exercise is good at every rep count: a deadlift set of 20 degrades
/// into a cardio event with a rounding back, and a set of 3 lateral raises trains
/// nothing. The generator respects this rather than applying one global range.
public struct RepRange: Codable, Sendable, Hashable {
    public let min: Int
    public let max: Int

    public init(min: Int, max: Int) {
        // Tolerate reversed input rather than trapping: this data can come from
        // a user-authored custom exercise or an imported file. Capped as well as
        // floored, because `midpoint` adds the two and `Int.max` on both sides
        // overflows that addition.
        let ceiling = 1000
        let low = Swift.min(min, max)
        let high = Swift.max(min, max)
        self.min = Swift.min(Swift.max(1, low), ceiling)
        self.max = Swift.min(Swift.max(1, high), ceiling)
    }

    enum CodingKeys: String, CodingKey {
        case min, max
    }

    /// Decodes through the memberwise initialiser so the reordering and the bounds
    /// actually apply — the synthesized decoder bypassed both.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            min: try c.decode(Int.self, forKey: .min),
            max: try c.decode(Int.self, forKey: .max)
        )
    }

    public func contains(_ reps: Int) -> Bool {
        reps >= min && reps <= max
    }

    /// Midpoint, used when a single representative rep count is needed.
    public var midpoint: Int {
        (min + max) / 2
    }

    public var description: String {
        min == max ? "\(min)" : "\(min)–\(max)"
    }
}

/// Short coaching notes shown while logging.
///
/// Deliberately three sentences, not an essay: this is read mid-set with a
/// barbell waiting. The "mistake" field earns its place by being the thing most
/// likely to make the set useless or hurt you.
public struct ExerciseCues: Codable, Sendable, Hashable {
    public let setup: String
    public let execution: String
    public let mistake: String

    public init(setup: String = "", execution: String = "", mistake: String = "") {
        self.setup = setup
        self.execution = execution
        self.mistake = mistake
    }

    public var isEmpty: Bool {
        setup.isEmpty && execution.isEmpty && mistake.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case setup, execution, mistake
    }

    /// Lenient: a catalog entry with only a `mistake` cue should decode, not fail.
    /// The synthesized decoder required all three.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            setup: try c.decodeIfPresent(String.self, forKey: .setup) ?? "",
            execution: try c.decodeIfPresent(String.self, forKey: .execution) ?? "",
            mistake: try c.decodeIfPresent(String.self, forKey: .mistake) ?? ""
        )
    }
}

// MARK: - Exercise

/// A single movement you can log.
///
/// Costly-to-author fields (systemic cost, stimulus-to-fatigue ratio, joint
/// stress, rest, rep range) are **derived** from pattern, mechanics, and load
/// style by default, with optional per-exercise overrides. Hand-tagging all of
/// them across ~200 exercises would guarantee inconsistency; deriving them means
/// every barbell hinge is treated alike unless there is a specific reason not to,
/// and the reason is visible in the JSON as an explicit override.
public struct Exercise: Identifiable, Codable, Sendable, Hashable {
    /// Stable slug, e.g. `barbell-bench-press`. Persisted in every logged set and
    /// every export, so it must never change once shipped.
    public let id: String
    public let name: String
    /// Alternative names, so search finds "OHP" and "military press".
    public let aliases: [String]

    public let pattern: MovementPattern
    public let mechanics: Mechanics
    public let loadStyle: LoadStyle
    /// Every piece of gear needed. The generator only offers an exercise when the
    /// user has *all* of it.
    public let equipment: Set<Equipment>
    public let contributions: [MuscleContribution]

    /// True when the exercise trains one limb at a time, so a logged set applies
    /// per side.
    public let isUnilateral: Bool
    public let skill: SkillLevel
    public let cues: ExerciseCues

    // Optional overrides. `nil` means "use the derived default".
    let systemicCostOverride: Double?
    let stimulusToFatigueOverride: Double?
    let jointStressOverride: [Joint: Double]?
    let restSecondsOverride: Int?
    let repRangeOverride: RepRange?

    /// True for exercises the user created. Custom exercises are never
    /// overwritten by catalog updates.
    public let isCustom: Bool
    /// Relative filename of a photo or video clip the user attached, stored in the
    /// app container. Never a URL — this app makes no network requests.
    public let mediaFileName: String?

    public init(
        id: String,
        name: String,
        aliases: [String] = [],
        pattern: MovementPattern,
        mechanics: Mechanics,
        loadStyle: LoadStyle,
        equipment: Set<Equipment>,
        contributions: [MuscleContribution],
        isUnilateral: Bool = false,
        skill: SkillLevel = .beginner,
        cues: ExerciseCues = ExerciseCues(),
        systemicCostOverride: Double? = nil,
        stimulusToFatigueOverride: Double? = nil,
        jointStressOverride: [Joint: Double]? = nil,
        restSecondsOverride: Int? = nil,
        repRangeOverride: RepRange? = nil,
        isCustom: Bool = false,
        mediaFileName: String? = nil
    ) {
        self.id = id
        self.name = name
        self.aliases = aliases
        self.pattern = pattern
        self.mechanics = mechanics
        self.loadStyle = loadStyle
        self.equipment = equipment
        self.contributions = contributions
        self.isUnilateral = isUnilateral
        self.skill = skill
        self.cues = cues
        self.systemicCostOverride = systemicCostOverride
        self.stimulusToFatigueOverride = stimulusToFatigueOverride
        self.jointStressOverride = jointStressOverride
        self.restSecondsOverride = restSecondsOverride
        self.repRangeOverride = repRangeOverride
        self.isCustom = isCustom
        self.mediaFileName = mediaFileName
    }

    // Identity is the id alone: two records with the same slug are the same
    // exercise, and logged sets reference exercises by slug.
    public static func == (lhs: Exercise, rhs: Exercise) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - Codable

extension Exercise {
    enum CodingKeys: String, CodingKey {
        case id, name, aliases, pattern, mechanics, loadStyle, equipment, contributions
        case isUnilateral, skill, cues
        case systemicCostOverride = "systemicCost"
        case stimulusToFatigueOverride = "stimulusToFatigue"
        case jointStressOverride = "jointStress"
        case restSecondsOverride = "restSeconds"
        case repRangeOverride = "repRange"
        case isCustom, mediaFileName
    }

    /// Hand-written so that every optional field can be omitted from the catalog
    /// JSON. The synthesised decoder would reject a missing `aliases` key, which
    /// would make the catalog files three times longer for no benefit.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        aliases = try container.decodeIfPresent([String].self, forKey: .aliases) ?? []
        pattern = try container.decode(MovementPattern.self, forKey: .pattern)
        mechanics = try container.decode(Mechanics.self, forKey: .mechanics)
        loadStyle = try container.decode(LoadStyle.self, forKey: .loadStyle)
        equipment = try container.decode(Set<Equipment>.self, forKey: .equipment)
        contributions = try container.decode([MuscleContribution].self, forKey: .contributions)
        isUnilateral = try container.decodeIfPresent(Bool.self, forKey: .isUnilateral) ?? false
        skill = try container.decodeIfPresent(SkillLevel.self, forKey: .skill) ?? .beginner
        cues = try container.decodeIfPresent(ExerciseCues.self, forKey: .cues) ?? ExerciseCues()
        systemicCostOverride = try container.decodeIfPresent(
            Double.self, forKey: .systemicCostOverride)
        stimulusToFatigueOverride = try container.decodeIfPresent(
            Double.self, forKey: .stimulusToFatigueOverride)
        jointStressOverride = try container.decodeIfPresent(
            [Joint: Double].self, forKey: .jointStressOverride)
        restSecondsOverride = try container.decodeIfPresent(Int.self, forKey: .restSecondsOverride)
        repRangeOverride = try container.decodeIfPresent(RepRange.self, forKey: .repRangeOverride)
        isCustom = try container.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
        mediaFileName = try container.decodeIfPresent(String.self, forKey: .mediaFileName)
    }

    /// Mirrors the decoder: omits defaults so round-tripped JSON stays readable.
    /// Exports are meant to be inspectable by you — that is the whole point of
    /// not locking your data in.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        if !aliases.isEmpty { try container.encode(aliases, forKey: .aliases) }
        try container.encode(pattern, forKey: .pattern)
        try container.encode(mechanics, forKey: .mechanics)
        try container.encode(loadStyle, forKey: .loadStyle)
        // Sorted so the encoded form is deterministic; Set iteration order is not.
        try container.encode(equipment.map(\.rawValue).sorted(), forKey: .equipment)
        try container.encode(contributions, forKey: .contributions)
        if isUnilateral { try container.encode(true, forKey: .isUnilateral) }
        if skill != .beginner { try container.encode(skill, forKey: .skill) }
        if !cues.isEmpty { try container.encode(cues, forKey: .cues) }
        try container.encodeIfPresent(systemicCostOverride, forKey: .systemicCostOverride)
        try container.encodeIfPresent(
            stimulusToFatigueOverride, forKey: .stimulusToFatigueOverride)
        try container.encodeIfPresent(jointStressOverride, forKey: .jointStressOverride)
        try container.encodeIfPresent(restSecondsOverride, forKey: .restSecondsOverride)
        try container.encodeIfPresent(repRangeOverride, forKey: .repRangeOverride)
        if isCustom { try container.encode(true, forKey: .isCustom) }
        try container.encodeIfPresent(mediaFileName, forKey: .mediaFileName)
    }
}

// MARK: - Derived properties

extension Exercise {
    /// Whether this movement can be recorded by the repetition-based workout logger.
    public var supportsRepLogging: Bool {
        loadStyle != .timeOrDistance
    }

    public var primaryMuscles: [Muscle] {
        contributions.filter { $0.role == .primary }.map(\.muscle)
    }

    public var secondaryMuscles: [Muscle] {
        contributions.filter { $0.role == .secondary }.map(\.muscle)
    }

    /// Muscles that grow from this exercise — primaries and secondaries.
    /// Stabilisers are excluded: isometric bracing accrues fatigue without
    /// producing meaningful hypertrophy stimulus.
    public var trainedMuscles: [Muscle] {
        contributions.filter { $0.role != .stabiliser }.map(\.muscle)
    }

    /// Effective set credit this exercise gives one muscle. Zero when uninvolved.
    public func setCredit(for muscle: Muscle) -> Double {
        contributions.first { $0.muscle == muscle && $0.role != .stabiliser }?.fraction ?? 0
    }

    /// Fatigue credit, which unlike ``setCredit(for:)`` includes stabilisers —
    /// holding a heavy bar still is tiring even though it builds little.
    public func fatigueCredit(for muscle: Muscle) -> Double {
        contributions.first { $0.muscle == muscle }?.fraction ?? 0
    }

    /// Whole-body cost of a set, 0...1, independent of which muscles are worked.
    ///
    /// This is the axis Fitbod's per-muscle model misses: five sets of heavy
    /// squats and five sets of leg extensions can look similar in per-muscle
    /// volume while differing enormously in what they take out of you.
    public var systemicCost: Double {
        if let systemicCostOverride { return min(max(systemicCostOverride, 0), 1) }

        var cost: Double = switch mechanics {
        case .compound: 0.55
        case .isolation: 0.15
        }

        switch pattern {
        case .squat, .hinge:
            cost = 1.0 // the two genuinely draining patterns
        case .lunge, .singleLegHinge, .carry:
            cost = 0.7
        case .verticalPush, .verticalPull:
            cost = 0.55
        case .horizontalPush, .horizontalPull:
            cost = 0.5
        default:
            break
        }

        // Free weights demand stabilisation the machine provides for you.
        switch loadStyle {
        case .barbell: cost *= 1.15
        case .machineStack, .cable: cost *= 0.8
        case .band: cost *= 0.7
        default: break
        }

        return min(max(cost, 0.05), 1.0)
    }

    /// Stimulus-to-fatigue ratio, 0...1: how much useful training effect a set
    /// delivers per unit of fatigue incurred. Higher is more efficient.
    ///
    /// Used as a tiebreak, not a ranking. Machine isolation work scores well here
    /// and heavy barbell compounds score worse, but compounds remain
    /// irreplaceable for strength and for training many muscles inside a time
    /// budget — so the generator weights this modestly rather than letting it
    /// dominate, which would produce a program made entirely of cable work.
    public var stimulusToFatigue: Double {
        if let stimulusToFatigueOverride {
            return min(max(stimulusToFatigueOverride, 0), 1)
        }

        var ratio: Double = switch mechanics {
        case .compound: 0.60
        case .isolation: 0.80
        }

        switch loadStyle {
        case .machineStack, .cable: ratio += 0.10 // stable, easy to take near failure
        case .barbell: ratio -= 0.05              // technique failure precedes muscular failure
        case .bodyweight: ratio -= 0.05           // load is not freely adjustable
        default: break
        }

        if pattern == .squat || pattern == .hinge { ratio -= 0.05 }

        return min(max(ratio, 0.1), 1.0)
    }

    /// Per-joint stress of one set, 0...1, keyed by joint. Derived from the
    /// movement pattern and scaled by load style.
    public var jointStress: [Joint: Double] {
        if let jointStressOverride {
            return jointStressOverride.mapValues { min(max($0, 0), 1) }
        }

        var stress: [Joint: Double] = switch pattern {
        case .horizontalPush: [.shoulder: 0.60, .elbow: 0.40, .wrist: 0.30]
        case .verticalPush: [.shoulder: 0.80, .elbow: 0.40, .spine: 0.30]
        case .horizontalPull: [.shoulder: 0.35, .elbow: 0.40]
        case .verticalPull: [.shoulder: 0.50, .elbow: 0.40]
        case .squat: [.knee: 0.75, .hip: 0.65, .spine: 0.55, .ankle: 0.30]
        case .hinge: [.hip: 0.75, .spine: 0.85, .knee: 0.30]
        case .lunge: [.knee: 0.70, .hip: 0.50, .ankle: 0.35]
        case .singleLegHinge: [.hip: 0.60, .spine: 0.50]
        case .carry: [.spine: 0.45, .shoulder: 0.30, .wrist: 0.40]
        case .antiExtension, .antiRotation, .antiLateralFlexion: [.spine: 0.35]
        case .spinalFlexion: [.spine: 0.45]
        case .spinalExtension: [.spine: 0.55]
        case .rotation: [.spine: 0.50]
        case .elbowFlexion: [.elbow: 0.45, .wrist: 0.25]
        case .elbowExtension: [.elbow: 0.55]
        case .shoulderAbduction, .shoulderFlexion: [.shoulder: 0.45]
        case .shoulderTransverseAbduction: [.shoulder: 0.30]
        case .shoulderAdduction: [.shoulder: 0.55]
        case .shoulderElevation: [.shoulder: 0.25, .spine: 0.20]
        case .kneeExtension: [.knee: 0.55]
        case .kneeFlexion: [.knee: 0.40]
        case .hipExtension: [.hip: 0.40, .spine: 0.30]
        case .hipAbduction, .hipAdduction: [.hip: 0.35]
        case .ankleExtension: [.ankle: 0.40]
        case .wristFlexion: [.wrist: 0.50]
        case .neckFlexion: [.spine: 0.30]
        }

        let scale: Double = switch loadStyle {
        case .barbell: 1.15
        case .machineStack, .cable: 0.80
        case .band: 0.65
        case .bodyweight: 0.85
        default: 1.0
        }

        stress = stress.mapValues { min(max($0 * scale, 0), 1) }
        return stress
    }

    /// Recommended rest between sets, in seconds.
    ///
    /// Scaled by systemic cost, because what needs recovering between heavy
    /// squats is largely central, not local. The active-workout timer uses this
    /// as its starting point and adjusts for the intensity of the set just logged.
    public var defaultRestSeconds: Int {
        if let restSecondsOverride { return max(15, restSecondsOverride) }
        let cost = systemicCost
        return switch cost {
        case 0.85...: 210
        case 0.60..<0.85: 150
        case 0.35..<0.60: 120
        default: 75
        }
    }

    /// Rep range in which this exercise is productive.
    public var suitableRepRange: RepRange {
        if let repRangeOverride { return repRangeOverride }
        switch (mechanics, pattern) {
        case (_, .hinge):
            // High-rep hinging degrades into a technique problem long before it
            // becomes a hypertrophy stimulus.
            return RepRange(min: 3, max: 8)
        case (_, .squat):
            return RepRange(min: 4, max: 10)
        case (.compound, _):
            return RepRange(min: 5, max: 12)
        case (.isolation, _):
            return RepRange(min: 8, max: 20)
        }
    }

    /// Regions this exercise trains, for filtering and grouping in the UI.
    public var regions: Set<BodyRegion> {
        Set(trainedMuscles.map(\.region))
    }

    /// Where this exercise sits on the isolation-to-compound scale, 0…1.
    ///
    /// Mechanics decides the bulk of it; load style adjusts, because a barbell squat
    /// and a machine leg press are both compound but demand very different things of
    /// you. Compared against ``TrainingGoal/compoundPreference`` by the generator.
    public var compoundness: Double {
        var value: Double = switch mechanics {
        case .compound: 0.75
        case .isolation: 0.25
        }

        switch loadStyle {
        case .barbell: value += 0.20            // the most technically demanding
        case .dumbbellPair, .dumbbellSingle: value += 0.05
        case .machineStack, .cable: value -= 0.15 // the machine stabilises for you
        case .band: value -= 0.10
        default: break
        }

        // Squats and hinges are the two genuinely systemic patterns.
        if pattern == .squat || pattern == .hinge { value += 0.05 }

        return min(max(value, 0), 1)
    }

    /// The gear this exercise needs — empty for one that needs nothing.
    public var gear: Set<Equipment> { equipment.subtracting([.none]) }

    /// Whether this exercise can be performed with the given equipment.
    public func isAvailable(with available: Set<Equipment>) -> Bool {
        // `.none` means the exercise needs nothing, so it is always available.
        equipment.subtracting([.none]).isSubset(of: available)
    }

    /// Combined search text for the exercise picker.
    public var searchText: String {
        ([name] + aliases).joined(separator: " ").lowercased()
    }
}
