import BodVodCore
import BodVodStore
import BodVodUI
import SwiftUI

// A macOS host for the real SwiftUI views.
//
// Xcode is not installed, so there is no iOS SDK and no simulator — but SwiftUI
// compiles against the Command Line Tools macOS SDK, so the interface can be put
// on screen and clicked today. `BodVodUI` imports no UIKit and uses no iOS-only
// modifiers, so the same views are what will run on the phone.
//
// This host is also where storage is chosen. `BodVodUI` only knows the
// `WorkoutStore` protocol, so swapping SQLite for something else later touches
// this file and nothing else.
@main
struct BodVodDemoApp: App {
    private let model: AppModel

    init() {
        // A real file on disk, so anything logged survives quitting. Falling back
        // to memory rather than crashing: an interface that opens and explains it
        // cannot save is far more useful than a launch failure, and the UI surfaces
        // `storeError` when this happens.
        let store: any WorkoutStore
        var unavailable: String?
        do {
            store = try SQLiteWorkoutStore.standard()
        } catch {
            // The underlying error embeds the full store path, which contains the
            // user's account name. Kept out of release logs — on Apple platforms
            // stderr and the unified log are readable by other tooling, and a
            // filesystem path is exactly the sort of incidental identifier that ends
            // up somewhere it was never meant to be.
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
        // Seeded, so the demo has weeks of history to look at from the first run.
        model = AppModel(
            store: store,
            // The sample history's lifter, so its loads and bodyweight agree.
            profile: UserProfile(goal: .hypertrophy, experience: .intermediate, bodyweightKg: 78),
            seedsSampleHistory: true,
            storageUnavailableReason: unavailable
        )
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
        WindowGroup("BodVod") {
            RootView(model: model)
                .frame(minWidth: 760, minHeight: 580)
        }
        .defaultSize(width: 1020, height: 800)
    }
}
