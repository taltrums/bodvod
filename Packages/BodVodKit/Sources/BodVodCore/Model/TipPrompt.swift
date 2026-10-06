import Foundation

/// When the one-time tip jar prompt may appear.
///
/// Lives in Core, not the UI, so the rule is tested rather than eyeballed. The UI owns
/// the storage (it is a fact about this install, not about your training) and asks
/// this whether today is the day.
///
/// The prompt is shown at most once, ever. It waits until someone has had the app
/// long enough to know whether it is worth anything to them, and has actually used
/// it in that time — two weeks of an unopened install says nothing.
public struct TipPromptPolicy: Sendable, Equatable {
    /// How long after the first launch before the prompt may appear.
    public var delay: TimeInterval
    /// Saved workouts needed before it may appear.
    public var minimumWorkouts: Int

    public static let standard = TipPromptPolicy(delay: 14 * 24 * 60 * 60, minimumWorkouts: 3)

    public init(delay: TimeInterval, minimumWorkouts: Int) {
        self.delay = delay
        self.minimumWorkouts = minimumWorkouts
    }

    /// Whether to show the prompt now.
    ///
    /// - Parameters:
    ///   - firstLaunch: When this install was first opened, or `nil` if not yet recorded.
    ///   - now: The current time.
    ///   - workoutCount: Workouts saved so far.
    ///   - alreadyShown: Whether the prompt has ever been shown. Once true, never again.
    public func isDue(
        firstLaunch: Date?,
        now: Date,
        workoutCount: Int,
        alreadyShown: Bool
    ) -> Bool {
        guard !alreadyShown, let firstLaunch else { return false }
        return now.timeIntervalSince(firstLaunch) >= delay && workoutCount >= minimumWorkouts
    }
}
