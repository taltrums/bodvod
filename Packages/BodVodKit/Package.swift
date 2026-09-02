// swift-tools-version: 6.0
import PackageDescription

// BodVodKit deliberately has ZERO external dependencies.
// Only Apple-shipped frameworks are used, so there is no third-party
// supply chain to audit, pin, or trust. See docs/SECURITY.md.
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
            dependencies: ["BodVodCore"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // SwiftUI. The "shell" layer from ARCHITECTURE.md: it translates engine
        // values into observable state and draws them. Deliberately a separate
        // target so BodVodCore stays Foundation-only and testable without a UI
        // toolkit — the dependency points one way and never back.
        .target(
            name: "BodVodUI",
            dependencies: ["BodVodCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // A runnable macOS host for BodVodUI.
        //
        // Exists because Xcode is not installed on this machine, so there is no
        // iOS SDK and no simulator — but SwiftUI itself compiles fine against the
        // Command Line Tools macOS SDK. `swift run BodVodDemo` therefore puts the
        // real views on screen today, and the same views build for iOS unchanged
        // once an app target exists.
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
