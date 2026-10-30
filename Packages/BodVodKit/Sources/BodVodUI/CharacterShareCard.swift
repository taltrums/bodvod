import BodVodCore
import SwiftUI

// Your character as a picture to send: the figure at its rank, how far to the next,
// the last four weeks against the plan, and the characters unlocked so far. Made on
// the phone and handed to the share sheet, so it goes to WhatsApp, Instagram or
// anywhere else only when you pick it. It shows no weights and no body details.

extension TrainingForm {
    /// How far through the current rank, 0...1.
    var rankProgress: Double {
        let span = 1 / Double(TrainingRank.allCases.count)
        return min(1, max(0, (level - rank.threshold) / span))
    }

    /// The rank after this one, or nil at S.
    var nextRank: TrainingRank? {
        TrainingRank(rawValue: rank.rawValue + 1)
    }
}

/// The story-sized card, 360 × 640 points: 1080 × 1920 pixels at 3×.
struct CharacterShareCard: View {
    let character: TrainingCharacter
    let form: TrainingForm
    let coins: Int
    let unlocked: Set<TrainingCharacter>

    static let size = CGSize(width: 360, height: 640)

    private let scheme = ColorScheme.dark
    private var ink: Color { Theme.inkPrimary.resolve(scheme) }
    private var inkSecondary: Color { Theme.inkSecondary.resolve(scheme) }
    private var glow: Color { Theme.system.resolve(scheme) }

    /// Free characters and the ones unlocked with coins, in the picker's order.
    private var owned: [TrainingCharacter] {
        TrainingCharacter.allCases.filter { $0.cost == 0 || unlocked.contains($0) }
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: 0x0C1A30), Color(hex: 0x06070A)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [glow.opacity(0.35), .clear],
                center: UnitPoint(x: 0.5, y: 0.36),
                startRadius: 0,
                endRadius: 260
            )

            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "figure.strengthtraining.traditional")
                        .font(.system(size: 13, weight: .bold))
                    Text("BODVOD")
                        .font(.system(size: 13, weight: .heavy))
                        .tracking(3)
                }
                .foregroundStyle(ink)

                CharacterFigure(character: character, level: form.level)
                    .frame(height: 280)
                    .padding(.top, 26)

                Text(character.name)
                    .font(.system(size: 34, weight: .heavy))
                    .foregroundStyle(ink)
                    .padding(.top, 14)
                Text("Rank \(form.rank.letter)")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(glow)
                    .padding(.top, 2)

                rankBar
                    .padding(.top, 14)

                HStack(spacing: 34) {
                    stat(
                        "\(form.recentWorkoutsText)/\(form.recentTarget)",
                        label: "Workouts, 4 weeks"
                    )
                    stat("\(coins)", label: "Coins")
                    stat("\(owned.count)/\(TrainingCharacter.allCases.count)", label: "Characters")
                }
                .padding(.top, 26)

                Spacer(minLength: 12)

                HStack(spacing: 6) {
                    ForEach(owned) { other in
                        CharacterFigure(character: other, level: form.level)
                            .frame(width: 30, height: 42)
                            .opacity(other == character ? 1 : 0.7)
                    }
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 32)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .environment(\.colorScheme, scheme)
    }

    private var rankBar: some View {
        VStack(spacing: 6) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14))
                    Capsule()
                        .fill(glow)
                        .frame(width: geometry.size.width * (form.nextRank == nil ? 1 : form.rankProgress))
                }
            }
            .frame(width: 220, height: 6)
            Text(
                form.nextRank.map { "\(Int((form.rankProgress * 100).rounded()))% of the way to rank \($0.letter)" }
                    ?? "Top rank"
            )
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(inkSecondary)
        }
    }

    private func stat(_ value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 22, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(ink)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(inkSecondary)
        }
    }
}

/// "Share my character": draws the card and opens the share sheet with it.
struct CharacterShareButton: View {
    @AppStorage(TrainingCharacter.storageKey) private var stored = TrainingCharacter.kai.rawValue
    @AppStorage(TrainingCharacter.unlockedKey) private var storedUnlocked = ""
    let form: TrainingForm
    let coins: CoinTally

    var body: some View {
        if let image = render() {
            ShareLink(
                item: image,
                preview: SharePreview("My BodVod character", image: image)
            ) {
                Label("Share my character", systemImage: "square.and.arrow.up")
                    .scaledFont(14, weight: .semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.primary)
        }
    }

    @MainActor
    private func render() -> Image? {
        let unlocked = TrainingCharacter.unlocked(from: storedUnlocked)
        let renderer = ImageRenderer(
            content: CharacterShareCard(
                character: TrainingCharacter(stored: stored),
                form: form,
                coins: TrainingCharacter.balance(earned: coins.earned, unlocked: unlocked),
                unlocked: unlocked
            )
        )
        renderer.scale = ShareRender.scale
        renderer.isOpaque = true
        guard let cgImage = renderer.cgImage else { return nil }
        return Image(cgImage, scale: ShareRender.scale, label: Text("My BodVod character"))
    }
}
