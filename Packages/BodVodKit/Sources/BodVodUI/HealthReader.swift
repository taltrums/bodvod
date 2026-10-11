import BodVodCore
import Foundation
#if os(iOS)
import HealthKit
#endif

/// Reads sleep, HRV, resting heart rate and workouts from Apple Health, on the phone.
///
/// Read-only: BodVod asks to read these four and to write nothing. What comes back is
/// turned into a ``HealthSnapshot`` straight away and kept in memory; none of it is
/// saved or sent anywhere. Apple Watch writes all four into Health. Garmin Connect,
/// WHOOP and other apps write what they choose to share, so their data arrives the
/// same way with nothing to connect in BodVod.
///
/// iOS only. Elsewhere, including the macOS demo, Health is reported as unavailable.
enum HealthReader {
    static var isAvailable: Bool {
        #if os(iOS)
        return HKHealthStore.isHealthDataAvailable()
        #else
        return false
        #endif
    }

    /// Show Health's own permission sheet. Health never says what was allowed, so this
    /// only reports whether the sheet could be shown; an empty read later is how a
    /// declined type shows up.
    static func requestAccess() async throws {
        #if os(iOS)
        let store = HKHealthStore()
        try await store.requestAuthorization(toShare: Set<HKSampleType>(), read: readTypes)
        #endif
    }

    /// Everything the plan uses, as of `now`.
    static func read(now: Date) async -> HealthSnapshot? {
        #if os(iOS)
        guard isAvailable else { return nil }
        let store = HKHealthStore()
        // Each read on its own: one type that was declined, or that fails, leaves
        // the others intact.
        let sleep = try? await sleepHours(store: store, now: now)
        let hrv = try? await recentAndBaseline(
            .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), store: store, now: now
        )
        let resting = try? await recentAndBaseline(
            .restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()),
            store: store, now: now
        )
        let workouts = (try? await outsideWorkouts(store: store, now: now)) ?? []
        return HealthSnapshot(
            readAt: now,
            sleepHours: sleep,
            hrvMs: hrv?.recent,
            hrvBaselineMs: hrv?.baseline,
            restingHeartRate: resting?.recent,
            restingHeartRateBaseline: resting?.baseline,
            workouts: workouts
        )
        #else
        return nil
        #endif
    }

    #if os(iOS)
    private static var readTypes: Set<HKObjectType> {
        [
            HKCategoryType(.sleepAnalysis),
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.restingHeartRate),
            HKObjectType.workoutType(),
        ]
    }

    /// Time asleep from 6 pm yesterday until now. Two sources recording the same
    /// night (a watch and a ring, say) overlap, so the intervals are merged and
    /// each minute is counted once.
    private static func sleepHours(store: HKHealthStore, now: Date) async throws -> Double? {
        let calendar = Calendar.current
        let windowStart = calendar.startOfDay(for: now).addingTimeInterval(-6 * 3600)
        let predicate = HKQuery.predicateForSamples(withStart: windowStart, end: now)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let asleep = HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue)
        let intervals = try await descriptor.result(for: store)
            .filter { asleep.contains($0.value) }
            .map { (start: max($0.startDate, windowStart), end: min($0.endDate, now)) }
            .filter { $0.end > $0.start }
            .sorted { $0.start < $1.start }

        var total: TimeInterval = 0
        var current: (start: Date, end: Date)?
        for interval in intervals {
            if let open = current, interval.start <= open.end {
                current = (open.start, max(open.end, interval.end))
            } else {
                if let open = current { total += open.end.timeIntervalSince(open.start) }
                current = interval
            }
        }
        if let open = current { total += open.end.timeIntervalSince(open.start) }
        return total > 0 ? total / 3600 : nil
    }

    /// The average over the last day, and over the 30 days before it when at least
    /// ``HealthSnapshot/minimumBaselineDays`` of them have a reading.
    private static func recentAndBaseline(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        store: HKHealthStore,
        now: Date
    ) async throws -> (recent: Double?, baseline: Double?) {
        let dayAgo = now.addingTimeInterval(-24 * 3600)
        let monthAgo = dayAgo.addingTimeInterval(-30 * 24 * 3600)
        let predicate = HKQuery.predicateForSamples(withStart: monthAgo, end: now)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(identifier), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let samples = try await descriptor.result(for: store)
            .map { (date: $0.startDate, value: $0.quantity.doubleValue(for: unit)) }
            .filter { $0.value.isFinite && $0.value > 0 }

        let recent = samples.filter { $0.date >= dayAgo }.map(\.value)
        let earlier = samples.filter { $0.date < dayAgo }
        let calendar = Calendar.current
        let days = Set(earlier.map { calendar.startOfDay(for: $0.date) })

        func mean(_ values: [Double]) -> Double? {
            values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        let baseline = days.count >= HealthSnapshot.minimumBaselineDays
            ? mean(earlier.map(\.value))
            : nil
        return (recent: mean(recent), baseline: baseline)
    }

    /// The last week's workouts from every source but BodVod itself.
    private static func outsideWorkouts(store: HKHealthStore, now: Date) async throws -> [OutsideWorkout] {
        let start = now.addingTimeInterval(
            -Double(HealthSnapshot.workoutLookbackDays) * 24 * 3600
        )
        let predicate = HKQuery.predicateForSamples(withStart: start, end: now)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]
        )
        let own = Bundle.main.bundleIdentifier
        return try await descriptor.result(for: store).compactMap { (workout: HKWorkout) -> OutsideWorkout? in
            let source = workout.sourceRevision.source
            guard source.bundleIdentifier != own,
                  let kind = kind(of: workout.workoutActivityType)
            else { return nil }
            return OutsideWorkout(
                id: workout.uuid,
                kind: kind,
                start: workout.startDate,
                end: workout.endDate,
                source: source.name
            )
        }
    }

    /// Walking is left out: it is everyday movement, not training to recover from.
    private static func kind(of type: HKWorkoutActivityType) -> OutsideWorkoutKind? {
        switch type {
        case .walking:
            return nil
        case .running:
            return .running
        case .hiking:
            return .hiking
        case .cycling, .elliptical:
            return .cycling
        case .swimming:
            return .swimming
        case .rowing:
            return .rowing
        case .highIntensityIntervalTraining, .crossTraining, .mixedCardio, .stairClimbing,
             .boxing, .kickboxing, .martialArts:
            return .intervals
        case .soccer, .basketball, .tennis, .americanFootball, .rugby, .hockey,
             .volleyball, .badminton, .squash, .racquetball:
            return .sport
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining:
            return .strength
        default:
            return .other
        }
    }
    #endif
}

/// Settings for Apple Health that belong to this phone rather than to your training,
/// like the app lock: whether it is turned on, and which workouts Today has already
/// asked about.
enum HealthPreferences {
    static let enabledKey = "health.enabled"
    private static let answeredKey = "health.answeredWorkouts"
    /// Enough for weeks of workouts; older ones fall out of the read window anyway.
    private static let answeredLimit = 50

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// Oldest first.
    static var answeredWorkouts: [UUID] {
        let stored = UserDefaults.standard.stringArray(forKey: answeredKey) ?? []
        return stored.compactMap(UUID.init(uuidString:))
    }

    static func save(answered: [UUID]) {
        UserDefaults.standard.set(
            answered.suffix(answeredLimit).map(\.uuidString), forKey: answeredKey
        )
    }
}
