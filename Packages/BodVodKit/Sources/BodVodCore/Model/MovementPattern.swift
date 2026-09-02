import Foundation

/// The fundamental movement an exercise trains.
///
/// The generator uses this for two things Fitbod does not do well:
///
/// 1. **Pattern balance** — a week with four pressing patterns and one pulling
///    pattern is a shoulder injury waiting to happen, regardless of whether the
///    per-muscle volume numbers look fine.
/// 2. **Redundancy avoidance** — barbell bench press and dumbbell bench press hit
///    nearly identical muscles *and* the same pattern, so programming both in one
///    session is usually wasted stimulus. Same muscles via a different pattern
///    (dips) is not.
public enum MovementPattern: String, CaseIterable, Codable, Sendable, Hashable {
    // Upper body, compound
    case horizontalPush = "horizontal_push" // bench press, push-up, dip
    case verticalPush = "vertical_push"     // overhead press, handstand push-up
    case horizontalPull = "horizontal_pull" // row
    case verticalPull = "vertical_pull"     // pull-up, pulldown

    // Lower body, compound
    case squat                              // knee-dominant bilateral
    case hinge                              // hip-dominant: deadlift, RDL, swing
    case lunge                              // split stance, knee-dominant
    case singleLegHinge = "single_leg_hinge" // single-leg RDL, hip-dominant unilateral

    // Loaded carries and locomotion
    case carry

    // Core
    case antiExtension = "anti_extension"       // plank, ab wheel, dead bug
    case antiRotation = "anti_rotation"         // Pallof press
    case antiLateralFlexion = "anti_lateral_flexion" // suitcase carry, side plank
    case spinalFlexion = "spinal_flexion"       // crunch, leg raise
    case spinalExtension = "spinal_extension"   // back extension
    case rotation                               // Russian twist, cable rotation

    // Isolation
    case elbowFlexion = "elbow_flexion"       // curls
    case elbowExtension = "elbow_extension"   // triceps extensions
    case shoulderAbduction = "shoulder_abduction" // lateral raise
    case shoulderFlexion = "shoulder_flexion"     // front raise
    case shoulderTransverseAbduction = "shoulder_transverse_abduction" // rear delt / face pull
    case shoulderAdduction = "shoulder_adduction" // fly, pec deck
    case shoulderElevation = "shoulder_elevation" // shrug
    case kneeExtension = "knee_extension"     // leg extension
    case kneeFlexion = "knee_flexion"         // leg curl, Nordic
    case hipExtension = "hip_extension"       // hip thrust, glute bridge, kickback
    case hipAbduction = "hip_abduction"       // abduction machine, band walk
    case hipAdduction = "hip_adduction"       // adduction machine, Copenhagen
    case ankleExtension = "ankle_extension"   // calf raise
    case wristFlexion = "wrist_flexion"       // wrist curls, grip work
    case neckFlexion = "neck_flexion"
}

/// Whether an exercise crosses one joint or several. Drives default systemic
/// cost, default rest, and how aggressively load is progressed.
public enum Mechanics: String, CaseIterable, Codable, Sendable, Hashable {
    case compound
    case isolation
}

/// Whether a pattern loads the body in a pushing or pulling direction.
///
/// This is what makes the push:pull balance audit possible. `neutral` covers
/// patterns where the distinction is not meaningful (squats, core, carries) so
/// they are excluded from the ratio rather than being forced into a bucket.
public enum PushPullAxis: String, Codable, Sendable {
    case push, pull, neutral
}

extension MovementPattern {
    public var displayName: String {
        switch self {
        case .horizontalPush: "Horizontal Push"
        case .verticalPush: "Vertical Push"
        case .horizontalPull: "Horizontal Pull"
        case .verticalPull: "Vertical Pull"
        case .squat: "Squat"
        case .hinge: "Hinge"
        case .lunge: "Lunge"
        case .singleLegHinge: "Single-Leg Hinge"
        case .carry: "Carry"
        case .antiExtension: "Anti-Extension"
        case .antiRotation: "Anti-Rotation"
        case .antiLateralFlexion: "Anti-Lateral Flexion"
        case .spinalFlexion: "Spinal Flexion"
        case .spinalExtension: "Spinal Extension"
        case .rotation: "Rotation"
        case .elbowFlexion: "Elbow Flexion"
        case .elbowExtension: "Elbow Extension"
        case .shoulderAbduction: "Lateral Raise"
        case .shoulderFlexion: "Front Raise"
        case .shoulderTransverseAbduction: "Rear Delt"
        case .shoulderAdduction: "Chest Fly"
        case .shoulderElevation: "Shrug"
        case .kneeExtension: "Knee Extension"
        case .kneeFlexion: "Knee Flexion"
        case .hipExtension: "Hip Extension"
        case .hipAbduction: "Hip Abduction"
        case .hipAdduction: "Hip Adduction"
        case .ankleExtension: "Calf Raise"
        case .wristFlexion: "Wrist / Grip"
        case .neckFlexion: "Neck"
        }
    }

    public var axis: PushPullAxis {
        switch self {
        case .horizontalPush, .verticalPush, .elbowExtension, .shoulderAdduction,
             .shoulderFlexion, .kneeExtension:
            .push
        case .horizontalPull, .verticalPull, .elbowFlexion, .shoulderTransverseAbduction,
             .shoulderElevation, .kneeFlexion, .hinge, .singleLegHinge, .hipExtension:
            .pull
        case .squat, .lunge, .carry, .antiExtension, .antiRotation, .antiLateralFlexion,
             .spinalFlexion, .spinalExtension, .rotation, .shoulderAbduction,
             .hipAbduction, .hipAdduction, .ankleExtension, .wristFlexion, .neckFlexion:
            .neutral
        }
    }

    /// True for patterns that train the trunk rather than a limb. Core work is
    /// excluded from most balance heuristics and gets its own volume handling.
    public var isCore: Bool {
        switch self {
        case .antiExtension, .antiRotation, .antiLateralFlexion, .spinalFlexion,
             .spinalExtension, .rotation:
            true
        default:
            false
        }
    }

    /// Whether this pattern is lower-body. Used for split construction and for
    /// keeping leg volume off upper-body days.
    public var isLowerBody: Bool {
        switch self {
        case .squat, .hinge, .lunge, .singleLegHinge, .kneeExtension, .kneeFlexion,
             .hipExtension, .hipAbduction, .hipAdduction, .ankleExtension:
            true
        default:
            false
        }
    }
}
