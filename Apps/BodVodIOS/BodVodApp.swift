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
        }

        _model = State(initialValue: AppModel(store: store, asOf: .now))
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}
