import BodVodSecurity
import Foundation
import LocalAuthentication
import SwiftUI

/// Face ID, Touch ID, or the device passcode — whichever the device offers.
///
/// `.deviceOwnerAuthentication` rather than the biometrics-only policy, so a failed
/// or unavailable Face ID falls back to the passcode instead of locking you out of
/// your own log.
enum DeviceOwnerAuthentication {
    /// What the prompt will use, for labels: "Face ID", "Touch ID", or "passcode".
    static var methodName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "passcode"
        }
    }

    /// Ask the device owner to authenticate. `nil` on success, otherwise a message.
    ///
    /// `allowWithoutPasscode` lets an action through on a device with no passcode at
    /// all — there is nothing to authenticate against, and refusing would only lock
    /// the owner out of something like their own recovery key.
    static func authenticate(reason: String, allowWithoutPasscode: Bool = false) async -> String? {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            if allowWithoutPasscode, error?.code == LAError.Code.passcodeNotSet.rawValue {
                return nil
            }
            return error?.localizedDescription
                ?? "This device has no passcode, so it cannot ask who you are."
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
                continuation.resume(
                    returning: success ? nil : (error?.localizedDescription ?? "Not unlocked.")
                )
            }
        }
    }
}

/// The optional app lock: when to ask, whether it is locked, and the setting itself.
///
/// The setting lives in `UserDefaults`, not the profile. It is a fact about this
/// device, not about your training, so it has no business travelling inside an
/// export to another phone.
@MainActor
@Observable
public final class AppLock {
    public private(set) var policy: AppLockPolicy
    public private(set) var isLocked: Bool
    /// Why the last attempt did not unlock, or why the setting could not change.
    public private(set) var message: String?
    private(set) var isAuthenticating = false
    private var backgroundedAt: Date?

    private let defaults: UserDefaults
    static let defaultsKey = "security.appLock.policy"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.defaultsKey)
            .flatMap { try? JSONDecoder().decode(AppLockPolicy.self, from: $0) }
            ?? AppLockPolicy()
        policy = stored
        // Locked from the first frame, so nothing renders before Face ID has run.
        isLocked = stored.isEnabled
    }

    func sceneDidEnterBackground(at date: Date = .now) {
        if policy.isEnabled { backgroundedAt = date }
    }

    /// Back from the background with the lock on, and not yet decided whether it has
    /// been away long enough to lock. The cover stays up meanwhile: the decision runs
    /// a moment after the app is active again, and dropping the cover for that moment
    /// would show the app for a frame before locking it.
    var isDecidingWhetherToLock: Bool { backgroundedAt != nil }

    func sceneDidBecomeActive(at now: Date = .now) async {
        if policy.shouldLock(backgroundedAt: backgroundedAt, now: now) {
            isLocked = true
        }
        backgroundedAt = nil
        if isLocked { await unlock() }
    }

    func unlock() async {
        // One prompt at a time: the prompt itself briefly makes the app inactive and
        // active again, which would otherwise ask a second time.
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }

        if let failure = await DeviceOwnerAuthentication.authenticate(
            reason: "Unlock your training log"
        ) {
            message = failure
        } else {
            isLocked = false
            message = nil
        }
    }

    /// Turning the lock on or off asks first: on, to prove it will work on this
    /// device before relying on it; off, so whoever is holding the phone cannot.
    func setEnabled(_ enabled: Bool) async {
        guard enabled != policy.isEnabled, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }

        if let failure = await DeviceOwnerAuthentication.authenticate(
            reason: enabled ? "Turn on the app lock" : "Turn off the app lock"
        ) {
            message = failure
            return
        }
        policy.isEnabled = enabled
        message = nil
        save()
    }

    func setTimeout(_ timeout: AppLockTimeout) {
        policy.timeout = timeout
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(policy) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

/// Covers the app while it is locked, and whenever it is not in the foreground with
/// the lock on — so the app-switcher snapshot shows this rather than your log.
struct PrivacyCover: View {
    @Environment(\.colorScheme) private var scheme
    let lock: AppLock
    let showsUnlock: Bool

    var body: some View {
        ZStack {
            Theme.plane.resolve(scheme)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Theme.accent.resolve(scheme))
                Text("BodVod is locked")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                if showsUnlock {
                    Button {
                        Task { await lock.unlock() }
                    } label: {
                        Label("Unlock with \(DeviceOwnerAuthentication.methodName)", systemImage: "lock.open")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(lock.isAuthenticating)

                    if let message = lock.message {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(Theme.gutter)
        }
    }
}
