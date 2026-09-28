import BodVodCore
import SwiftUI

/// A story-sized picture of one workout, for sharing anywhere a picture goes.
///
/// Rendered on the phone and handed to the share sheet; nothing is uploaded, and it
/// goes only where you send it. It shows the workout — exercises, sets, volume,
/// records — and never your bodyweight or anything else about you.
struct WorkoutShareCard: View {
    let session: WorkoutSession
    let catalog: ExerciseCatalog
    let units: UnitSystem
    /// All-time bests this workout set that still stand.
    let records: Int

    /// Rendered in the dark palette whatever the phone is set to, so every shared
    /// card looks the same.
    private let scheme = ColorScheme.dark

    /// Points; rendered at 3× this is 1080 × 1920, a story.
    static let size = CGSize(width: 360, height: 640)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.system(size: 14, weight: .semibold))
                Text("BodVod")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(Theme.accent.resolve(scheme))

            Spacer(minLength: 24)

            Text(session.startedAt, format: .dateTime.weekday(.wide).day().month(.wide))
                .font(.system(size: 15))
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            Text(HistoryFormat.title(session))
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.top, 4)

            HStack(alignment: .top, spacing: 28) {
                figure("Sets", "\(session.completedSets.count)")
                figure("Volume", Mass.formatted(session.totalVolumeLoadKg, in: units))
                if let duration = session.duration, duration > 0 {
                    figure("Time", HistoryFormat.duration(duration))
                }
            }
            .padding(.top, 22)

            Rectangle()
                .fill(Theme.gridline.resolve(scheme))
                .frame(height: 1)
                .padding(.vertical, 22)

            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(session.orderedEntries.prefix(Self.exerciseLimit))) { entry in
                    exerciseRow(entry)
                }
                if session.entries.count > Self.exerciseLimit {
                    Text("+ \(session.entries.count - Self.exerciseLimit) more")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
            }

            Spacer(minLength: 24)

            if records > 0 {
                Label(
                    records == 1 ? "1 personal record" : "\(records) personal records",
                    systemImage: "trophy.fill"
                )
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.statusWarning)
            }
        }
        .padding(32)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Theme.plane.resolve(scheme))
        .environment(\.colorScheme, scheme)
    }

    /// More than this and the card turns into a list nobody reads.
    private static let exerciseLimit = 6

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
    }

    /// An exercise and its heaviest set, which is what people ask about.
    private func exerciseRow(_ entry: ExerciseEntry) -> some View {
        let exercise = catalog.exercise(id: entry.exerciseID)
        let tracksWeight = exercise?.loadStyle.tracksWeight ?? true
        let best = entry.completedWorkingSets.max {
            ($0.weightKg, $0.reps) < ($1.weightKg, $1.reps)
        }

        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(exercise?.name ?? entry.exerciseID)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .lineLimit(1)
            Spacer(minLength: 8)
            if let best {
                Text(HistoryFormat.load(best, tracksWeight: tracksWeight, units: units))
                    .font(.system(size: 14))
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            }
        }
    }
}

/// The share sheet's front: the picture as it will look, and the button.
struct ShareWorkoutSheet: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: AppModel
    let session: WorkoutSession

    @State private var image: Image?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.gutter) {
                    if let image {
                        image
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 440)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius))

                        ShareLink(
                            item: image,
                            preview: SharePreview(HistoryFormat.title(session), image: image)
                        ) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        ProgressView()
                            .padding(.vertical, 40)
                    }

                    Text(
                        "Sized for a story. It shows this workout — never your bodyweight or "
                            + "anything else in BodVod — and is made on this phone: it goes "
                            + "only where you send it."
                    )
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            .navigationTitle("Share workout")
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
        .frame(minWidth: 420, minHeight: 600)
        #endif
        .presentationDetents([.large])
        .task { image = render() }
    }

    private func render() -> Image? {
        let card = WorkoutShareCard(
            session: session,
            catalog: model.catalog,
            units: model.profile.units,
            records: model.records(fromSession: session.id).count
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        guard let cgImage = renderer.cgImage else { return nil }
        return Image(cgImage, scale: 3, label: Text("Picture of this workout"))
    }
}
