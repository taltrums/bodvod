import Foundation
import Observation

/// Where a build that links Meta's glasses toolkit plugs in. The package itself has no
/// Meta code: the app target sets ``connect`` when it has the toolkit, and calls
/// ``requestListen()`` when the wearer says "Hey Meta, start BodVod". With no toolkit,
/// ``connect`` stays `nil` and nothing about glasses shows.
@MainActor
@Observable
public final class GlassesBridge {
    public static let shared = GlassesBridge()

    /// Asks the Meta AI app to let BodVod work with the glasses.
    @ObservationIgnored public var connect: (() async -> Void)?
    /// Whether the Meta AI app has BodVod registered.
    public var isConnected = false
    /// What went wrong last, in plain words.
    public var problem: String?

    /// How many times "Hey Meta, start BodVod" has asked to listen.
    public private(set) var listenRequests = 0
    private var pendingSince: Date?

    private init() {}

    /// "Hey Meta, start BodVod" was heard: open the workout and listen for a set.
    public func requestListen() {
        listenRequests += 1
        pendingSince = Date()
    }

    /// Takes a waiting request, if one came in the last half minute. A launch the
    /// workout screen only sees much later, after you've moved on, is dropped.
    public func takeListenRequest() -> Bool {
        defer { pendingSince = nil }
        guard let pendingSince else { return false }
        return Date().timeIntervalSince(pendingSince) < 30
    }
}
