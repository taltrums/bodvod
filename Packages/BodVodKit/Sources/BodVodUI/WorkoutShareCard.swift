import BodVodCore
import SwiftUI

// The shared workout, in four looks.
//
// Drawn at story size in points — 360 × 640, rendered at 3× for 1080 × 1920 — and
// always in the dark palette, whatever the phone is set to, so every card looks the
// same wherever it lands. Every card takes a `progress`: 0 is the start of the
// count-up, 1 the finished card. The in-app preview and the exported video both drive
// it, so they move identically.

/// The looks a shared workout can take.
enum ShareStyle: String, CaseIterable, Identifiable {
    case bold, minimal, sticker, photo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bold: "Bold"
        case .minimal: "Minimal"
        case .sticker: "Sticker"
        case .photo: "Photo"
        }
    }

    var hint: String {
        switch self {
        case .bold: "Your numbers, the lifts, and the muscles worked."
        case .minimal: "Just the headline numbers."
        case .sticker: "Transparent — lay it over your own photo in Instagram."
        case .photo: "Your numbers over a photo you take or pick."
        }
    }

    /// Whether it can be a video: a sticker is transparent, and video is not.
    var makesVideo: Bool { self != .sticker }

    /// The canvas, in points. A sticker is only as big as what is on it.
    var size: CGSize {
        self == .sticker ? CGSize(width: 320, height: 250) : CGSize(width: 360, height: 640)
    }
}

/// Numbers as the cards print them: big figure, small unit.
enum ShareFormat {
    static func weight(_ kg: Double, in units: UnitSystem) -> (number: String, unit: String) {
        let shown = max(0, Mass.display(kg, in: units))
        return (shown.formatted(.number.precision(.fractionLength(0))), units.abbreviation)
    }

    /// "1:05 h" past an hour, "48 min" under one.
    static func duration(_ seconds: TimeInterval) -> (number: String, unit: String) {
        let minutes = max(0, Int((seconds / 60).rounded()))
        guard minutes >= 60 else { return ("\(minutes)", "min") }
        return (String(format: "%d:%02d", minutes / 60, minutes % 60), "h")
    }

    /// "5 × 100 kg", or "12 reps" for a lift without a weight.
    static func best(_ lift: ShareSummary.Lift, in units: UnitSystem) -> String {
        guard lift.tracksWeight, lift.bestWeightKg > 0 else {
            return "\(lift.bestReps) rep\(lift.bestReps == 1 ? "" : "s")"
        }
        return "\(lift.bestReps) × " + Mass.formatted(lift.bestWeightKg, in: units)
    }
}

/// One workout, drawn for a story.
struct ShareCardView: View {
    let summary: ShareSummary
    let style: ShareStyle
    let units: UnitSystem
    /// Where the count-up is: 0 at the start, 1 finished.
    var progress: Double = 1
    /// The picture behind the photo style.
    var photo: Image?
    /// The character flexing on the photo style, if it is included.
    var character: ShareCharacter?
    /// Seconds into the flex; infinity for the held pose.
    var flexSeconds: Double = .infinity

    private let scheme = ColorScheme.dark

    var body: some View {
        Group {
            switch style {
            case .bold: bold
            case .minimal: minimal
            case .sticker: sticker
            case .photo: photoCard
            }
        }
        .frame(width: style.size.width, height: style.size.height)
        .clipped()
        .environment(\.colorScheme, scheme)
    }

    // MARK: Bold

    private var bold: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [Color(hex: 0x0C2340), Color(hex: 0x06070A)],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )
            RadialGradient(
                colors: [Theme.series.resolve(scheme).opacity(0.55), .clear],
                center: .topTrailing,
                startRadius: 0,
                endRadius: 340
            )

            VStack(alignment: .leading, spacing: 0) {
                wordmark
                Spacer(minLength: 24)
                dateLine
                Text(summary.title)
                    .font(.system(size: 36, weight: .heavy))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 4)
                if !summary.topMuscles.isEmpty {
                    muscleChips
                        .padding(.top, 12)
                }
                statRow(size: 28)
                    .padding(.top, 26)
                Rectangle()
                    .fill(Color.white.opacity(0.10))
                    .frame(height: 1)
                    .padding(.vertical, 22)
                liftList
                Spacer(minLength: 16)
                recordsBadge
            }
            .padding(30)
        }
    }

    // MARK: Minimal

    private var minimal: some View {
        ZStack {
            Color(hex: 0x06070A)
            VStack(spacing: 0) {
                wordmark
                Spacer()
                let volume = ShareFormat.weight(
                    ShareAnimation.value(summary.volumeKg, at: progress), in: units
                )
                Text(volume.number)
                    .font(.system(size: 76, weight: .heavy))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .monospacedDigit()
                Text("\(volume.unit) lifted")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(inkSecondary)
                HStack(spacing: 40) {
                    if let seconds = summary.durationSeconds {
                        let time = ShareFormat.duration(ShareAnimation.value(seconds, at: progress))
                        stat(time.number, unit: time.unit, label: "Time", size: 30, centered: true)
                    }
                    stat(
                        "\(Int(ShareAnimation.value(Double(summary.workingSets), at: progress).rounded()))",
                        unit: nil, label: "Sets", size: 30, centered: true
                    )
                    if summary.records > 0 {
                        stat("\(summary.records)", unit: nil, label: "PRs", size: 30, centered: true)
                    }
                }
                .padding(.top, 34)
                Spacer()
                Text(summary.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                dateLine
                    .padding(.top, 4)
            }
            .padding(34)
        }
    }

    // MARK: Sticker

    /// Transparent, so it lays over any photo; the shadow keeps white text readable on
    /// a light one.
    private var sticker: some View {
        VStack(spacing: 14) {
            wordmark
            statRow(size: 30, centered: true)
            if summary.records > 0 {
                Label(
                    summary.records == 1 ? "1 personal record" : "\(summary.records) personal records",
                    systemImage: "trophy.fill"
                )
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ink)
                .opacity(progress)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadow(color: .black.opacity(0.45), radius: 6, x: 0, y: 2)
    }

    // MARK: Photo

    private var photoCard: some View {
        ZStack(alignment: .bottomLeading) {
            if let photo {
                photo
                    .resizable()
                    .scaledToFill()
                    .frame(width: style.size.width, height: style.size.height)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [Color(hex: 0x151A21), Color(hex: 0x06070A)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                VStack(spacing: 8) {
                    Image(systemName: "camera")
                        .font(.system(size: 34, weight: .regular))
                    Text("Take or choose a photo")
                        .font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(inkMuted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Scrims top and bottom, so the text reads on any picture.
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom
                )
                .frame(height: 150)
                Spacer()
                LinearGradient(
                    colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom
                )
                .frame(height: 330)
            }

            VStack(alignment: .leading, spacing: 0) {
                wordmark
                Spacer()
                dateLine
                Text(summary.title)
                    .font(.system(size: 32, weight: .heavy))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .padding(.top, 4)
                statRow(size: 26)
                    .padding(.top, 18)
                recordsBadge
                    .padding(.top, 16)
            }
            .padding(28)
            .shadow(color: .black.opacity(0.35), radius: 4, x: 0, y: 1)
        }
        // On the right, above the title and numbers, which take the lower part.
        .overlay(alignment: .bottomTrailing) {
            if let character {
                CharacterFigure(
                    character: character.character,
                    level: character.level,
                    flex: FlexAnimation.flex(character.pose, after: flexSeconds)
                )
                .frame(height: 230)
                .shadow(color: .black.opacity(0.4), radius: 8, x: 0, y: 3)
                .padding(.trailing, 14)
                .padding(.bottom, 230)
            }
        }
    }

    // MARK: Pieces

    private var ink: Color { Theme.inkPrimary.resolve(scheme) }
    private var inkSecondary: Color { Theme.inkSecondary.resolve(scheme) }
    private var inkMuted: Color { Theme.inkMuted.resolve(scheme) }

    private var wordmark: some View {
        HStack(spacing: 6) {
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(size: 13, weight: .bold))
            Text("BODVOD")
                .font(.system(size: 13, weight: .heavy))
                .tracking(3)
        }
        .foregroundStyle(ink)
    }

    private var dateLine: some View {
        Text(summary.date.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
            .font(.system(size: 12, weight: .semibold))
            .tracking(1.5)
            .foregroundStyle(inkSecondary)
    }

    private var muscleChips: some View {
        HStack(spacing: 6) {
            ForEach(summary.topMuscles, id: \.self) { muscle in
                Text(muscle.displayName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.10), in: Capsule())
            }
        }
    }

    /// Time, volume, and sets, counting up together.
    private func statRow(size: CGFloat, centered: Bool = false) -> some View {
        let volume = ShareFormat.weight(ShareAnimation.value(summary.volumeKg, at: progress), in: units)
        let sets = Int(ShareAnimation.value(Double(summary.workingSets), at: progress).rounded())

        return HStack(alignment: .top, spacing: centered ? 28 : 22) {
            if let seconds = summary.durationSeconds {
                let time = ShareFormat.duration(ShareAnimation.value(seconds, at: progress))
                stat(time.number, unit: time.unit, label: "Time", size: size, centered: centered)
            }
            stat(volume.number, unit: volume.unit, label: "Volume", size: size, centered: centered)
            stat("\(sets)", unit: nil, label: "Sets", size: size, centered: centered)
        }
    }

    private func stat(
        _ number: String, unit: String?, label: String, size: CGFloat, centered: Bool
    ) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(number)
                    .font(.system(size: size, weight: .bold))
                    .monospacedDigit()
                if let unit {
                    Text(unit)
                        .font(.system(size: size * 0.45, weight: .semibold))
                        .foregroundStyle(inkSecondary)
                }
            }
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            Text(label.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(inkSecondary)
        }
    }

    /// Each lift with its best set, and a bar for its share of the volume that grows
    /// with the count-up.
    private var liftList: some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(summary.lifts) { lift in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(lift.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(ink)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(ShareFormat.best(lift, in: units))
                            .font(.system(size: 13, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(inkSecondary)
                    }
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.08))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Theme.series.resolve(scheme),
                                            Theme.accentBright.resolve(scheme),
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(
                                    width: max(4, geometry.size.width * lift.volumeShare * min(max(progress, 0), 1))
                                )
                        }
                    }
                    .frame(height: 4)
                }
            }
            if summary.moreLifts > 0 {
                Text("+ \(summary.moreLifts) more")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(inkMuted)
            }
        }
    }

    @ViewBuilder private var recordsBadge: some View {
        if summary.records > 0 {
            Label(
                summary.records == 1 ? "1 personal record" : "\(summary.records) personal records",
                systemImage: "trophy.fill"
            )
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(Color(hex: 0x0B0B0B))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Theme.statusWarning, in: Capsule())
            // Pops in at the end of the count-up.
            .scaleEffect(0.7 + 0.3 * min(max(progress, 0), 1))
            .opacity(min(max(progress, 0), 1))
        }
    }
}
