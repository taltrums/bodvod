import Foundation

/// A cosmetic side-scrolling journey, using exactly the same cumulative Health
/// steps that already earn coins. No extra currency or goal penalties.
public struct WalkingTrail: Equatable, Sendable {
    public enum World: Int, CaseIterable, Sendable {
        case ironDistrict, sprintCity, rooftopCircuit, thunderDojo, summitArena
        public var title: String {
            ["Iron District", "Sprint City", "Rooftop Circuit", "Thunder Dojo", "Summit Arena"][rawValue]
        }
        public var subtitle: String {
            ["The strength yard", "The athletics stadium", "The skyline training course",
             "The movement academy", "The champion's arena"][rawValue]
        }
    }

    public static let stepsPerWorld = 25_000
    public static let stepsPerCheckpoint = 5_000
    public static let goalOptions = [3_000, 5_000, 7_000, 10_000]
    public static let defaultGoal = 7_000

    public let totalSteps: Int
    public let todaySteps: Int
    public let goal: Int
    public let readAt: Date

    /// Unavailable and invalid data are not zero. A reading from a previous
    /// local day cannot be used as today's walking progress.
    public init?(total: Double?, today: Double?, goal: Int, readAt: Date,
                 asOf: Date, calendar: Calendar = .current) {
        guard let total, let today, total.isFinite, today.isFinite,
              total >= 0, today >= 0, calendar.isDate(readAt, inSameDayAs: asOf),
              readAt <= asOf else { return nil }
        // Bound before integer conversion even if imported Health values are hostile.
        self.totalSteps = Int(min(total, 1_000_000_000))
        self.todaySteps = Int(min(today, 1_000_000))
        self.goal = Self.goalOptions.contains(goal) ? goal : Self.defaultGoal
        self.readAt = readAt
    }

    public var worldNumber: Int { totalSteps / Self.stepsPerWorld }
    public var world: World {
        World.allCases[worldNumber % World.allCases.count]
    }
    public var lap: Int { worldNumber / World.allCases.count + 1 }
    public var stepsInWorld: Int { totalSteps % Self.stepsPerWorld }
    public var worldProgress: Double { Double(stepsInWorld) / Double(Self.stepsPerWorld) }
    public var checkpoints: Int { totalSteps / Self.stepsPerCheckpoint }
    public var stepsToCheckpoint: Int { Self.stepsPerCheckpoint - totalSteps % Self.stepsPerCheckpoint }
    public var dailyProgress: Double { min(1, Double(todaySteps) / Double(goal)) }
    public var dailyCleared: Bool { todaySteps >= goal }
}
