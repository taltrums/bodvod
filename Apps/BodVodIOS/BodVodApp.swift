import BodVodCore
import BodVodStore
import BodVodUI
import SwiftUI

@main
@MainActor
struct BodVodApp: App {
    @State private var model: AppModel

    init() {
        let store: any WorkoutStore
        var unavailable: String?
        do {
            store = try SQLiteWorkoutStore.standard()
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

        // The workout in progress, kept beside the database so a workout survives iOS
        // quitting the app mid-session. If its file cannot be set up the workout
        // lives in memory only, as it always did; nothing else is affected.
        let draftStore: any WorkoutDraftStore =
            (try? FileWorkoutDraftStore.standard()) ?? InMemoryWorkoutDraftStore()

        _model = State(
            initialValue: AppModel(
                store: store,
                draftStore: draftStore,
                // A blank profile, not the demo's: no bodyweight until you give one.
                profile: UserProfile(),
                asOf: .now,
                followsWallClock: true,
                // A new person starts with an empty log, never sample workouts.
                seedsSampleHistory: false,
                storageUnavailableReason: unavailable
            )
        )
        // Before launch finishes, so a reminder's buttons work even when tapping one
        // is what opened the app.
        NotificationSetup.install()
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
        }
    }
}
