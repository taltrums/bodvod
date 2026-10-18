import Foundation

/// A distinct piece of gear an exercise can require.
///
/// Modelled as a *requirement set* per exercise rather than a single category:
/// a barbell bench press needs `[barbell, flatBench]`, and if your home gym has
/// a barbell but no bench the generator must know not to offer it. Fitbod's
/// coarse "equipment type" buckets get this wrong in exactly that situation.
///
/// Raw values are persisted. Never rename; add new cases instead.
public enum Equipment: String, CaseIterable, Codable, Sendable, Hashable {
    // Free weights
    case barbell
    case dumbbell
    case ezBar = "ez_bar"
    case trapBar = "trap_bar"
    case kettlebell
    case weightPlate = "weight_plate"

    // Benches and racks
    case flatBench = "flat_bench"
    case adjustableBench = "adjustable_bench" // incline/decline capable
    case squatRack = "squat_rack"
    case preacherBench = "preacher_bench"
    case romanChair = "roman_chair"           // back extension / hip extension
    case gluteHamRaise = "glute_ham_raise"

    // Cables and machines
    case cableMachine = "cable_machine"
    case latPulldownMachine = "lat_pulldown_machine"
    case seatedRowMachine = "seated_row_machine"
    case chestPressMachine = "chest_press_machine"
    case shoulderPressMachine = "shoulder_press_machine"
    case pecDeck = "pec_deck"
    case reverseFlyMachine = "reverse_fly_machine"
    case legPressMachine = "leg_press_machine"
    case hackSquatMachine = "hack_squat_machine"
    case legExtensionMachine = "leg_extension_machine"
    case legCurlMachine = "leg_curl_machine"
    case calfRaiseMachine = "calf_raise_machine"
    case abductorMachine = "abductor_machine"
    case adductorMachine = "adductor_machine"
    case smithMachine = "smith_machine"
    case assistedPullUpMachine = "assisted_pull_up_machine"
    case hipThrustMachine = "hip_thrust_machine"

    // Bodyweight apparatus
    case pullUpBar = "pull_up_bar"
    case dipStation = "dip_station"
    case parallettes
    case abWheel = "ab_wheel"
    case gymnasticRings = "gymnastic_rings"
    case suspensionTrainer = "suspension_trainer"

    // Accessories
    case resistanceBand = "resistance_band"
    case dipBelt = "dip_belt"     // loading pull-ups and dips
    case weightVest = "weight_vest"
    case landmine
    case sled
    case medicineBall = "medicine_ball"
    case foamRoller = "foam_roller"
    case box                       // step-ups, box squats, plyometrics
    case ankleStrap = "ankle_strap"
    case none                      // needs nothing at all
}

extension Equipment {
    public var displayName: String {
        switch self {
        case .barbell: "Barbell"
        case .dumbbell: "Dumbbells"
        case .ezBar: "EZ Bar"
        case .trapBar: "Trap Bar"
        case .kettlebell: "Kettlebell"
        case .weightPlate: "Weight Plate"
        case .flatBench: "Flat Bench"
        case .adjustableBench: "Adjustable Bench"
        case .squatRack: "Squat Rack"
        case .preacherBench: "Preacher Bench"
        case .romanChair: "Roman Chair"
        case .gluteHamRaise: "Glute-Ham Raise"
        case .cableMachine: "Cable Machine"
        case .latPulldownMachine: "Lat Pulldown"
        case .seatedRowMachine: "Seated Row Machine"
        case .chestPressMachine: "Chest Press Machine"
        case .shoulderPressMachine: "Shoulder Press Machine"
        case .pecDeck: "Pec Deck"
        case .reverseFlyMachine: "Reverse Fly Machine"
        case .legPressMachine: "Leg Press"
        case .hackSquatMachine: "Hack Squat"
        case .legExtensionMachine: "Leg Extension"
        case .legCurlMachine: "Leg Curl"
        case .calfRaiseMachine: "Calf Raise Machine"
        case .abductorMachine: "Abductor Machine"
        case .adductorMachine: "Adductor Machine"
        case .smithMachine: "Smith Machine"
        case .assistedPullUpMachine: "Assisted Pull-Up Machine"
        case .hipThrustMachine: "Hip Thrust Machine"
        case .pullUpBar: "Pull-Up Bar"
        case .dipStation: "Dip Station"
        case .parallettes: "Parallettes"
        case .abWheel: "Ab Wheel"
        case .gymnasticRings: "Rings"
        case .suspensionTrainer: "Suspension Trainer"
        case .resistanceBand: "Resistance Bands"
        case .dipBelt: "Dip Belt"
        case .weightVest: "Weight Vest"
        case .landmine: "Landmine"
        case .sled: "Sled"
        case .medicineBall: "Medicine Ball"
        case .foamRoller: "Foam Roller"
        case .box: "Plyo Box"
        case .ankleStrap: "Ankle Strap"
        case .none: "No Equipment"
        }
    }

    /// Grouping for the equipment picker in onboarding and settings.
    public var category: EquipmentCategory {
        switch self {
        case .barbell, .dumbbell, .ezBar, .trapBar, .kettlebell, .weightPlate:
            .freeWeights
        case .flatBench, .adjustableBench, .squatRack, .preacherBench, .romanChair,
             .gluteHamRaise:
            .benchesAndRacks
        case .cableMachine, .latPulldownMachine, .seatedRowMachine, .chestPressMachine,
             .shoulderPressMachine, .pecDeck, .reverseFlyMachine, .legPressMachine,
             .hackSquatMachine, .legExtensionMachine, .legCurlMachine, .calfRaiseMachine,
             .abductorMachine, .adductorMachine, .smithMachine, .assistedPullUpMachine,
             .hipThrustMachine:
            .machines
        case .pullUpBar, .dipStation, .parallettes, .abWheel, .gymnasticRings,
             .suspensionTrainer:
            .bodyweight
        case .resistanceBand, .dipBelt, .weightVest, .landmine, .sled, .medicineBall,
             .foamRoller, .box, .ankleStrap, .none:
            .accessories
        }
    }
}

public enum EquipmentCategory: String, CaseIterable, Codable, Sendable {
    case freeWeights = "free_weights"
    case benchesAndRacks = "benches_and_racks"
    case machines
    case bodyweight
    case accessories

    public var displayName: String {
        switch self {
        case .freeWeights: "Free Weights"
        case .benchesAndRacks: "Benches & Racks"
        case .machines: "Machines"
        case .bodyweight: "Bodyweight"
        case .accessories: "Accessories"
        }
    }
}

// MARK: - Presets

extension Equipment {
    /// Nothing but your body and the floor.
    public static let bodyweightOnly: Set<Equipment> = [.none]

    /// A typical minimal home setup: adjustable dumbbells, a bench, a pull-up bar.
    public static let homeGym: Set<Equipment> = [
        .none, .dumbbell, .adjustableBench, .flatBench, .pullUpBar, .resistanceBand,
        .abWheel, .kettlebell, .weightPlate, .box,
    ]

    /// What many parks and outdoor workout areas have: bars to hang from and push on,
    /// a bench, and something to step up onto.
    public static let park: Set<Equipment> = [
        .none, .pullUpBar, .dipStation, .flatBench, .box,
    ]

    /// A well-stocked commercial gym: assume everything is on hand.
    public static let fullGym: Set<Equipment> = Set(Equipment.allCases)
}
