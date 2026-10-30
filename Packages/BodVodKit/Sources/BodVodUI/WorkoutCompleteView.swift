import BodVodCore
import SwiftUI

/// The moment a workout is saved: what you did, counted up, any records, and the way
/// to share it.
///
/// Shown straight after "Save workout", while the effort is still fresh. Everything
/// here is also in History, so closing it loses nothing.
struct WorkoutCompleteView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: AppModel
    let session: WorkoutSession

    /// When the count-up began.
    @State private var start = Date()
    /// Flips once, on arrival: pops the badge in, fades the rest up, and plays the
    /// success haptic.
    @State private var appeared = false
    /// Stops redrawing once every number has landed.
    @State private var isSettled = false
    /// Whether the character shows, as on Today.
    @AppStorage(TrainingCharacter.shownKey) private var showsCharacter = true

    private var summary: ShareSummary {
        ShareSummary(session: session, catalog: model.catalog, records: earned.count)
    }

    /// Records that beat something. A lift's first time is a starting point, shown on
    /// its own rather than as a pile of records.
    private var earned: [PersonalRecord] { model.celebratedRecords(fromSession: session.id) }
    private var firstTimes: Int { model.firstTimeExerciseIDs(inSession: session.id).count }
    private var units: UnitSystem { model.profile.units }

    /// Why this workout will not outlast the app, if it will not: the save failed, or
    /// there is nowhere on the phone to save to.
    private var saveProblem: String? {
        if let error = model.storeError {
            return "This workout could not be saved, so it will be gone when the app closes. \(error)"
        }
        return model.storageUnavailableReason
    }

    /// Where the count-up is. Once settled it is exactly finished, whatever frame the
    /// paused timeline last drew.
    private func progress(at date: Date) -> Double {
        isSettled ? 1 : ShareAnimation.progress(after: date.timeIntervalSince(start))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.gutter) {
                    hero
                    if showsCharacter {
                        CharacterFlexCard(
                            pose: FlexPose.pose(for: session, catalog: model.catalog),
                            level: model.trainingForm.level
                        )
                    }
                    if let saveProblem {
                        NoticeBanner(text: saveProblem, symbolName: "exclamationmark.triangle")
                    }
                    stats
                    if !earned.isEmpty {
                        recordsCard
                    }
                    if firstTimes > 0 {
                        firstTimeCard
                    }
                    shareCard
                }
                .padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            .navigationTitle(saveProblem == nil ? "Workout saved" : "Workout not saved")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 720)
        #endif
        .presentationDetents([.large])
        .sensoryFeedback(.success, trigger: appeared)
        .task { await play() }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(spacing: 10) {
            badge
                .padding(.top, 8)
            // The one System line on this screen: the quest is cleared.
            SystemLabel(
                text: earned.isEmpty ? "Quest complete" : "Quest complete · Level up",
                symbolName: "checkmark.seal.fill"
            )
            .padding(.top, 6)
            Text(summary.title)
                .scaledFont(28, weight: .heavy)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Text(whenLine)
                .scaledFont(13, weight: .medium)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var badge: some View {
        let accent = Theme.accent.resolve(scheme)
        return ZStack {
            // A ring that swells out behind the badge as it lands.
            Circle()
                .stroke(accent.opacity(0.22), lineWidth: 10)
                .frame(width: 104, height: 104)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)
                .animation(motion(.easeOut(duration: 0.8).delay(0.15)), value: appeared)
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Theme.accentBright.resolve(scheme), accent],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 80, height: 80)
                .shadow(color: accent.opacity(0.45), radius: 14, x: 0, y: 6)
            Image(systemName: earned.isEmpty ? "checkmark" : "trophy.fill")
                .scaledFont(34, weight: .bold)
                .foregroundStyle(Theme.onAccent.resolve(scheme))
        }
        .scaleEffect(appeared ? 1 : 0.3)
        .opacity(appeared ? 1 : 0)
        .animation(motion(.spring(response: 0.5, dampingFraction: 0.55)), value: appeared)
        .accessibilityHidden(true)
    }

    /// "Saturday 27 September · 6:10–7:02 PM".
    private var whenLine: String {
        let day = session.startedAt.formatted(.dateTime.weekday(.wide).day().month(.wide))
        guard let ended = session.endedAt, ended > session.startedAt else { return day }
        let range = (session.startedAt..<ended).formatted(.interval.hour().minute())
        return "\(day) · \(range)"
    }

    // MARK: Numbers

    private struct Tile: Identifiable {
        let id: String
        let number: String
        let unit: String?
        let symbolName: String
        var isHighlight = false
    }

    private func tiles(_ summary: ShareSummary, at progress: Double) -> [Tile] {
        var tiles: [Tile] = []
        if let seconds = summary.durationSeconds {
            let time = ShareFormat.duration(ShareAnimation.value(seconds, at: progress))
            tiles.append(Tile(id: "Time", number: time.number, unit: time.unit, symbolName: "clock"))
        } else {
            tiles.append(Tile(
                id: "Exercises", number: "\(summary.exerciseCount)", unit: nil,
                symbolName: "list.bullet"
            ))
        }
        let volume = ShareFormat.weight(ShareAnimation.value(summary.volumeKg, at: progress), in: units)
        tiles.append(Tile(id: "Volume", number: volume.number, unit: volume.unit, symbolName: "scalemass"))
        let sets = Int(ShareAnimation.value(Double(summary.workingSets), at: progress).rounded())
        tiles.append(Tile(id: "Sets", number: "\(sets)", unit: nil, symbolName: "square.stack.3d.up"))
        if summary.records > 0 {
            let records = Int(ShareAnimation.value(Double(summary.records), at: progress).rounded())
            tiles.append(Tile(
                id: "Records", number: "\(records)", unit: nil, symbolName: "trophy.fill",
                isHighlight: true
            ))
        } else if summary.durationSeconds != nil {
            tiles.append(Tile(
                id: "Exercises", number: "\(summary.exerciseCount)", unit: nil,
                symbolName: "list.bullet"
            ))
        }
        return tiles
    }

    private var stats: some View {
        let summary = self.summary
        return TimelineView(.animation(minimumInterval: 1.0 / 60, paused: isSettled)) { context in
            let current = self.progress(at: context.date)
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                ForEach(tiles(summary, at: current)) { tile in
                    tileView(tile)
                }
            }
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 14)
        .animation(motion(.easeOut(duration: 0.45).delay(0.1)), value: appeared)
    }

    private func tileView(_ tile: Tile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(tile.id, systemImage: tile.symbolName)
                .scaledFont(11, weight: .semibold)
                .foregroundStyle(
                    tile.isHighlight ? Theme.statusWarning : Theme.inkSecondary.resolve(scheme)
                )
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(tile.number)
                    .scaledFont(28, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                if let unit = tile.unit {
                    Text(unit)
                        .scaledFont(13, weight: .semibold)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12, isEmphasised: tile.isHighlight)
        .accessibilityElement(children: .combine)
    }

    // MARK: Records

    private var recordsCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(
                title: earned.count == 1 ? "A new record" : "\(earned.count) new records",
                subtitle: "Bests you just set",
                info: .records
            )
            ForEach(Array(earned.enumerated()), id: \.element.slotID) { index, record in
                RecordRow(
                    record: record,
                    exerciseName: model.exerciseName(for: record),
                    units: units,
                    isNew: true
                )
                // One after another, once the numbers have landed.
                .opacity(appeared ? 1 : 0)
                .offset(x: appeared ? 0 : 18)
                .animation(
                    motion(.easeOut(duration: 0.4).delay(0.9 + 0.08 * Double(min(index, 8)))),
                    value: appeared
                )
            }
        }
        .card(padding: 12)
    }

    private var firstTimeCard: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "flag.checkered")
                .scaledFont(13, weight: .semibold)
                .foregroundStyle(Theme.accentInk.resolve(scheme))
            Text(
                firstTimes == 1
                    ? "First time for one lift. Today's numbers are its starting point — "
                        + "beat them next time for a record."
                    : "First time for \(firstTimes) lifts. Today's numbers are their starting "
                        + "points — beat them next time for a record."
            )
            .font(.caption)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
        }
        .card(padding: 12)
        .opacity(appeared ? 1 : 0)
        .animation(motion(.easeOut(duration: 0.4).delay(0.9)), value: appeared)
    }

    // MARK: Share

    private var shareCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "Share it",
                subtitle: "Pick a look — add a photo or a video on the next screen"
            )
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(ShareStyle.allCases) { style in
                        NavigationLink {
                            composer(style)
                        } label: {
                            thumbnail(style)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            NavigationLink {
                composer(.bold)
            } label: {
                Label("Share your workout", systemImage: "square.and.arrow.up")
                    .scaledFont(15, weight: .semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.primary)
        }
        .card(padding: 12)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 14)
        .animation(motion(.easeOut(duration: 0.45).delay(0.35)), value: appeared)
    }

    private func composer(_ style: ShareStyle) -> some View {
        ShareComposer(model: model, session: session, initialStyle: style)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    // Closes the whole sheet, not just this screen.
                    Button("Done") { dismiss() }
                }
            }
    }

    private static let thumbnailSize = CGSize(width: 126, height: 224)

    private func thumbnail(_ style: ShareStyle) -> some View {
        let box = Self.thumbnailSize
        let scale = min(box.width / style.size.width, box.height / style.size.height)
        let summary = self.summary

        return VStack(spacing: 6) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: isSettled)) { context in
                ShareCardView(
                    summary: summary,
                    style: style,
                    units: units,
                    progress: progress(at: context.date)
                )
            }
            .scaleEffect(scale)
            .frame(width: style.size.width * scale, height: style.size.height * scale)
            .frame(width: box.width, height: box.height)
            .background {
                // A sticker is see-through; show it over something, as it will be.
                if style == .sticker {
                    LinearGradient(
                        colors: [Color(hex: 0x8A6A4F), Color(hex: 0x3B4A5C)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Theme.gridline.resolve(scheme), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.25), radius: 6, x: 0, y: 3)
            Text(style.title)
                .scaledFont(12, weight: .semibold)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Share as \(style.title)")
        .accessibilityHint(style.hint)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Motion

    /// The animation, or none when Reduce Motion is on.
    private func motion(_ animation: Animation) -> Animation? {
        reduceMotion ? nil : animation
    }

    private func play() async {
        guard !appeared else { return }
        // Whatever an earlier share made is done with.
        ShareFiles.removeAll()
        if reduceMotion {
            start = .distantPast
            isSettled = true
            appeared = true
            return
        }
        start = Date()
        appeared = true
        try? await Task.sleep(for: .seconds(ShareAnimation.countUpSeconds + 0.25))
        guard !Task.isCancelled else { return }
        isSettled = true
    }
}
