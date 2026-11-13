import AppIntents
import BodVodUI

/// "Hey Siri, log a set in BodVod": Siri asks what you did, and the set goes into
/// the workout in progress, the same way Say a set does in the app.
///
/// Works with AirPods and other headphones that pass "Hey Siri", the Action Button,
/// and the Lock Screen. Siri does the listening here, so Apple's Siri privacy rules
/// apply rather than BodVod's on-device speech recognition.
struct LogSetIntent: AppIntent {
    static var title: LocalizedStringResource { "Log a set" }
    static var description: IntentDescription {
        IntentDescription("Log a set in the workout in progress, like bench press, 60 kilos, 8 reps.")
    }
    static var openAppWhenRun: Bool { false }

    @Parameter(
        title: "Set",
        requestValueDialog: IntentDialog("What did you do? For example, bench press, 60 kilos, 8 reps.")
    )
    var said: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = SpokenSetInbox.shared.logFromSiri(said)
        return .result(dialog: "\(reply)")
    }
}

struct BodVodShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogSetIntent(),
            phrases: [
                "Log a set in \(.applicationName)",
                "Log a set with \(.applicationName)",
                "\(.applicationName) log a set",
            ],
            shortTitle: "Log a set",
            systemImageName: "mic"
        )
    }
}
