import SwiftUI

/// An optional link alongside the offline form guide.
struct ExerciseVideoDemo: View {
    @Environment(\.colorScheme) private var scheme

    let video: ExerciseGuideVideo

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Link(destination: video.watchURL) { card }
                .buttonStyle(.plain)
                .accessibilityHint("Opens outside BodVod. Requires internet access.")

            Text("Video by \(video.channel) on YouTube")
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
    }

    private var card: some View {
        HStack(spacing: 12) {
            Image(systemName: "play.circle.fill")
                .scaledFont(30)
                .foregroundStyle(Theme.accentInk.resolve(scheme))
            VStack(alignment: .leading, spacing: 2) {
                Text("Watch on YouTube")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text("Opens outside BodVod and requires internet access.")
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
