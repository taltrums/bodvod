import BodVodUI
import SwiftUI

// A macOS host for the real SwiftUI views.
//
// Xcode is not installed, so there is no iOS SDK and no simulator — but SwiftUI
// compiles against the Command Line Tools macOS SDK, so the interface can be put
// on screen and clicked today. `BodVodUI` imports no UIKit and uses no iOS-only
// modifiers, so the same views are what will run on the phone.
//
// This target is scaffolding for looking at the UI. It is not the iOS app.
@main
struct BodVodDemoApp: App {
    var body: some Scene {
        WindowGroup("BodVod") {
            RootView()
                .frame(minWidth: 720, minHeight: 560)
        }
        .defaultSize(width: 980, height: 780)
    }
}
