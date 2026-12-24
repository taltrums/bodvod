// swift-tools-version: 6.0
import PackageDescription

// BodVodKit has no external Swift package dependencies. App code uses
// Apple-shipped frameworks; bundled exercise illustrations are static assets
// with their license included in Sources/BodVodUI/Resources/ExerciseGuides.
let package = Package(
    name: "BodVodKit",
    platforms: [
        .iOS(.v17),
        .watchOS(.v10),
        .macOS(.v14), // macOS support exists so the engine can be built and
                      // exercised from the command line without Xcode.
    ],
    products: [
        .library(name: "BodVodCore", targets: ["BodVodCore"]),
        .library(name: "BodVodSecurity", targets: ["BodVodSecurity"]),
        .library(name: "BodVodUI", targets: ["BodVodUI"]),
        .library(name: "BodVodStore", targets: ["BodVodStore"]),
        .library(name: "BodVodLiveActivity", targets: ["BodVodLiveActivity"]),
    ],
    targets: [
        // Pure Swift. Foundation only. No UI, no Apple-platform-exclusive APIs.
        // Everything that decides what you should lift lives here.
        .target(
            name: "BodVodCore",
            resources: [.process("Catalog/Resources")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // CryptoKit / Keychain / file protection. Split out so the training
        // engine stays testable without dragging in platform crypto.
        .target(
            name: "BodVodSecurity",
            dependencies: ["BodVodCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Hand-rolled SQLite. A separate target for the same reason BodVodSecurity
        // is one: `BodVodCore` imports nothing but Foundation, and linking a C
        // library into it would end that. The `WorkoutStore` protocol and its
        // in-memory implementation live in Core; only this concrete driver needs
        // sqlite3, so only this target links it.
        .target(
            name: "BodVodStore",
            dependencies: ["BodVodCore", "BodVodSecurity"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // The rest timer's Live Activity type, shared by the app and the widget
        // extension that draws it on the Lock Screen. ActivityKit only, iOS only.
        .target(
            name: "BodVodLiveActivity",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // SwiftUI. The "shell" layer from ARCHITECTURE.md: it translates engine
        // values into observable state and draws them. Deliberately a separate
        // target so BodVodCore stays Foundation-only and testable without a UI
        // toolkit — the dependency points one way and never back.
        .target(
            name: "BodVodUI",
            dependencies: ["BodVodCore", "BodVodSecurity", "BodVodLiveActivity"],
            resources: [.copy("Resources/ExerciseGuides"), .copy("Resources/Anatomy")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // A runnable macOS host for BodVodUI. The iOS host lives in the root
        // Xcode project and both apps use these same views.
        .executableTarget(
            name: "BodVodDemo",
            dependencies: ["BodVodUI", "BodVodCore", "BodVodStore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Command Line Tools ship neither XCTest nor swift-testing, so tests
        // run through this executable harness instead of `swift test`.
        .executableTarget(
            name: "BodVodTestRunner",
            dependencies: ["BodVodCore", "BodVodSecurity", "BodVodStore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
