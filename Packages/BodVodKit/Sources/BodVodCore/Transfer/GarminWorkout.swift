import CoreFoundation
import Foundation

/// Connect IQ v1. Keep the prescription on the phone. Only send what the watch
/// displays, and refer back to the original entry and set by index. A draft is
/// frozen while the watch owns it, including its choice of display units.
public struct GarminWorkout: Sendable {
    public enum Problem: Error { case unsupported, tooLarge, invalidResult }

    private let session: WorkoutSession
    private let units: UnitSystem
    private let names: [String]
    private let steps: [[Int]]

    public init(_ session: WorkoutSession, units: UnitSystem, catalog: ExerciseCatalog) throws {
        guard session.isInProgress, !session.entries.isEmpty,
              Set(session.entries.map(\.id)).count == session.entries.count,
              session.entries.contains(where: { $0.sets.contains { $0.kind != .warmup } }),
              session.entries.allSatisfy({ !$0.sets.isEmpty && $0.sets.allSatisfy { !$0.isCompleted } })
        else { throw Problem.unsupported }
        guard session.entries.count <= 20, session.entries.reduce(0, { $0 + $1.sets.count }) <= 48 else {
            throw Problem.tooLarge
        }
        self.session = session
        self.units = units
        var names = [String]()
        var styles = [LoadStyle]()
        for entry in session.entries {
            guard let exercise = catalog.exercise(id: entry.exerciseID), exercise.supportsRepLogging else {
                throw Problem.unsupported
            }
            names.append(exercise.name)
            styles.append(exercise.loadStyle)
        }
        self.names = names

        // Walk a copy using the same superset rotation as the iPhone logger.
        var plan = session
        var steps = [[Int]]()
        var previous: UUID?
        while let entry = plan.nextPendingEntry(after: previous) ?? plan.nextPendingEntry() {
            guard let i = plan.entries.firstIndex(where: { $0.id == entry.id }),
                  let j = entry.sets.firstIndex(where: { !$0.isCompleted }) else {
                throw Problem.unsupported
            }
            let set = entry.sets[j]
            let style = styles[i]
            let mode: Int = switch style {
            case .bodyweightLoadable: 2  // allow assistance
            case .dumbbellPair: 3        // show per-hand weight
            default: style.tracksWeight ? 1 : 0
            }
            let weight = style.tracksWeight ? (Mass.display(set.weightKg, in: units) * 100).rounded() : 0
            guard (1...999).contains(set.reps), (-50000...500000).contains(weight),
                  weight >= 0 || mode == 2 else { throw Problem.unsupported }
            plan.entries[i].sets[j].isCompleted = true
            let warm = set.kind == .warmup
            let rest: Int
            if warm {
                rest = WarmUp.restSeconds
            } else if plan.nextInSuperset(after: entry.id) != nil {
                rest = 0
            } else {
                rest = entry.targetRestSeconds ?? catalog.exercise(id: entry.exerciseID)?.defaultRestSeconds ?? 120
            }
            steps.append([i, j, set.reps, Int(weight), min(3600, max(0, rest)), mode, warm ? 1 : 0])
            previous = entry.id
        }
        self.steps = steps
    }

    /// Use 32-bit integers on the wire so Monkey C receives Number, not Long.
    public var message: [Any] {
        ["BV1.plan", session.id.uuidString, String(session.title.prefix(40)), units.abbreviation,
         names, steps.map { $0.map { NSNumber(value: Int32($0)) } }]
    }

    public struct Result: Sendable {
        public let id: UUID
        let start: Int
        let end: Int
        let rpe: Int
        let rows: [[Int]]

        /// Reject fractional numbers, booleans, overflows and malformed arrays
        /// before they can reach the log or the progression engine.
        public init(_ message: Any, now: Date = Date()) throws {
            func integer(_ value: Any) throws -> Int {
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      let value = Int32(exactly: number.doubleValue) else { throw Problem.invalidResult }
                return Int(value)
            }
            guard let fields = message as? [Any], fields.count == 6,
                  fields[0] as? String == "BV1.done", let raw = fields[1] as? String,
                  let id = UUID(uuidString: raw), let values = fields[5] as? [Any],
                  (1...48).contains(values.count) else { throw Problem.invalidResult }
            self.id = id
            start = try integer(fields[2])
            end = try integer(fields[3])
            rpe = try integer(fields[4])
            guard start > 0, end >= start, end - start <= 86400,
                  Double(end) <= now.timeIntervalSince1970 + 300, (0...10).contains(rpe)
            else { throw Problem.invalidResult }
            var rows = [[Int]]()
            var last = start
            for value in values {
                guard let row = value as? [Any], row.count == 6 else { throw Problem.invalidResult }
                let numbers = try row.map(integer)
                guard (1...999).contains(numbers[2]), (-50000...500000).contains(numbers[3]),
                      (-1...10).contains(numbers[4]), (last...end).contains(numbers[5])
                else { throw Problem.invalidResult }
                rows.append(numbers)
                last = numbers[5]
            }
            self.rows = rows
        }

        public var acknowledgement: [String] { ["BV1.saved", id.uuidString] }
    }

    public func finished(with result: Result) throws -> WorkoutSession {
        guard session.id == result.id else { throw Problem.invalidResult }
        var logged = session
        logged.startedAt = Date(timeIntervalSince1970: Double(result.start))
        var remaining = steps[...]
        for row in result.rows {
            // Skipping is allowed. Replays, unknown sets and reordering are not.
            guard let index = remaining.firstIndex(where: { $0[0] == row[0] && $0[1] == row[1] })
            else { throw Problem.invalidResult }
            let step = steps[index]
            remaining = steps[(index + 1)...]
            guard (step[5] != 0 || row[3] == 0), (step[5] == 2 || row[3] >= 0)
            else { throw Problem.invalidResult }
            var set = logged.entries[row[0]].sets[row[1]]
            set.reps = row[2]
            if row[3] != step[3] {
                set.weightKg = Mass.canonical(Double(row[3]) / 100, from: units)
            }
            set.rir = row[4] < 0 ? nil : Double(row[4])
            set.isCompleted = true
            set.completedAt = Date(timeIntervalSince1970: Double(row[5]))
            logged.entries[row[0]].sets[row[1]] = set
        }
        guard !logged.completedSets.isEmpty else { throw Problem.invalidResult }
        logged = logged.finished(at: Date(timeIntervalSince1970: Double(result.end)),
                                 sessionRPE: result.rpe == 0 ? nil : Double(result.rpe))
        logged.dissolveLoneSupersets()
        return logged
    }
}
