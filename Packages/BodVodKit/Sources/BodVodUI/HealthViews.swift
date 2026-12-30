import BodVodCore
import SwiftUI

// MARK: - Settings

/// Turning Apple Health on or off, and what it said when last read.
struct HealthSettings: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @AppStorage(HealthPreferences.enabledKey) private var isOn = false
    @AppStorage(HealthPreferences.savesWorkoutsKey) private var savesWorkouts = false
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gutter) {
            VStack(alignment: .leading, spacing: 8) {
                SettingsGroupTitle(title: "Apple Health")
                caption(
                    "Optional. BodVod can read your sleep, heart rate variability (HRV), "
                        + "resting heart rate, steps and workouts from Apple Health to adjust "
                        + "the plan. Apple Watch records all of these. Fitbit, Garmin, WHOOP and "
                        + "other apps add what they share with Apple Health; see Works with, "
                        + "below."
                )
                caption(
                    "BodVod uses readings in memory for planning, sleep trends, habit comparisons "
                        + "and step rewards. You can log habits and sleep by hand, too."
                )

                if isOn {
                    HStack(spacing: 8) {
                        Button("Read again") {
                            Task {
                                isWorking = true
                                if model.asksForNewHealthAccess {
                                    // Turned on before steps were read: ask for them.
                                    await model.connectAppleHealth()
                                } else {
                                    await model.refreshHealth()
                                }
                                isWorking = false
                            }
                        }
                        .buttonStyle(.secondary)
                        Button("Turn off") {
                            model.disconnectAppleHealth()
                        }
                        .buttonStyle(.secondary)
                    }
                    .disabled(isWorking)
                } else {
                    Button {
                        Task {
                            isWorking = true
                            await model.connectAppleHealth()
                            isWorking = false
                        }
                    } label: {
                        Label("Use Apple Health", systemImage: "heart.text.square")
                    }
                    .buttonStyle(.primary)
                    .disabled(isWorking)
                }
            }
            .card(padding: 12)

            if model.isAppleHealthAvailable {
                saveWorkoutsCard
            }

            sources

            if isOn {
                readings
                VStack(alignment: .leading, spacing: 8) {
                    SettingsGroupTitle(title: "How it is used")
                    caption(
                        "Sleep, HRV and resting heart rate suggest an answer for the daily "
                            + "check-in. Without a check-in, a rough health reading makes the "
                            + "plan shorter and easier, while its fatigue estimate uses half "
                            + "the suggested effect. Your own answer always replaces it."
                    )
                    caption(
                        "Under five hours of recorded sleep, Today asks whether you would "
                            + "prefer a rest day. You can keep the lighter plan instead."
                    )
                    caption(
                        "Runs, rides and other workouts that BodVod didn't log count toward "
                            + "recovery, so the next plan may go easier on the muscles they "
                            + "used. These are rough estimates from the activity and its length."
                    )
                    caption(
                        "A day with a lot more steps than usual counts a little toward leg "
                            + "recovery too. Only the steps beyond your usual day count."
                    )
                    caption(
                        "Every 10,000 steps also earns a coin for unlocking characters, "
                            + "counted from the day step coins started."
                    )
                    caption(
                        "When a strength workout from today isn't in BodVod, Today asks whether "
                            + "it was today's plan. Apple Health doesn't say which exercises or "
                            + "sets were done, so you check them before saving."
                    )
                    caption(
                        "To remove BodVod's access, open the Health app, then Sharing, then "
                            + "Apps. Turning it off here stops BodVod reading."
                    )
                }
                .card(padding: 12)
            }
        }
    }

    /// Saving finished workouts to Apple Health: separate from reading, and off until
    /// turned on.
    private var saveWorkoutsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Save workouts to Apple Health", isOn: Binding(
                get: { savesWorkouts },
                set: { on in
                    Task {
                        isWorking = true
                        savesWorkouts = await model.setSavesWorkoutsToHealth(on)
                        isWorking = false
                    }
                }
            ))
            .font(Theme.body)
            .disabled(isWorking)
            caption(
                "Each workout you finish is saved to Apple Health as Strength Training, "
                    + "with its start and end time. Exercises, sets and weights stay in BodVod. "
                    + "Apps you let read workouts from Apple Health, such as the Meta AI app, "
                    + "can then show them."
            )
        }
        .card(padding: 12)
    }

    /// Where each kind of wearable's data comes from, and what reaches Apple Health.
    /// None of them needs anything set up in BodVod.
    private var sources: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: "Works with")
            ForEach(HealthSource.all) { source in
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    caption(source.detail)
                }
            }
        }
        .card(padding: 12)
    }

    @ViewBuilder private var readings: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: "Last read")
            if let health = model.healthReading, !health.isEmpty {
                reading("Sleep last night", health.sleepHours.map(HealthSnapshot.duration(hours:)))
                reading("HRV", comparison(health.hrvMs, "ms", usual: health.hrvBaselineMs))
                reading(
                    "Resting heart rate",
                    comparison(health.restingHeartRate, "bpm", usual: health.restingHeartRateBaseline)
                )
                reading("Steps yesterday", steps(health.stepsYesterday, usual: health.stepsBaseline))
                let workouts = model.countedOutsideWorkouts
                reading(
                    "Other workouts, last 7 days",
                    workouts.isEmpty ? "None" : "\(workouts.count)"
                )
                ForEach(workouts.prefix(5)) { workout in
                    Text(line(for: workout))
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                }
                if let suggestion = model.todayHealthReadiness {
                    caption("Today's check-in suggestion: \(suggestion.displayName.lowercased()).")
                }
            } else {
                caption(
                    "Nothing came back. Apple Health may have nothing recorded yet, or access "
                        + "to some types may be off in the Health app under Sharing, then Apps."
                )
            }
        }
        .card(padding: 12)
    }

    private func reading(_ title: String, _ value: String?) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            Spacer()
            Text(value ?? "Not recorded")
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(
                    value == nil ? Theme.inkMuted.resolve(scheme) : Theme.inkPrimary.resolve(scheme)
                )
        }
    }

    private func line(for workout: OutsideWorkout) -> String {
        let minutes = Int(workout.minutes.rounded())
        let when = workout.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        return "\(minutes) min \(workout.kind.displayName), \(when), from \(workout.source)"
    }

    private func comparison(_ value: Double?, _ unit: String, usual: Double?) -> String? {
        guard let value else { return nil }
        let now = Int(value.rounded())
        guard let usual else { return "\(now) \(unit)" }
        return "\(now) \(unit) (usual \(Int(usual.rounded())))"
    }

    private func steps(_ value: Double?, usual: Double?) -> String? {
        guard let value else { return nil }
        let now = Int(value.rounded()).formatted()
        guard let usual else { return now }
        return "\(now) (usual \(Int(usual.rounded()).formatted()))"
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A wearable whose data can reach BodVod through Apple Health.
private struct HealthSource: Identifiable {
    let name: String
    let detail: String
    var id: String { name }

    /// What each one shares, as its maker documents it. Each line says what is
    /// missing, so an empty reading in Last read is not a surprise.
    static let all: [HealthSource] = [
        HealthSource(
            name: "Apple Watch",
            detail: "Turn on Track Sleep with Apple Watch and wear it to bed. Allow BodVod to read Sleep in Apple Health."
        ),
        HealthSource(
            name: "iPhone",
            detail: "Counts your steps while you carry it. Nothing to turn on."
        ),
        HealthSource(
            name: "Fitbit and Pixel Watch",
            detail: "In the Google Health app (version 5.05 or later), open Connections, "
                + "then Apps and services, and add Apple Health. Shares sleep, heart rate "
                + "and workouts, but not HRV."
        ),
        HealthSource(
            name: "Garmin",
            detail: "In Garmin Connect, turn on Apple Health under Connected Apps. Shares "
                + "sleep, steps and workouts. Open Garmin Connect to sync, then read again here."
        ),
        HealthSource(
            name: "WHOOP",
            detail: "In the WHOOP app, turn on Apple Health under its integrations. "
                + "Shares sleep, resting heart rate and workouts, but not HRV."
        ),
    ]
}

// MARK: - Invitation

/// The one-time invitation to use Apple Health, or, for someone who turned it on
/// before BodVod read steps, to allow steps too. Either way it is shown once and is
/// easy to say no to; Settings has the same switch.
struct HealthInviteView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    /// Health is already on and only steps are new.
    let asksForSteps: Bool
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Image(systemName: "heart.text.square.fill")
                        .scaledFont(40)
                        .foregroundStyle(Theme.accentInk.resolve(scheme))

                    Text(asksForSteps ? "Add your steps?" : "Use Apple Health?")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))

                    paragraph(intro)
                    point("moon.zzz", "Sleep, HRV and resting heart rate",
                          "See 30 days of sleep and compare habits with recovery. A short night can make the plan lighter.")
                    point("figure.walk", "Steps",
                          "Extra walking counts toward leg recovery, and steps earn coins for character rewards.")
                    if !asksForSteps {
                        point("figure.run", "Other workouts",
                              "Runs, rides and sessions from a watch count toward recovery.")
                    }
                    footnote(
                        "Read on this phone only. BodVod saves none of it, sends nothing, "
                            + "and writes nothing to Apple Health unless you turn on saving "
                            + "workouts in Settings. Apple Health asks next "
                            + "which types to allow."
                    )

                    Button {
                        Task {
                            isWorking = true
                            await model.connectAppleHealth()
                            isWorking = false
                            dismiss()
                        }
                    } label: {
                        Label(
                            asksForSteps ? "Allow steps" : "Use Apple Health",
                            systemImage: "heart.text.square"
                        )
                    }
                    .buttonStyle(.primary)
                    .disabled(isWorking)

                    footnote(
                        "BodVod won't ask again. You can change this any time in "
                            + "Settings, Profile, Apple Health."
                    )
                }
                .padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not now") { dismiss() }
                        .disabled(isWorking)
                }
            }
        }
        .presentationDetents([.large])
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }

    private var intro: String {
        if asksForSteps {
            return "BodVod can now read your daily steps from Apple Health as well, to "
                + "adjust the plan after a day with a lot of walking."
        }
        return "BodVod can read a few things from Apple Health to adjust each plan. "
            + "It's optional and works without it."
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .scaledFont(14, weight: .semibold)
                .foregroundStyle(Theme.accentInk.resolve(scheme))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Today

/// "Was this today's workout?", for a strength workout from today that Apple Health
/// has and BodVod does not: recorded on an Apple Watch, a Fitbit, a Garmin or a WHOOP
/// while the phone stayed in the bag. Offers a separate manual log.
struct HealthWorkoutPrompt: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    let onLogManually: () -> Void

    var body: some View {
        if let workout = model.outsideStrengthWorkoutToAsk {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "applewatch")
                        .scaledFont(13, weight: .semibold)
                        .foregroundStyle(Theme.accentInk.resolve(scheme))
                    Text("Did you do today's workout?")
                        .font(Theme.headline)
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                }
                Text(message(for: workout))
                .font(Theme.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button("Log manually") {
                        onLogManually()
                    }
                    .buttonStyle(.primaryCompact)
                    Button("Dismiss") {
                        model.dismissOutsideWorkout(workout)
                    }
                    .buttonStyle(.secondary)
                }
            }
            .card(padding: 12)
        }
    }

    /// Built in steps: one long concatenation is too much for the type checker.
    private func message(for workout: OutsideWorkout) -> String {
        let minutes = Int(workout.minutes.rounded())
        let time = workout.start.formatted(date: .omitted, time: .shortened)
        return "Apple Health has a \(minutes) min strength workout from "
            + "\(workout.source) at \(time). Log it manually to record the exercises and sets you did."
    }
}

/// Offers a rest day after a very short night, while keeping the final choice with the user.
struct HealthSleepRestPrompt: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    let hours: Double
    let onKeepLighter: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "moon.zzz.fill")
                    .scaledFont(13, weight: .semibold)
                    .foregroundStyle(Theme.statusInk(Theme.statusWarning, scheme))
                Text("Very short sleep")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            }
            Text(
                "With \(HealthSnapshot.duration(hours: hours)) of sleep recorded, "
                    + "today's plan is lighter. Would you like to make this a rest day?"
            )
            .font(Theme.caption)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Rest today") {
                    Task {
                        await model.recordReadiness(
                            feeling: model.todayHealthReadiness?.feeling ?? 1,
                            isRestDay: true
                        )
                    }
                }
                .buttonStyle(.primaryCompact)

                Button("Keep the lighter plan", action: onKeepLighter)
                    .buttonStyle(.secondary)
            }
        }
        .card(padding: 12)
        .accessibilityElement(children: .contain)
    }
}

/// One line under the check-in explaining the suggested readiness.
struct HealthReadinessHint: View {
    @Environment(\.colorScheme) private var scheme
    let suggestion: HealthReadiness

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "heart.text.square")
                .scaledFont(11)
                .foregroundStyle(Theme.accentInk.resolve(scheme))
            Text(text)
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var text: String {
        let reasons = suggestion.reasons.joined(separator: ", ")
        let answer = suggestion.displayName.lowercased()
        return "\(reasons). Suggested check-in: \(answer)."
    }
}
