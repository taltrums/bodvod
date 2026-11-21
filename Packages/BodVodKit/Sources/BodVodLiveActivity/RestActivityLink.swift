import Foundation

/// The link a tap on the rest countdown opens, so the app goes to the workout rather
/// than wherever it was left. The widget extension sets it and the app answers it;
/// the `bodvod` scheme is registered in the app's Info.plist.
///
/// Outside the `os(iOS)` guard so the app's cross-platform shell can compare against
/// it on any platform.
public enum RestActivityLink {
    public static let url = URL(string: "bodvod://workout")!
}
