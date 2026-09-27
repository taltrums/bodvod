import Foundation

/// How long the app may sit in the background before it asks for Face ID again.
public enum AppLockTimeout: Int, CaseIterable, Codable, Sendable, Hashable {
    case immediately = 0
    case oneMinute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900

    public var seconds: TimeInterval { TimeInterval(rawValue) }

    public var displayName: String {
        switch self {
        case .immediately: "Immediately"
        case .oneMinute: "After 1 minute"
        case .fiveMinutes: "After 5 minutes"
        case .fifteenMinutes: "After 15 minutes"
        }
    }
}

/// When the optional app lock should engage.
///
/// Pure, so it can be tested without a device: the UI records when the app went to
/// the background and asks this whether coming back needs authentication.
///
/// Optional and off by default. The realistic threat is someone picking up an
/// unlocked phone, and mandatory biometrics on a gym app is friction that gets the
/// feature switched off.
public struct AppLockPolicy: Codable, Sendable, Hashable {
    public var isEnabled: Bool
    public var timeout: AppLockTimeout

    public init(isEnabled: Bool = false, timeout: AppLockTimeout = .oneMinute) {
        self.isEnabled = isEnabled
        self.timeout = timeout
    }

    /// Whether returning to the app at `now` needs authentication.
    ///
    /// A clock that has moved *backwards* since the app was backgrounded locks too:
    /// otherwise winding the time back would be a way round the timeout.
    public func shouldLock(backgroundedAt: Date?, now: Date) -> Bool {
        guard isEnabled, let backgroundedAt else { return false }
        let elapsed = now.timeIntervalSince(backgroundedAt)
        return elapsed < 0 || elapsed >= timeout.seconds
    }
}
