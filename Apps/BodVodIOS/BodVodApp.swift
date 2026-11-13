import BodVodCore
import BodVodStore
import BodVodUI
import SwiftUI

@main
@MainActor
struct BodVodApp: App {
    @State private var model: AppModel

    init() {
        let directory = Result { try Self.workoutDirectory() }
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

        _model = State(
            initialValue: AppModel(
                store: store,
                draftStore: draftStore ?? InMemoryWorkoutDraftStore(),
                // A blank profile, not the demo's: no bodyweight until you give one.
                profile: UserProfile(experience: .beginner),
                asOf: .now,
                followsWallClock: true,
                // A new person starts with an empty log, never sample workouts.
                seedsSampleHistory: false,
                storageUnavailableReason: unavailable,
                draftStorageUnavailable: draftStore == nil
            )
        )
        // Before launch finishes, so a reminder's buttons work even when tapping one
        // is what opened the app.
        NotificationSetup.install()
        MetaGlasses.shared.start()
    }

    private static func workoutDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        var directory = base.appendingPathComponent("BodVod", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Left in the phone's own iCloud or computer backup on purpose, so a restore
        // or a new phone keeps the training history. See docs/SECURITY.md, Known gaps.
        // Builds that set the exclusion flag are cleared here.
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try? directory.setResourceValues(values)
        return directory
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
                .onOpenURL { MetaGlasses.shared.handle($0) }
        }
    }
}
