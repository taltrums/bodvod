import Foundation

/// How you say you feel today.
///
/// The app measures nothing about your body. Unless Apple Health is turned on it has
/// no access to sleep, resting heart rate or HRV, and it never knows about illness or
/// medical history. So the fatigue model is an *inference* from your training, and
/// this is the main channel through which reality can correct it. Apple Health only
/// suggests an answer here (``HealthSnapshot/readiness``); yours replaces it.
///
/// One question, five answers, asked once a day and never required. A wellness
/// questionnaire with eight sliders gets filled in honestly for a week and then
/// ignored, which is worse than not asking: the model would keep consuming stale input
/// and trusting it.
public struct ReadinessReport: Codable, Sendable, Hashable, Identifiable {
    /// Start of the day this describes, so there is exactly one report per date.
    public let day: Date
    /// 1 (wrecked) to 5 (great). 3 is normal.
    public let feeling: Int
    /// Set when you have decided today is a rest day. The generator respects it
    /// outright rather than scoring around it.
    public let isRestDay: Bool
    /// Optional free text — "slept badly", "cold coming on".
    public let note: String?

    public var id: Date { day }

    public init(day: Date, feeling: Int, isRestDay: Bool = false, note: String? = nil) {
        self.day = Calendar.current.startOfDay(for: day)
        self.feeling = min(max(feeling, 1), 5)
        self.isRestDay = isRestDay
        self.note = note
    }
}

extension ReadinessReport {
    enum CodingKeys: String, CodingKey {
        case day, feeling, isRestDay, note
    }

    /// Decodes through the memberwise initialiser, so the day is normalised and the
    /// feeling clamped on the way in.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            day: try c.decode(Date.self, forKey: .day),
            feeling: try c.decodeIfPresent(Int.self, forKey: .feeling) ?? 3,
            isRestDay: try c.decodeIfPresent(Bool.self, forKey: .isRestDay) ?? false,
            note: try c.decodeIfPresent(String.self, forKey: .note)
        )
    }

    public var displayName: String {
        switch feeling {
        case 1: "Wrecked"
        case 2: "Rough"
        case 3: "Normal"
        case 4: "Good"
        default: "Great"
        }
    }

    public var symbolName: String {
        switch feeling {
        case 1: "battery.0percent"
        case 2: "battery.25percent"
        case 3: "battery.50percent"
        case 4: "battery.75percent"
        default: "battery.100percent"
        }
    }

    /// Multiplier applied to accumulated fatigue before it is saturated.
    ///
    /// Above 1 makes the model treat you as more fatigued than your training log alone
    /// implies — which is the point: if you slept four hours or are fighting something
    /// off, the sets you did two days ago cost you more than they normally would, and
    /// nothing in the log can know that.
    ///
    /// The range is deliberately modest. A self-report is noisy, and one bad morning
    /// should shade the plan rather than rewrite it — you can say you feel wrecked and
    /// still be handed a session, just an easier one. Declaring a rest day is the
    /// mechanism for "not today", and it is separate for exactly that reason.
    public var fatigueMultiplier: Double {
        switch feeling {
        case 1: 1.60
        case 2: 1.30
        case 3: 1.00
        case 4: 0.90
        default: 0.85
        }
    }

    /// Working sets to remove from each generated exercise on a low-readiness day.
    ///
    /// Scaling fatigue inferred from training history cannot change a cold-start
    /// plan: with no logged sets, there is no fatigue for the multiplier to scale.
    /// This direct adjustment makes a poor self-report change the prescribed work
    /// too, while the generator keeps at least one working set per exercise.
    public var workingSetReduction: Int {
        switch feeling {
        case 1: 2
        case 2: 1
        default: 0
        }
    }

    /// Reps in reserve to add to every prescribed set on a low-readiness day.
    ///
    /// Fewer sets alone still asked for the same effort on each one — the same
    /// distance from failure on a morning you said you felt rough. One more rep in
    /// reserve keeps the weight (and your groove on the lift) while taking the edge
    /// off every set, which is how autoregulation by effort is meant to work.
    public var rirIncrease: Double {
        switch feeling {
        case 1, 2: 1
        default: 0
        }
    }

    /// Whether this report says anything the model would not have assumed anyway.
    public var isNeutral: Bool {
        feeling == 3 && !isRestDay
    }
}

extension Array where Element == ReadinessReport {
    /// The report for a given day, if one was filed.
    public func report(on date: Date) -> ReadinessReport? {
        let day = Calendar.current.startOfDay(for: date)
        return first { $0.day == day }
    }

    /// Replace or insert a report, keeping one per day and the most recent
    /// ``ReadinessReport/retentionDays`` days.
    ///
    /// Bounded because these ride along inside `UserProfile`, which is written on every
    /// settings change — an unbounded history would grow that record forever for data
    /// nothing looks at after a month.
    public func upserting(_ report: ReadinessReport) -> [ReadinessReport] {
        var kept = filter { $0.day != report.day }
        kept.append(report)
        kept.sort { $0.day > $1.day }
        return Array(kept.prefix(ReadinessReport.retentionDays))
    }
}

extension ReadinessReport {
    /// How many daily reports are kept.
    public static let retentionDays = 60
}
