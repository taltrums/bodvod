import BodVodUI
import Foundation
import MWDATCore

/// "Hey Meta, start BodVod" on Meta AI glasses, through Meta's Wearables Device Access
/// Toolkit, in Developer Mode only.
///
/// Meta marks voice invocations experimental: an app using them can't be published yet,
/// so this lives on its own branch for testing on your own glasses. The launch only
/// opens the app; it carries no words. BodVod then opens the workout and listens for a
/// set, as if Say a set was tapped, using its own on-device speech recognition.
///
/// Analytics and crash reports from the toolkit are turned off in Info.plist.
@MainActor
final class MetaGlasses {
    static let shared = MetaGlasses()

    private var stream: VoiceInvocationsStream?
    private var tokens: [any AnyListenerToken] = []
    private var listeningOn: DeviceIdentifier?
    private var selector: AutoDeviceSelector?
    private var runTask: Task<Void, Never>?

    private init() {}

    /// Once, at launch.
    func start() {
        do {
            try Wearables.configure()
        } catch {
            GlassesBridge.shared.problem = "Meta glasses couldn't be set up: \(error.localizedDescription)"
            return
        }
        GlassesBridge.shared.connect = { await MetaGlasses.shared.register() }
        selector = AutoDeviceSelector(wearables: Wearables.shared)
        runTask = Task { await self.run() }
    }

    /// Meta AI calls back with a URL after registration. Returns whether it was one.
    @discardableResult
    func handle(_ url: URL) -> Bool {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.contains(where: { $0.name == "metaWearablesAction" })
        else { return false }
        Task {
            do {
                _ = try await Wearables.shared.handleUrl(url)
            } catch {
                GlassesBridge.shared.problem = "Meta AI didn't finish connecting: \(error.localizedDescription)"
            }
        }
        return true
    }

    private func register() async {
        GlassesBridge.shared.problem = nil
        do {
            try await Wearables.shared.startRegistration()
        } catch {
            GlassesBridge.shared.problem = "Couldn't connect: \(error.localizedDescription)"
        }
    }

    /// Wait for registration, then keep the "Hey Meta" channel on the glasses in use.
    private func run() async {
        GlassesBridge.shared.isConnected = Wearables.shared.registrationState == .registered
        if !GlassesBridge.shared.isConnected {
            for await state in Wearables.shared.registrationStateStream() {
                GlassesBridge.shared.isConnected = state == .registered
                if state == .registered { break }
            }
        }
        guard let selector else { return }
        for await device in selector.activeDeviceStream() {
            listen(on: device)
        }
    }

    private func listen(on device: DeviceIdentifier?) {
        guard let device else { return }
        guard device != listeningOn || stream == nil else { return }
        close()
        do {
            let stream = try VoiceInvocationsStream(wearables: Wearables.shared)
            tokens.append(stream.invocationsPublisher.listen { invocation in
                guard let launch = invocation as? LaunchApp else { return }
                Task {
                    // Meta AI waits for this answer, so it goes first.
                    _ = await launch.responseHandle.sendSuccess(actionOutput: nil)
                    await MainActor.run { GlassesBridge.shared.requestListen() }
                }
            })
            tokens.append(stream.errorPublisher.listen { _ in
                // A dropped channel is reopened shortly, on the same glasses.
                Task { @MainActor in
                    MetaGlasses.shared.close()
                    try? await Task.sleep(for: .seconds(2))
                    MetaGlasses.shared.listen(on: device)
                }
            })
            try stream.start(deviceIdentifier: device)
            self.stream = stream
            listeningOn = device
        } catch {
            close()
        }
    }

    private func close() {
        stream?.stop()
        stream = nil
        listeningOn = nil
        let old = tokens
        tokens = []
        Task { for token in old { await token.cancel() } }
    }
}
