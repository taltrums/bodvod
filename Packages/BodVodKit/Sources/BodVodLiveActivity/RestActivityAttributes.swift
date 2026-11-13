#if os(iOS)
import ActivityKit
import Foundation

/// The rest between sets, as a Live Activity on the Lock Screen and in the Dynamic
/// Island.
///
/// Its own small target because two binaries need the same type: the app, which
/// starts and updates the activity, and the widget extension, which draws it. Neither
/// side should have to pull in the other's code to agree on it.
public struct RestActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        /// When the rest is up. The countdown runs from the system clock, so the app
        /// does not have to wake each second to move it.
        public var endsAt: Date
        /// The whole rest in seconds, for the progress bar. Adding or taking off time
        /// moves this and `endsAt` together, so `startedAt` holds still.
        public var seconds: Int
        /// The next set in a few words, such as "Bench press · 8 reps · 80 kg". Left
        /// out when the app lock is on, so the Lock Screen shows only the time.
        public var next: String?

        public init(endsAt: Date, seconds: Int, next: String? = nil) {
            self.endsAt = endsAt
            self.seconds = max(0, seconds)
            self.next = next
        }

        public var startedAt: Date {
            endsAt.addingTimeInterval(-TimeInterval(seconds))
        }

        /// The rest as a range the system timers can count down. Never built from
        /// "now", which would trap once the rest is over.
        public var interval: ClosedRange<Date> {
            startedAt...endsAt
        }
    }

    public init() {}
}
#endif
