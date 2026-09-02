import Foundation

/// Which units to *display*.
///
/// **All weights are stored internally in kilograms, always.** Unit preference is
/// a presentation concern applied at the edges. Storing whatever the user last
/// typed is how trackers end up with corrupt histories: change the setting once
/// and every past number silently means something different. Converting only at
/// display time makes that class of bug impossible.
public enum UnitSystem: String, CaseIterable, Codable, Sendable {
    case metric   // kilograms
    case imperial // pounds

    public var displayName: String {
        switch self {
        case .metric: "Kilograms"
        case .imperial: "Pounds"
        }
    }

    public var abbreviation: String {
        switch self {
        case .metric: "kg"
        case .imperial: "lb"
        }
    }

    /// Smallest weight change worth showing in this system. Used to avoid
    /// prescribing "increase by 0.3 kg", which no gym can actually deliver.
    public var displayGranularityKg: Double {
        switch self {
        case .metric: 0.5
        case .imperial: Mass.kgPerPound * 2.5 // 2.5 lb, the smallest common plate pair
        }
    }
}

/// Weight conversion helpers.
///
/// A namespace of static functions rather than a wrapper type: weights flow
/// through arithmetic constantly in this codebase (volume, e1RM, percentages),
/// and a `Mass` struct would demand operator overloads everywhere without
/// preventing any real bug, since the canonical-kilograms rule already does that.
public enum Mass {
    /// Exact, by international definition since 1959.
    public static let kgPerPound = 0.45359237
    public static let poundsPerKg = 1.0 / kgPerPound

    public static func kg(fromPounds pounds: Double) -> Double {
        pounds * kgPerPound
    }

    public static func pounds(fromKg kg: Double) -> Double {
        kg * poundsPerKg
    }

    /// Convert canonical kilograms into the user's display unit.
    public static func display(_ kg: Double, in system: UnitSystem) -> Double {
        switch system {
        case .metric: kg
        case .imperial: pounds(fromKg: kg)
        }
    }

    /// Convert a number the user typed in their display unit back to kilograms.
    public static func canonical(_ value: Double, from system: UnitSystem) -> Double {
        switch system {
        case .metric: value
        case .imperial: kg(fromPounds: value)
        }
    }

    /// Round to the nearest multiple of `increment`. Returns `value` unchanged if
    /// the increment is not positive, so a misconfigured profile degrades to "no
    /// rounding" rather than dividing by zero.
    public static func round(_ value: Double, toNearest increment: Double) -> Double {
        guard increment > 0 else { return value }
        return (value / increment).rounded() * increment
    }

    /// Round *down* to a multiple of `increment`. Preferred when prescribing load:
    /// overshooting a target weight costs you reps and can cost you the set,
    /// whereas undershooting by one increment costs almost nothing.
    public static func roundDown(_ value: Double, toNearest increment: Double) -> Double {
        guard increment > 0 else { return value }
        return (value / increment).rounded(.down) * increment
    }

    /// Format a canonical weight for display, trimming pointless decimals:
    /// "60 kg" rather than "60.0 kg", but "62.5 kg" keeps its half.
    public static func formatted(
        _ kg: Double,
        in system: UnitSystem,
        includeUnit: Bool = true
    ) -> String {
        let value = display(kg, in: system)
        let rounded = (value * 10).rounded() / 10

        // `Int(Double)` traps on non-finite input and on anything outside `Int`'s
        // range, and this function is called on every weight the UI draws. A single
        // absurd value in stored history would take the whole screen down, so the
        // conversion is guarded rather than trusted — the same guard
        // ``PlateMath/milligrams(_:)`` already applies.
        let text: String
        if !rounded.isFinite {
            text = "—"
        } else if rounded.magnitude >= 1e15 {
            // Past this there are no meaningful decimals left in a `Double` anyway,
            // and `Int` conversion is close enough to its limit to be unsafe.
            text = String(format: "%.0f", rounded)
        } else if abs(rounded.rounded() - rounded) < 0.05 {
            text = String(Int(rounded.rounded()))
        } else {
            text = String(format: "%.1f", rounded)
        }
        return includeUnit ? "\(text) \(system.abbreviation)" : text
    }
}

/// How long an exercise's load can be adjusted by, and by what mechanism.
///
/// This is the difference between "add 2.5 kg" being possible and being a
/// fiction. A cable stack may jump 5 kg at a time; a fixed dumbbell rack may jump
/// 2 kg; a bodyweight pull-up cannot be loaded at all without a belt. The
/// progression engine (M3) refuses to prescribe a weight that cannot be loaded.
public enum LoadStyle: String, CaseIterable, Codable, Sendable, Hashable {
    /// Bar plus plates on both ends. Increment = 2 × smallest available plate.
    case barbell
    /// One dumbbell in each hand; logged weight is *per hand*.
    case dumbbellPair = "dumbbell_pair"
    /// A single dumbbell or kettlebell held in one or both hands.
    case dumbbellSingle = "dumbbell_single"
    /// Selectorised stack with fixed pin increments.
    case machineStack = "machine_stack"
    /// Plate-loaded machine or sled; plates go on but there is no bar weight.
    case plateLoaded = "plate_loaded"
    /// Cable stack, fixed pin increments.
    case cable
    /// Bodyweight only, no way to add load.
    case bodyweight
    /// Bodyweight that can be loaded with a belt or vest, or assisted (negative load).
    case bodyweightLoadable = "bodyweight_loadable"
    /// Elastic resistance; tension is not a real weight, tracked by band level.
    case band
    /// Scored by time or distance rather than weight (planks, carries, sled pushes).
    case timeOrDistance = "time_or_distance"
}

extension LoadStyle {
    /// Whether a numeric weight is meaningful for this style. Planks and
    /// unloaded push-ups have no weight to log, and prompting for one is exactly
    /// the sort of friction that makes people stop logging.
    public var tracksWeight: Bool {
        switch self {
        case .bodyweight, .timeOrDistance, .band: false
        default: true
        }
    }

    /// Whether load is applied symmetrically to two ends of a bar. Only these
    /// need per-side plate maths.
    public var usesPlatesPerSide: Bool {
        switch self {
        case .barbell, .plateLoaded: true
        default: false
        }
    }

    /// Whether bodyweight contributes to the total load being moved, and so must
    /// be added in when estimating a 1RM or computing tonnage. A weighted pull-up
    /// at "+20 kg" is really an ~100 kg lift, and treating it as 20 kg makes
    /// strength trends meaningless.
    public var includesBodyweight: Bool {
        switch self {
        case .bodyweight, .bodyweightLoadable: true
        default: false
        }
    }
}
