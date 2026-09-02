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
        // Command Line Tools ship neither XCTest nor swift-testing, so tests
        // run through this executable harness instead of `swift test`.
        .executableTarget(
            name: "BodVodTestRunner",
            dependencies: ["BodVodCore", "BodVodSecurity"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
