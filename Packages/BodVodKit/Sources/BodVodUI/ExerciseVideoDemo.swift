import SwiftUI

#if os(iOS)
import UIKit
import WebKit
#endif

/// A YouTube demo for exercises the bundled pictures don't show well, or at all.
///
/// Nothing is fetched until the person taps: the card is drawn locally, with no
/// thumbnail, so opening the form guide never contacts YouTube on its own.
struct ExerciseVideoDemo: View {
    @Environment(\.colorScheme) private var scheme

    let video: ExerciseGuideVideo
    let exerciseName: String

    @State private var isLoaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            #if os(iOS)
            if isLoaded, let embed = YouTubeEmbed(videoID: video.id) {
                embed
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
                    .accessibilityLabel("Video demo of \(exerciseName)")
            } else {
                Button { isLoaded = true } label: { card }
                    .buttonStyle(.plain)
                    .accessibilityHint("Loads the video from YouTube")
            }
            #else
            Link(destination: video.watchURL) { card }
                .buttonStyle(.plain)
            #endif

            Text("Video by \(video.channel) on YouTube")
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))

            // YouTube's developer policies ask apps to keep these within reach
            // wherever the player is used. Shown before the tap, they also make
            // tapping play an informed choice.
            HStack(spacing: 10) {
                Link("Google Privacy Policy", destination: URL(string: "https://policies.google.com/privacy")!)
                Link("YouTube Terms", destination: URL(string: "https://www.youtube.com/t/terms")!)
            }
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
    }

    private var card: some View {
        HStack(spacing: 12) {
            Image(systemName: "play.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(Theme.accentInk.resolve(scheme))
            VStack(alignment: .leading, spacing: 2) {
                Text("Watch a video demo")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text("Plays from YouTube. Nothing loads until you tap.")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceRaised.resolve(scheme))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .contentShape(Rectangle())
    }
}

struct ExerciseGuideVideo: Decodable, Sendable {
    /// The YouTube video id.
    let id: String
    /// Shown as the credit under the video.
    let channel: String

    var watchURL: URL {
        URL(string: "https://www.youtube.com/watch?v=\(id)")!
    }
}

#if os(iOS)
/// YouTube's own embedded player, from the privacy-enhanced youtube-nocookie.com
/// domain, in a web view that keeps no cookies or storage between launches. Links
/// that leave the player (the YouTube logo, the channel name) open outside the app.
private struct YouTubeEmbed: UIViewRepresentable {
    /// YouTube asks embedding apps to identify themselves with an https origin; a
    /// bare HTML string has none, and the player then refuses to play.
    fileprivate static let origin = URL(string: "https://dev.taltrums.bodvod/")!

    let videoID: String

    init?(videoID: String) {
        // Only an id goes into the page, never markup.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard videoID.count == 11,
              videoID.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        self.videoID = videoID
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.loadHTMLString(page, baseURL: Self.origin)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    private var page: String {
        """
        <!doctype html>
        <html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html,body{margin:0;height:100%;background:#000}iframe{border:0;width:100%;height:100%}</style>
        </head><body>
        <iframe src="https://www.youtube-nocookie.com/embed/\(videoID)?playsinline=1&autoplay=1&rel=0"
          allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen
          referrerpolicy="strict-origin-when-cross-origin"></iframe>
        </body></html>
        """
    }

    @MainActor
    final class Coordinator: NSObject {}
}

extension YouTubeEmbed.Coordinator: @preconcurrency WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        // The player navigates inside its own frame; only the page itself leaving
        // means someone tapped through to YouTube.
        guard navigationAction.targetFrame?.isMainFrame == true,
              let url = navigationAction.request.url,
              url.host != YouTubeEmbed.origin.host,
              url.scheme != "about" else {
            return .allow
        }
        _ = await UIApplication.shared.open(url)
        return .cancel
    }
}

extension YouTubeEmbed.Coordinator: @preconcurrency WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            UIApplication.shared.open(url)
        }
        return nil
    }
}
#endif
