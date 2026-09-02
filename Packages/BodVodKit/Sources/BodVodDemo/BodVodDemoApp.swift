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
        }
        model = AppModel(store: store)
    }

    var body: some Scene {
        WindowGroup("BodVod") {
            RootView(model: model)
                .frame(minWidth: 760, minHeight: 580)
        }
        .defaultSize(width: 1020, height: 800)
    }
}
