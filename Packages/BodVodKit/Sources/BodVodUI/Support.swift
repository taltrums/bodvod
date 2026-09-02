import SwiftUI

/// Where to point people who want to support the app.
///
/// The link lives here and nowhere else, so changing the handle is one edit.
///
/// **This is the only outbound link in the entire package**, and it matters that it
/// stays that way. `BodVodCore` still makes no network requests of any kind — this
/// hands off to the system browser on an explicit tap, which is a different thing
/// from the app connecting to anything. Nothing is sent: no identifier, no training
/// data, no analytics. The donation host learns your IP because your *browser* asked
/// it for a page, exactly as it would if you typed the address yourself.
///
/// See `docs/SECURITY.md`, which is worded to match this precisely rather than
/// claiming an absolute the code no longer honours.
public enum Support {
    /// The donation page. Confirmed reachable (HTTP 200) before being committed.
    ///
    /// Change in one place. Anything that consumes it goes through ``donationURL``.
    public static let donationURLString = "https://buymeacoffee.com/taltrums"

    /// Whether a real handle has been filled in.
    ///
    /// Kept even now the link is set, because the failure worth guarding against is not
    /// a malformed constant — it is a *well-formed* URL pointing at a page that does not
    /// exist. `URL(string:)` cannot tell those apart, so a sentinel does, and the button
    /// hides itself rather than shipping a 404 if this is ever blanked out again.
    public static var isConfigured: Bool {
        !donationURLString.contains("SET_YOUR_HANDLE")
            && !donationURLString.hasSuffix("/")
    }

    /// Host shown to the user before they tap, so the destination is never a surprise.
    public static let donationHost = "buymeacoffee.com"

    /// Parsed lazily and optionally rather than force-unwrapped.
    ///
    /// A `URL(string:)!` on a literal is the conventional shortcut and is avoided on
    /// purpose: there is not one force-unwrap anywhere in this package, and a trap
    /// introduced for a donate button would be an absurd way to lose that property.
    /// A malformed constant hides the button instead of crashing the app.
    public static var donationURL: URL? {
        URL(string: donationURLString)
    }
}

/// The support section in Settings.
///
/// Deliberately understated and at the bottom of the screen. This is a free app; a
/// donation prompt that nags is the sort of thing that makes people uninstall, and
/// the whole premise here is no subscription and no pressure.
struct SupportSection: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Support")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))

            Text(
                "BodVod is free, has no subscription, no account, and no ads. If it is "
                    + "useful to you, you are welcome to buy me a coffee — entirely "
                    + "optional, and nothing in the app is gated behind it."
            )
            .font(.caption2)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)

            if Support.isConfigured, let url = Support.donationURL {
                Link(destination: url) {
                    HStack(spacing: 6) {
                        Image(systemName: "cup.and.saucer.fill")
                            .font(.system(size: 11))
                        Text("Buy me a coffee")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                // Say where it goes before it goes there. A button that silently
                // launches a browser is a small betrayal in an app whose main selling
                // point is that it does not talk to anything.
                Text(
                    "Opens \(Support.donationHost) in your browser. BodVod itself never "
                        + "connects to anything, and sends nothing about you or your "
                        + "training."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            } else {
                // Visible only to whoever is building the app, never to a user: a
                // release build shows the paragraph above and simply no button, which
                // is the correct behaviour for an unconfigured link.
                #if DEBUG
                    Text("No donation handle set — see `Support.donationURLString`.")
                        .font(.caption2)
                        .foregroundStyle(Theme.statusWarning)
                        .fixedSize(horizontal: false, vertical: true)
                #endif
            }
        }
        .card(padding: 12)
    }
}
