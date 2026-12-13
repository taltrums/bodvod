import Foundation

/// What Apple Health had to say, read on the phone a moment ago.
///
/// Optional in every part. Someone with an Apple Watch has all of it; someone whose
/// Fitbit, Garmin or WHOOP shares into Apple Health has some of it (Google Health,
/// for Fitbit and Pixel Watch, shares sleep, heart rate and workouts but not HRV;
/// Garmin Connect shares sleep and workouts but not HRV or resting heart rate; WHOOP
/// shares sleep, resting heart rate and workouts but not HRV); someone with no
/// wearable has none of it.
/// Each signal is used only when it is there.
///
/// Never saved. ``UserProfile/health`` holds it in memory only, it is left out of
/// the profile's coding keys, and it is read again each time the app opens. Health
/// stays the one place this data lives.
public struct HealthSnapshot: Sendable, Hashable {
    /// When it was read. The readiness suggestion only applies on this day.
    public var readAt: Date
    /// Time asleep in the night ending this morning, across every source, with
    /// overlaps counted once.
    public var sleepHours: Double?
    /// Main sleep sessions by wake day, newest first. A missing day has no entry.
    public var sleepNights: [SleepNight]
    /// Optional measurements by local day. Only the overnight HRV is sleep-specific.
    public var overnightHRV: [Date: Double]
    public var dailyRestingHeartRate: [Date: Double]
    public var dailySteps: [Date: Double]
    /// Heart rate variability (SDNN) over the last day, in milliseconds.
    public var hrvMs: Double?
    /// Average of the 30 days before, for comparison. Only set with at least a
    /// week of readings, since a handful of days is not a usual.
    public var hrvBaselineMs: Double?
    /// Resting heart rate over the last day, in beats per minute.
    public var restingHeartRate: Double?
    /// Average of the 30 days before, under the same rule as ``hrvBaselineMs``.
    public var restingHeartRateBaseline: Double?
    /// Steps yesterday, from midnight to midnight, with phone and watch counted once.
    public var stepsYesterday: Double?
    /// Average daily steps over the 30 days before yesterday, under the same rule
    /// as ``hrvBaselineMs``.
    public var stepsBaseline: Double?
    /// Workouts from the last week recorded by anything other than BodVod: the
    /// Workout app on Apple Watch, Google Health, Garmin Connect, WHOOP, Strava and
    /// the like.
    public var workouts: [OutsideWorkout]

    public init(
        readAt: Date,
        sleepHours: Double? = nil,
        sleepNights: [SleepNight] = [],
        hrvMs: Double? = nil,
        hrvBaselineMs: Double? = nil,
        restingHeartRate: Double? = nil,
        restingHeartRateBaseline: Double? = nil,
        stepsYesterday: Double? = nil,
        stepsBaseline: Double? = nil,
        workouts: [OutsideWorkout] = [],
        overnightHRV: [Date: Double] = [:],
        dailyRestingHeartRate: [Date: Double] = [:],
        dailySteps: [Date: Double] = [:]
    ) {
        self.readAt = readAt
        self.sleepNights = sleepNights
        self.sleepHours = sleepHours ?? sleepNights.first {
            Calendar.current.isDate($0.day, inSameDayAs: readAt)
        }?.hours
        self.hrvMs = hrvMs
        self.hrvBaselineMs = hrvBaselineMs
        self.restingHeartRate = restingHeartRate
        self.restingHeartRateBaseline = restingHeartRateBaseline
        self.stepsYesterday = stepsYesterday
        self.stepsBaseline = stepsBaseline
        self.workouts = workouts
        self.overnightHRV = overnightHRV
        self.dailyRestingHeartRate = dailyRestingHeartRate
        self.dailySteps = dailySteps
    }

    /// Whether anything at all came back. Nothing comes back when access was
    /// declined, which Health does not reveal, or when nothing is recorded.
    public var isEmpty: Bool {
        sleepHours == nil && sleepNights.isEmpty && hrvMs == nil && restingHeartRate == nil
            && stepsYesterday == nil && workouts.isEmpty && overnightHRV.isEmpty
            && dailyRestingHeartRate.isEmpty && dailySteps.isEmpty
    }

    /// How long a baseline has to cover, in days of readings, to be used.
    public static let minimumBaselineDays = 7
    /// How far back workouts are read. Anything older has faded from every
    /// recovery curve.
    public static let workoutLookbackDays = 7
    /// Below this, Today asks whether you would rather make it a rest day. The
    /// generated plan is already lighter; the prompt leaves the choice to you.
    public static let veryShortSleepHours = 5.0

    /// A usable sleep reading below which Today offers a rest day.
    public var hasVeryShortSleep: Bool {
        guard let sleepHours, sleepHours.isFinite, sleepHours > 0 else { return false }
        return sleepHours < Self.veryShortSleepHours
    }
}

/// A workout recorded by another app or device, as it shows up in Apple Health.
///
/// Only the activity type and the times: Health does not carry exercises or sets for
/// a strength workout, whichever device recorded it.
public struct OutsideWorkout: Sendable, Hashable, Identifiable {
    /// Health's own identifier, so a dismissed prompt stays dismissed.
    public let id: UUID
    public let kind: OutsideWorkoutKind
    public let start: Date
    public let end: Date
    /// The app or device that recorded it, such as "Garmin Connect", as Health
    /// names it.
    public let source: String

    public init(id: UUID = UUID(), kind: OutsideWorkoutKind, start: Date, end: Date, source: String) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = max(end, start)
        self.source = source
    }

    public var minutes: Double {
        end.timeIntervalSince(start) / 60
    }

    /// Whether this is the same workout as one logged in BodVod: a watch recording
    /// while you log on the phone. Ten minutes of slack each side, for a watch
    /// started in the changing room.
    public func overlaps(_ session: WorkoutSession) -> Bool {
        let slack: TimeInterval = 10 * 60
        let sessionEnd = session.endedAt ?? session.startedAt
        return start < sessionEnd.addingTimeInterval(slack)
            && end > session.startedAt.addingTimeInterval(-slack)
    }
}

/// The handful of activity groups that load muscles differently.
public enum OutsideWorkoutKind: String, Sendable, Hashable, CaseIterable {
    case running, hiking, cycling, swimming, rowing, intervals, sport, strength, other
    /// Walking well beyond your usual day, worked out from steps rather than recorded
    /// as a workout. See ``HealthSnapshot/extraWalking``.
    case extraWalking

    public var displayName: String {
        switch self {
        case .running: "run"
        case .hiking: "hike"
        case .cycling: "ride"
        case .swimming: "swim"
        case .rowing: "row"
        case .intervals: "interval workout"
        case .sport: "sports session"
        case .strength: "strength workout"
        case .other: "workout"
        case .extraWalking: "of extra walking"
        }
    }

    /// Roughly what half an hour of this costs each muscle, in working sets.
    ///
    /// Rough by design: Health knows the activity and how long, not how hard or which
    /// muscles. A half-hour run counts about like a set and a half of leg work, which
    /// shades the plan away from heavy legs the next day without ruling them out. A
    /// strength workout from another app counts on the whole body only, because
    /// nothing says what it trained.
    public var muscleSetsPerHalfHour: [Muscle: Double] {
        switch self {
        case .running:
            [.quads: 1.5, .calves: 1.5, .hamstrings: 1.0, .glutes: 1.0]
        case .hiking:
            [.quads: 0.75, .glutes: 0.75, .calves: 0.75]
        case .cycling:
            [.quads: 1.5, .glutes: 0.75, .hamstrings: 0.5, .calves: 0.5]
        case .swimming:
            [.lats: 1.0, .upperBack: 0.5, .frontDelts: 0.5, .triceps: 0.5]
        case .rowing:
            [.lats: 1.0, .upperBack: 1.0, .quads: 0.75, .glutes: 0.5,
             .hamstrings: 0.5, .biceps: 0.5]
        case .intervals:
            [.quads: 0.75, .glutes: 0.75]
        case .sport:
            [.quads: 0.75, .calves: 0.75, .hamstrings: 0.5]
        case .extraWalking:
            [.calves: 0.5, .quads: 0.25, .glutes: 0.25]
        case .strength, .other:
            [:]
        }
    }

    /// The same, for whole-body fatigue.
    public var systemicSetsPerHalfHour: Double {
        switch self {
        case .running, .intervals, .strength: 1.5
        case .rowing: 1.25
        case .cycling, .swimming, .sport: 1.0
        case .hiking: 0.5
        case .other, .extraWalking: 0.25
        }
    }
}

extension OutsideWorkout {
    /// Set-equivalents, before decay, for a muscle or the whole body. Capped at
    /// 90 minutes' worth, so a long day out does not count as a week of training.
    func load(perHalfHour rate: Double) -> Double {
        guard rate > 0, minutes.isFinite, minutes > 0 else { return 0 }
        return rate * min(minutes, 90) / 30
    }
}

// MARK: Readiness

/// What the sleep and heart readings suggest about today, in the check-in's terms.
public struct HealthReadiness: Sendable, Hashable {
    /// 1 (wrecked) to 5 (great), like ``ReadinessReport/feeling``.
    public let feeling: Int
    /// Each reading that counted, in plain words: "5 h 40 min asleep".
    public let reasons: [String]

    /// The fatigue multiplier uses half the effect your own answer would have.
    /// A reading is a guess about how you feel; you are the one who knows. Rough
    /// readings also make the prescription lighter until you check in.
    public var fatigueMultiplier: Double {
        let full = ReadinessReport(day: Date(), feeling: feeling).fatigueMultiplier
        return 1 + (full - 1) * 0.5
    }

    public var displayName: String {
        ReadinessReport(day: Date(), feeling: feeling).displayName
    }

    /// A lighter plan for a health-inferred rough day, including when training
    /// history is too new for the fatigue multiplier to change exercise selection.
    public var workingSetReduction: Int {
        switch feeling {
        case 1: 2
        case 2: 1
        default: 0
        }
    }

    /// Keep a little more effort in reserve when Health suggests a rough day.
    public var rirIncrease: Double {
        feeling <= 2 ? 1 : 0
    }
}

extension HealthSnapshot {
    /// A suggested check-in answer from sleep, HRV and resting heart rate, or `nil`
    /// when none of them was recorded.
    ///
    /// Starts at Normal. Short sleep, HRV well under your usual, or a resting heart
    /// rate well over it each take a step down, at most two in all. A full night
    /// with nothing else pointing down steps up once.
    public var readiness: HealthReadiness? {
        var down = 0
        var up = false
        var reasons: [String] = []

        if let sleep = sleepHours, sleep.isFinite, sleep > 0 {
            reasons.append("\(Self.duration(hours: sleep)) asleep")
            if sleep < 5 {
                down += 2
            } else if sleep < 6 {
                down += 1
            } else if sleep >= 7.5 {
                up = true
            }
        }
        if let hrv = hrvMs, let baseline = hrvBaselineMs, hrv > 0, baseline > 0 {
            let ratio = hrv / baseline
            if ratio < 0.85 {
                down += 1
                reasons.append("HRV lower than your usual")
            } else if ratio >= 1.05 {
                reasons.append("HRV at or above your usual")
            } else {
                reasons.append("HRV around your usual")
            }
        }
        if let resting = restingHeartRate, let baseline = restingHeartRateBaseline,
           resting > 0, baseline > 0 {
            if resting - baseline >= 5 {
                down += 1
                reasons.append("resting heart rate higher than usual")
            } else {
                reasons.append("resting heart rate around your usual")
            }
        }

        guard !reasons.isEmpty else { return nil }
        let feeling = down > 0 ? 3 - min(down, 2) : (up ? 4 : 3)
        return HealthReadiness(feeling: feeling, reasons: reasons)
    }

    /// "7 h 20 min".
    public static func duration(hours: Double) -> String {
        let minutes = Int((hours * 60).rounded())
        let h = minutes / 60
        let m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// How far over your usual day yesterday's steps have to be before they count.
    public static let extraStepsThreshold = 5_000.0
    /// Roughly a minute of brisk walking.
    static let stepsPerMinute = 100.0

    /// Yesterday's walking beyond your usual, as an outside workout ending at midnight,
    /// or `nil` when it was an ordinary day or there is no usual to compare with.
    ///
    /// Only the extra counts: your everyday walking is already part of how you
    /// recover. A day with 10,000 more steps than usual counts at most like 90
    /// minutes of it, which is about a set and a half of calf work and less for the
    /// thighs: enough to shade the plan, not to change it.
    public var extraWalking: OutsideWorkout? {
        guard let steps = stepsYesterday, let usual = stepsBaseline,
              steps.isFinite, usual.isFinite, usual > 0
        else { return nil }
        let extra = steps - usual
        guard extra >= Self.extraStepsThreshold else { return nil }
        let end = Calendar.current.startOfDay(for: readAt)
        let minutes = extra / Self.stepsPerMinute
        return OutsideWorkout(
            id: Self.extraWalkingID,
            kind: .extraWalking,
            start: end.addingTimeInterval(-minutes * 60),
            end: end,
            source: "your steps"
        )
    }

    /// One reading holds one day of steps, so a fixed id is enough.
    private static let extraWalkingID = UUID(uuidString: "5E1F0000-0000-4000-8000-000000057E95")!

    /// Workouts that BodVod did not log, so counting them does not count a session
    /// twice.
    public func unlogged(given sessions: [WorkoutSession]) -> [OutsideWorkout] {
        workouts.filter { workout in !sessions.contains { workout.overlaps($0) } }
    }

    /// A strength workout from today that is not in BodVod, to ask about: most
    /// recent first, at least ten minutes long, and not already answered.
    public func strengthWorkoutToAsk(
        about day: Date,
        sessions: [WorkoutSession],
        answered: Set<UUID>
    ) -> OutsideWorkout? {
        let calendar = Calendar.current
        return unlogged(given: sessions)
            .filter {
                $0.kind == .strength && $0.minutes >= 10
                    && calendar.isDate($0.start, inSameDayAs: day)
                    && !answered.contains($0.id)
            }
            .max { $0.start < $1.start }
    }
}

extension UserProfile {
    /// A manual correction takes priority for its wake day only. Keep the original
    /// Health reading intact so removing the correction immediately restores it.
    public func readinessInputs(on date: Date) -> HealthSnapshot? {
        let calendar = Calendar.current
        let reading = health.flatMap { calendar.isDate($0.readAt, inSameDayAs: date) ? $0 : nil }
        guard let manual = lifestyleEntries.entry(on: date)?.manualSleep else {
            return reading
        }
        var inputs = reading ?? HealthSnapshot(readAt: date)
        inputs.sleepHours = manual.hours
        return inputs
    }

    public func healthReadiness(on date: Date) -> HealthReadiness? {
        readinessInputs(on: date)?.readiness
    }
}
