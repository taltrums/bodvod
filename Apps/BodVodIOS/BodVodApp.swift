import BodVodCore
import BodVodStore
import BodVodUI
import SwiftUI

@main
@MainActor
struct BodVodApp: App {
    @State private var model: AppModel
    private let garmin: GarminBridge?

    init() {
        let screenshots = Self.isScreenshotMode
        if screenshots { Self.configureScreenshotPreferences() }
        let now = Date.now
        let directory = Result { try Self.workoutDirectory(forScreenshots: screenshots) }
        let store: any WorkoutStore
        var unavailable: String?
        do {
            store = try SQLiteWorkoutStore(url: directory.get().appendingPathComponent("bodvod.sqlite"))
        } catch {
            // Keep the app usable if local storage cannot be opened. The model
            // will continue to surface later save failures in Settings.
            #if DEBUG
                FileHandle.standardError.write(
                    Data("could not open the store, using memory: \(error)\n".utf8)
                )
            #else
                FileHandle.standardError.write(
                    Data("could not open the store; running in memory\n".utf8)
                )
            #endif
            store = InMemoryWorkoutStore()
            unavailable = Self.storageProblem(for: error)
        }

        let draftStore: (any WorkoutDraftStore)? = try? FileWorkoutDraftStore(
            url: directory.get().appendingPathComponent("bodvod-workout-in-progress.json")
        )

        let model = AppModel(
            store: store,
            draftStore: draftStore ?? InMemoryWorkoutDraftStore(),
            // The screenshot profile is confined to a separate simulator store.
            profile: screenshots ? Self.screenshotProfile(asOf: now)
                : UserProfile(experience: .beginner),
            asOf: now,
            followsWallClock: true,
            seedsSampleHistory: screenshots,
            storageUnavailableReason: unavailable,
            draftStorageUnavailable: draftStore == nil
        )
        _model = State(initialValue: model)
        garmin = screenshots ? nil : GarminBridge(model: model)
        // So "Log a set in BodVod" with Siri logs into the workout on screen.
        SpokenSetInbox.shared.model = model
        // Before launch finishes, so a reminder's buttons work even when tapping one
        // is what opened the app.
        NotificationSetup.install()
    }

    /// Explicitly opt in on a Debug simulator. Device and Release builds always
    /// start with a person's own empty log.
    private static var isScreenshotMode: Bool {
        #if DEBUG && targetEnvironment(simulator)
            ProcessInfo.processInfo.arguments.contains("--screenshots")
        #else
            false
        #endif
    }

    private static func workoutDirectory(forScreenshots screenshots: Bool) throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        var directory = base.appendingPathComponent(
            screenshots ? "BodVodScreenshots" : "BodVod", isDirectory: true
        )
        if screenshots, ProcessInfo.processInfo.arguments.contains("--reset-screenshots"),
           FileManager.default.fileExists(atPath: directory.path)
        {
            try FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Left in the phone's own iCloud or computer backup on purpose, so a restore
        // or a new phone keeps the training history. See docs/SECURITY.md, Known gaps.
        // Builds that set the exclusion flag are cleared here.
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try? directory.setResourceValues(values)
        return directory
    }

    private static func screenshotProfile(asOf date: Date) -> UserProfile {
        let weighIns = (0..<6).map { week in
            BodyweightEntry(
                day: date.addingTimeInterval(-Double((5 - week) * 7) * 24 * 3600),
                kg: 79 - Double(week) * 0.2
            )
        }
        return UserProfile(
            experience: .intermediate,
            sessionMinutes: 45,
            daysPerWeek: 3,
            bodyweightKg: 78,
            bodyweightLog: weighIns
        )
    }

    /// Argument-domain values disappear with the process. Capturing screenshots
    /// skips setup and incidental prompts without completing onboarding for the
    /// normal simulator installation.
    private static func configureScreenshotPreferences() {
        let defaults = UserDefaults.standard
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments.merge([
            "onboarding.v1.completed": true,
            "onboarding.questions.v1.completed": true,
            "health.inviteShown": true,
            "health.enabled": false,
            "health.savesWorkouts": false,
            "tipPrompt.v1.shown": true,
            "security.appLock.policy": Data(),
            AppTheme.storageKey: AppTheme.midnight.rawValue,
            TrainingCharacter.storageKey: TrainingCharacter.kai.rawValue,
            TrainingCharacter.shownKey: true,
        ]) { launchedValue, _ in launchedValue }
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    /// What to tell the user when the store cannot be opened. Never the raw error,
    /// which embeds the store path and so the account name.
    private static func storageProblem(for error: any Error) -> String {
        if let storeError = error as? StoreError, case .corruptDatabase = storeError {
            return "Your workout history could not be opened because the database is "
                + "damaged. The file has been left untouched, so it is not lost — but "
                + "until this is fixed, nothing you log will be saved."
        }
        return "Your workout history could not be opened. Until this is fixed, nothing "
            + "you log will be saved."
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .onOpenURL { garmin?.open($0) }
        }
    }
}
