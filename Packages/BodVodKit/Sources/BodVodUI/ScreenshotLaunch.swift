#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Repeatable entry points for capturing the real app views with the isolated
/// sample store. None of these routes is compiled into device or Release builds.
enum ScreenshotLaunch {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("--screenshots")
    }

    static var screen: ScreenshotScreen {
        let arguments = ProcessInfo.processInfo.arguments
        guard isEnabled,
              let flag = arguments.firstIndex(of: "--screenshot-screen"),
              arguments.indices.contains(flag + 1)
        else { return .today }
        return ScreenshotScreen(rawValue: arguments[flag + 1]) ?? .today
    }

    /// A per-launch token lets the capture script wait for loading and navigation,
    /// without accidentally reusing a readiness file left by the previous shot.
    static func markReady() {
        guard isEnabled else { return }
        let arguments = ProcessInfo.processInfo.arguments
        let token: String
        if let flag = arguments.firstIndex(of: "--screenshot-token"),
           arguments.indices.contains(flag + 1)
        {
            token = arguments[flag + 1]
        } else {
            token = screen.rawValue
        }
        let marker = FileManager.default.temporaryDirectory
            .appendingPathComponent("bodvod-screenshot-ready.txt")
        try? token.write(to: marker, atomically: true, encoding: .utf8)
    }
}

enum ScreenshotScreen: String, Hashable, Identifiable {
    case today, workout, explanation, form, progress, character, themes, recovery, history, chat, tipjar

    var id: String { rawValue }

    var tab: RootView.Tab {
        switch self {
        case .workout, .history: .workout
        case .progress, .recovery: .body
        case .character, .themes, .tipjar: .settings
        default: .today
        }
    }
}
#endif
