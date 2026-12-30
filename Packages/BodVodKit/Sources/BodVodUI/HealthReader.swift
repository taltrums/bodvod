import BodVodCore
import Foundation
#if os(iOS)
import HealthKit
#endif

/// Reads sleep, HRV, resting heart rate, steps and workouts from Apple Health, on the
/// phone.
///
/// Reading asks for these five and nothing to write. Saving finished workouts is a
/// separate, opt-in switch: see ``HealthWriter``. What comes back is
/// turned into a ``HealthSnapshot`` straight away and kept in memory; none of it is
/// saved or sent anywhere. Apple Watch writes all five into Health. Garmin Connect,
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
        HealthPreferences.accessVersion = HealthPreferences.currentAccessVersion
    }

    /// Steps since step coins began, today's so far included, for coins only. Kept
    /// apart from the snapshot, which the plan reads: the count changes with every
    /// walk, and the plan shouldn't be rebuilt for it.
    static func stepsForCoins(now: Date) async -> Double? {
        #if os(iOS)
        guard isAvailable else { return nil }
        return try? await stepTotal(
            since: HealthPreferences.stepCoinsStart(now: now), store: HKHealthStore(), now: now
        )
        #else
        return nil
        #endif
    }

    /// Steps so far today, from midnight, for the line on Today. Kept apart from the
    /// snapshot for the same reason as ``stepsForCoins(now:)``.
    static func stepsToday(now: Date) async -> Double? {
        #if os(iOS)
        guard isAvailable else { return nil }
        return try? await stepTotal(
            since: Calendar.current.startOfDay(for: now), store: HKHealthStore(), now: now
        )
        #else
        return nil
        #endif
    }

    /// Everything the plan uses, as of `now`.
    static func read(now: Date) async -> HealthSnapshot? {
        #if os(iOS)
        guard isAvailable else { return nil }
        let store = HKHealthStore()
        // Each read on its own: one type that was declined, or that fails, leaves
        // the others intact.
        let nights = (try? await sleepNights(store: store, now: now)) ?? []
        let hrv = try? await recentAndBaseline(
            .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), store: store, now: now,
            nights: nights
        )
        let resting = try? await recentAndBaseline(
            .restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()),
            store: store, now: now
        )
        let steps = try? await dailySteps(store: store, now: now)
        let workouts = (try? await outsideWorkouts(store: store, now: now)) ?? []
        return HealthSnapshot(
            readAt: now,
            sleepNights: nights,
            hrvMs: hrv?.recent,
            hrvBaselineMs: hrv?.baseline,
            restingHeartRate: resting?.recent,
            restingHeartRateBaseline: resting?.baseline,
            stepsYesterday: steps?.yesterday,
            stepsBaseline: steps?.baseline,
            workouts: workouts,
            overnightHRV: hrv?.history ?? [:],
            dailyRestingHeartRate: resting?.history ?? [:],
            dailySteps: steps?.history ?? [:]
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
            HKQuantityType(.stepCount),
            HKObjectType.workoutType(),
        ]
    }

    /// Include the evening before the oldest wake day. In-bed samples can cover
    /// the entire recording, including periods awake, so only use explicit stages.
    private static func sleepNights(store: HKHealthStore, now: Date) async throws -> [SleepNight] {
        let calendar = Calendar.current
        guard let windowStart = calendar.date(
            byAdding: .day, value: -SleepNight.historyDays, to: calendar.startOfDay(for: now)
        ) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: windowStart, end: now)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate)],
            sortDescriptors: []
        )
        let samples = try await descriptor.result(for: store).compactMap { sample -> SleepSegment? in
            let stage: SleepStage
            switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
            case .asleepCore: stage = .core
            case .asleepDeep: stage = .deep
            case .asleepREM: stage = .rem
            case .asleepUnspecified: stage = .unspecified
            case .awake: stage = .awake
            default: return nil
            }
            return SleepSegment(
                start: sample.startDate, end: sample.endDate, stage: stage,
                sources: [sample.sourceRevision.source.name]
            )
        }
        return SleepNight.aggregate(samples, now: now, calendar: calendar)
    }

    /// The average over the last day, and over the 30 days before it when at least
    /// ``HealthSnapshot/minimumBaselineDays`` of them have a reading.
    private static func recentAndBaseline(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        store: HKHealthStore,
        now: Date,
        nights: [SleepNight]? = nil
    ) async throws -> (recent: Double?, baseline: Double?, history: [Date: Double]) {
        let dayAgo = now.addingTimeInterval(-24 * 3600)
        let monthAgo = dayAgo.addingTimeInterval(-30 * 24 * 3600)
        let predicate = HKQuery.predicateForSamples(withStart: monthAgo, end: now)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(identifier), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let samples = try await descriptor.result(for: store)
            .map { (date: $0.startDate, value: $0.quantity.doubleValue(for: unit)) }
            .filter { $0.date <= now && $0.value.isFinite && $0.value > 0 }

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
        let history: [Date: Double]
        if let nights {
            history = SleepNight.overnightAverages(samples, nights: nights)
        } else {
            history = Dictionary(grouping: samples) { calendar.startOfDay(for: $0.date) }
                .compactMapValues { mean($0.map(\.value)) }
        }
        return (recent: mean(recent), baseline: baseline, history: history)
    }

    /// Yesterday's steps, and the average of the 30 days before it when at least
    /// ``HealthSnapshot/minimumBaselineDays`` of them have steps. Health's daily sums
    /// count a step once when the phone and a watch both recorded it.
    private static func dailySteps(
        store: HKHealthStore, now: Date
    ) async throws -> (yesterday: Double?, baseline: Double?, history: [Date: Double]) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
              let monthBefore = calendar.date(byAdding: .day, value: -30, to: yesterday)
        else { return (nil, nil, [:]) }
        let predicate = HKQuery.predicateForSamples(withStart: monthBefore, end: today)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: predicate),
            options: .cumulativeSum,
            anchorDate: today,
            intervalComponents: DateComponents(day: 1)
        )
        let days = try await descriptor.result(for: store).statistics()
            .compactMap { day -> (start: Date, steps: Double)? in
                guard day.startDate < today,
                      let sum = day.sumQuantity()?.doubleValue(for: .count()), sum.isFinite, sum > 0 else {
                    return nil
                }
                return (start: day.startDate, steps: sum)
            }

        let last = days.first { calendar.isDate($0.start, inSameDayAs: yesterday) }?.steps
        let earlier = days.filter { $0.start < yesterday }.map(\.steps)
        let baseline = earlier.count >= HealthSnapshot.minimumBaselineDays
            ? earlier.reduce(0, +) / Double(earlier.count)
            : nil
        return (yesterday: last, baseline: baseline, history: Dictionary(days, uniquingKeysWith: max))
    }

    /// All steps from `start` to `now`, with phone and watch counted once, for coins.
    private static func stepTotal(
        since start: Date, store: HKHealthStore, now: Date
    ) async throws -> Double? {
        guard start < now else { return 0 }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: now)
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: predicate),
            options: .cumulativeSum
        )
        return try await descriptor.result(for: store)?.sumQuantity()?.doubleValue(for: .count())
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
/// like the app lock, including whether it is turned on.
enum HealthPreferences {
    static let enabledKey = "health.enabled"
    /// Whether finished workouts are saved to Apple Health. Off until turned on.
    static let savesWorkoutsKey = "health.savesWorkouts"

    static var savesWorkouts: Bool {
        get { UserDefaults.standard.bool(forKey: savesWorkoutsKey) }
        set { UserDefaults.standard.set(newValue, forKey: savesWorkoutsKey) }
    }
    private static let accessVersionKey = "health.accessVersion"
    private static let inviteShownKey = "health.inviteShown"
    private static let stepCoinsStartKey = "health.stepCoinsStart"
    private static let outsideWorkoutAnsweredDayKey = "health.outsideWorkoutAnsweredDay"

    /// Where steps start counting for coins: the start of the day this was first
    /// asked, kept from then on. Walking before it earns nothing, so a phone's years
    /// of step history don't unlock every character on the first read.
    static func stepCoinsStart(now: Date) -> Date {
        if let stored = UserDefaults.standard.object(forKey: stepCoinsStartKey) as? Date {
            return stored
        }
        let start = Calendar.current.startOfDay(for: now)
        UserDefaults.standard.set(start, forKey: stepCoinsStartKey)
        return start
    }

    /// Which set of types access was last asked for. 1 was sleep, HRV, resting heart
    /// rate and workouts; 2 added steps. Health only shows its sheet again for types
    /// it has not asked about, so a higher number here means there is something new
    /// to ask for.
    static let currentAccessVersion = 2

    /// 0 when access was never asked for. Someone who turned Health on before this
    /// was kept counts as 1.
    static var accessVersion: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: accessVersionKey)
            return stored == 0 && isEnabled ? 1 : stored
        }
        set { UserDefaults.standard.set(newValue, forKey: accessVersionKey) }
    }

    /// Whether the Apple Health invitation has been shown on this phone.
    static var inviteShown: Bool {
        get { UserDefaults.standard.bool(forKey: inviteShownKey) }
        set { UserDefaults.standard.set(newValue, forKey: inviteShownKey) }
    }
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// Whether Today's "strength workout in Health" card was answered on `date`'s day.
    /// The day is all that is kept, so nothing read from Health is stored.
    static func outsideWorkoutAnswered(on date: Date) -> Bool {
        guard let day = UserDefaults.standard.object(forKey: outsideWorkoutAnsweredDayKey) as? Date
        else { return false }
        return Calendar.current.isDate(day, inSameDayAs: date)
    }

    static func markOutsideWorkoutAnswered(on date: Date) {
        UserDefaults.standard.set(
            Calendar.current.startOfDay(for: date), forKey: outsideWorkoutAnsweredDayKey
        )
    }

    static func removeLegacyWorkoutIdentifiers() {
        UserDefaults.standard.removeObject(forKey: "health.answeredWorkouts")
    }
}

/// Saves finished workouts to Apple Health as Strength Training, when that is turned on.
///
/// Only the activity type and the start and end times go in, tagged with the workout's
/// id so it is never saved twice. Other apps the person lets read workouts from Health,
/// like the Meta AI app, can then show them. BodVod's own reading leaves these out, so
/// they never come back as an "outside" workout.
enum HealthWriter {
    /// Show Health's sheet asking to save workouts. Like reading, Health never says
    /// what was allowed: a save that fails later is how a refusal shows up.
    static func requestAccess() async throws {
        #if os(iOS)
        try await HKHealthStore().requestAuthorization(
            toShare: [HKObjectType.workoutType()], read: Set<HKObjectType>()
        )
        #endif
    }

    /// Save one finished workout. Failures are quiet: the workout is safe in BodVod's
    /// history either way.
    static func save(_ session: WorkoutSession) async {
        #if os(iOS)
        guard HKHealthStore.isHealthDataAvailable(), let end = session.endedAt,
              end > session.startedAt
        else { return }
        let store = HKHealthStore()
        guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
            return
        }
        let id = session.id.uuidString
        // Already there, from an earlier try: leave it.
        let existing = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForObjects(
                withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id]
            ))],
            sortDescriptors: [],
            limit: 1
        )
        if let found = try? await existing.result(for: store), !found.isEmpty { return }

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        do {
            try await builder.beginCollection(at: session.startedAt)
            try await builder.addMetadata([HKMetadataKeyExternalUUID: id])
            try await builder.endCollection(at: end)
            _ = try await builder.finishWorkout()
        } catch {
            builder.discardWorkout()
        }
        #endif
    }
}
