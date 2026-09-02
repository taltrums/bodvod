import Foundation

/// Namespace for package-wide constants.
public enum BodVod {
    /// Version of the on-disk and export data schema.
    ///
    /// Bumped whenever the persisted shape changes. Every export embeds this so
    /// an importer can refuse — or migrate — a file it does not understand,
    /// rather than half-reading it. See `docs/DATA-FORMAT.md`.
    public static let schemaVersion = 1

    /// Human-readable description of how this build was compiled. Surfaced in
    /// the test banner and the app's About screen so bug reports are unambiguous.
    public static var buildSummary: String {
        #if DEBUG
            let configuration = "debug"
        #else
            let configuration = "release"
        #endif

        #if os(iOS)
            let platform = "iOS"
        #elseif os(watchOS)
            let platform = "watchOS"
        #elseif os(macOS)
            let platform = "macOS"
        #else
            let platform = "unknown"
        #endif

        return "\(platform) \(configuration)"
    }
}
