#if os(iOS)
@preconcurrency import ActivityKit
import BodVodCore
import BodVodLiveActivity
import SwiftUI

/// Shows the rest timer on the Lock Screen and in the Dynamic Island while a rest is
/// running, however it was started: a logged set, "Say a set", or Siri.
///
/// Nothing leaves the phone. The activity is started and updated by the app itself,
/// with no push updates, and the system counts it down.
@MainActor
enum RestLiveActivity {
    /// Each change waits for the one before, so two quick changes can never start two
    /// activities.
    private static var queue: Task<Void, Never>?

    static func show(_ state: RestActivityAttributes.ContentState?) {
        let previous = queue
        queue = Task { @MainActor in
            await previous?.value
            await apply(state)
        }
    }

    private static func apply(_ state: RestActivityAttributes.ContentState?) async {
        let running = Activity<RestActivityAttributes>.activities.filter {
            $0.activityState == .active || $0.activityState == .stale
        }
        guard let state else {
            for activity in running {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            return
        }
        // Stale once the rest is up, which the Lock Screen shows as "Rest done".
        let content = ActivityContent(state: state, staleDate: state.endsAt)
        if let activity = running.first {
            await activity.update(content)
            for extra in running.dropFirst() {
                await extra.end(nil, dismissalPolicy: .immediate)
            }
        } else {
            // Off when Live Activities are turned off for BodVod in the iPhone's
            // Settings; then this is simply not shown.
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            _ = try? Activity.request(
                attributes: RestActivityAttributes(), content: content, pushType: nil
            )
        }
    }
}

/// Keeps the Lock Screen timer in step with the rest in the app. Applied once, at the
/// root, so it follows the rest wherever it was started.
struct RestLiveActivityIntegration: ViewModifier {
    let model: AppModel
    /// The app lock is on: show the time only, not what the next set is.
    let hidesDetails: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: state, initial: true) { _, state in
                RestLiveActivity.show(state)
            }
    }

    private var state: RestActivityAttributes.ContentState? {
        guard model.activeSession != nil, !model.isLoggingPastWorkout,
              let rest = model.activeRest
        else { return nil }
        return RestActivityAttributes.ContentState(
            endsAt: rest.endsAt,
            seconds: rest.seconds,
            next: hidesDetails ? nil : model.nextSetSummary(after: rest.entryID)
        )
    }
}

extension AppModel {
    /// The next set in a few words for the Lock Screen: "Bench press · 8 reps · 80 kg".
    func nextSetSummary(after entryID: UUID? = nil) -> String? {
        guard let session = activeSession,
              let next = session.nextPendingEntry(after: entryID ?? session.lastLoggedEntryID),
              let exercise = catalog.exercise(id: next.exerciseID)
        else { return nil }
        guard let set = next.nextPendingSet, exercise.supportsRepLogging else {
            return exercise.name
        }
        var parts = [exercise.name, "\(set.reps) reps"]
        if exercise.loadStyle.tracksWeight, set.weightKg != 0 {
            var weight = Mass.formatted(abs(set.weightKg), in: profile.units)
            if set.weightKg < 0 { weight += " assist" }
            if exercise.loadStyle == .dumbbellPair { weight += " each" }
            parts.append(weight)
        }
        return parts.joined(separator: " · ")
    }
}
#endif
