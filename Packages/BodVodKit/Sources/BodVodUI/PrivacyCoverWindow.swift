#if os(iOS)
import SwiftUI
import UIKit

/// The privacy cover in a window of its own, above the app's.
///
/// An overlay on the root view sits underneath anything presented over it — a
/// workout opened from History, the share screen, the share sheet, the camera — so
/// with the lock on, those showed in the app-switcher snapshot and stayed usable over
/// the Face ID prompt. A window above the app's covers whatever is presented,
/// however it got there, including screens added later.
struct PrivacyCoverHost: UIViewRepresentable {
    let lock: AppLock
    /// Whether the cover is up.
    let isCovering: Bool
    /// Whether it offers the unlock button: only while locked and in the foreground.
    let showsUnlock: Bool

    func makeUIView(context: Context) -> SceneProbe {
        let probe = SceneProbe()
        let coordinator = context.coordinator
        // The first update can come before this view is in a window, so also try
        // again once it is.
        probe.onWindowScene = { scene in
            coordinator.scene = scene
            coordinator.apply()
        }
        return probe
    }

    func updateUIView(_ probe: SceneProbe, context: Context) {
        let coordinator = context.coordinator
        coordinator.lock = lock
        coordinator.isCovering = isCovering
        coordinator.showsUnlock = showsUnlock
        if let scene = probe.window?.windowScene {
            coordinator.scene = scene
        }
        coordinator.apply()
    }

    static func dismantleUIView(_ probe: SceneProbe, coordinator: Coordinator) {
        probe.onWindowScene = nil
        coordinator.tearDown()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(lock: lock)
    }

    /// Owns the cover's window, which has to be kept alive to stay on screen.
    @MainActor
    final class Coordinator {
        var lock: AppLock
        var isCovering = false
        var showsUnlock = false
        weak var scene: UIWindowScene?
        private var window: UIWindow?
        private var host: UIHostingController<PrivacyCover>?
        /// The app's key window while the cover has taken over, to give back.
        private weak var previousKeyWindow: UIWindow?
        /// Where VoiceOver was in the app, to go back to when the cover comes down.
        private var previousFocus: Any?

        init(lock: AppLock) {
            self.lock = lock
        }

        func apply() {
            guard isCovering else {
                hide()
                return
            }
            let cover = PrivacyCover(lock: lock, showsUnlock: showsUnlock)
            if let existing = self.window, let existingHost = self.host,
               scene == nil || existing.windowScene === scene
            {
                existingHost.rootView = cover
                if existing.isHidden {
                    show(existing)
                }
                return
            }
            guard let scene = scene ?? Self.anyWindowScene else { return }
            // A cover for another scene is done with.
            hide()

            let newHost = UIHostingController(rootView: cover)
            let newWindow = UIWindow(windowScene: scene)
            // Above the app and its sheets and alerts.
            newWindow.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
            // The app is dark throughout; the cover matches it.
            newWindow.overrideUserInterfaceStyle = .dark
            newWindow.rootViewController = newHost
            // VoiceOver stays on the cover rather than wandering into the app behind.
            newWindow.accessibilityViewIsModal = true
            self.window = newWindow
            self.host = newHost
            show(newWindow)
        }

        func tearDown() {
            hide()
            window = nil
            host = nil
        }

        /// Up, and in charge: the keyboard goes, keys and VoiceOver come to the cover.
        private func show(_ cover: UIWindow) {
            dismissKeyboard()
            previousKeyWindow = cover.windowScene?.keyWindow
            previousFocus = UIAccessibility.focusedElement(using: .notificationVoiceOver)
            cover.isHidden = false
            cover.makeKey()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }

        /// Down, handing keys back to the app.
        private func hide() {
            guard let cover = window, !cover.isHidden else { return }
            cover.isHidden = true
            // Back to the window that had the keys — or, if the cover went up before the
            // app's own window had them, to that window.
            let appWindow = previousKeyWindow
                ?? cover.windowScene?.windows.first { $0 !== cover && !$0.isHidden }
            if let appWindow, appWindow !== cover {
                appWindow.makeKey()
            }
            previousKeyWindow = nil
            // Back to where VoiceOver was, rather than the top of the screen — after a
            // glance at Control Center, say, where nothing about the app changed.
            // With nowhere saved — the cover was up from launch — announce the app's
            // screen as new instead.
            UIAccessibility.post(
                notification: previousFocus == nil ? .screenChanged : .layoutChanged,
                argument: previousFocus
            )
            previousFocus = nil
        }

        /// A keyboard is in a window of its own above everything, so it would sit
        /// over the cover with whatever was being typed.
        private func dismissKeyboard() {
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
            )
        }

        private static var anyWindowScene: UIWindowScene? {
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        }
    }
}

/// An empty view that reports the window scene it lands in.
final class SceneProbe: UIView {
    var onWindowScene: ((UIWindowScene?) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let scene = window?.windowScene {
            onWindowScene?(scene)
        }
    }
}
#endif
