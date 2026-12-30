import BodVodCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Beginner-facing setup and movement cues, shared by the catalog and workout.
struct ExerciseGuideSheet: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    /// Optional so the sheet still works outside ``RootView``; ruling the exercise out
    /// is then simply not offered.
    @Environment(AppModel.self) private var model: AppModel?

    let exercise: Exercise
    @State private var showingTrainingDetails = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                heading
                TrainingAnatomy(exercises: [exercise], figureHeight: 155)
                    .card(padding: 12)
                ExercisePoseImages(exercise: exercise)

                if !exercise.cues.setup.isEmpty {
                    cueCard(
                        title: "Set up",
                        text: exercise.cues.setup,
                        symbol: "figure.stand"
                    )
                }
                if !exercise.cues.execution.isEmpty {
                    cueCard(
                        title: "Do each rep",
                        text: exercise.cues.execution,
                        symbol: "figure.strengthtraining.traditional"
                    )
                }
                if !exercise.cues.mistake.isEmpty {
                    cueCard(
                        title: "Watch for",
                        text: exercise.cues.mistake,
                        symbol: "exclamationmark.triangle",
                        isWarning: true
                    )
                }
                trainingDetails
                exclusionControl
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .scaledFont(12, weight: .semibold)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .padding(10)
                    .background(Theme.surfaceRaised.resolve(scheme), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close form guide")
            .padding(Theme.gutter)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Form guide")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accentInk.resolve(scheme))
            Text(exercise.name)
                .scaledFont(23, weight: .semibold)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)

            Text(exercise.primaryMuscles.map(\.displayName).joined(separator: ", "))
                .font(.subheadline)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))

            Label(equipmentSummary, systemImage: "dumbbell")
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                metadataLine
                VStack(alignment: .leading, spacing: 6) {
                    metadataLine
                }
            }
        }
        .padding(.trailing, 34)
    }

    private var equipmentSummary: String {
        exercise.equipment.isEmpty
            ? "Bodyweight"
            : exercise.equipment.map(\.displayName).sorted().joined(separator: ", ")
    }

    private var metadataLine: some View {
        HStack(spacing: 7) {
            metadataPill(exercise.skill.rawValue.capitalized, symbol: "chart.bar")
            metadataPill(exercise.pattern.displayName, symbol: "figure.strengthtraining.traditional")
        }
    }

    private func metadataPill(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption2.weight(.medium))
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Theme.surfaceRaised.resolve(scheme), in: Capsule())
    }

    private func cueCard(
        title: String,
        text: String,
        symbol: String,
        isWarning: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: symbol)
                .scaledFont(13, weight: .semibold)
                .foregroundStyle(isWarning ? Theme.statusCritical : Theme.inkPrimary.resolve(scheme))
            Text(text)
                .scaledFont(15)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .card(padding: 12)
    }

    private var trainingDetails: some View {
        DisclosureGroup(isExpanded: $showingTrainingDetails) {
            VStack(alignment: .leading, spacing: 7) {
                detail(
                    "Equipment",
                    exercise.equipment.isEmpty
                        ? "Bodyweight"
                        : exercise.equipment.map(\.displayName).sorted().joined(separator: ", ")
                )
                if exercise.supportsRepLogging {
                    detail("Rep range", exercise.suitableRepRange.description)
                } else {
                    detail("Workout logging", "Reference only. Timed and distance sets aren’t supported yet.")
                }
                detail("Rest", "\(exercise.defaultRestSeconds)s")
                detail(
                    "Systemic cost",
                    exercise.systemicCost.formatted(.number.precision(.fractionLength(2)))
                )
                detail(
                    "Stim-to-fatigue",
                    exercise.stimulusToFatigue.formatted(.number.precision(.fractionLength(2)))
                )
                if !exercise.jointStress.isEmpty {
                    detail(
                        "Joint stress",
                        exercise.jointStress
                            .sorted { $0.value > $1.value }
                            .map { "\($0.key.displayName) "
                                + "\($0.value.formatted(.number.precision(.fractionLength(2))))" }
                            .joined(separator: ", ")
                    )
                }
            }
            .padding(.top, 8)
        } label: {
            Text("Training details")
                .scaledFont(13, weight: .semibold)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
        }
        .tint(Theme.accentInk.resolve(scheme))
        .card(padding: 12)
    }

    /// "Never suggest this", for an exercise that hurts or that you will not do.
    @ViewBuilder private var exclusionControl: some View {
        if let model {
            let isExcluded = model.isExcluded(exerciseID: exercise.id)
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    model.setExercise(exercise.id, excluded: !isExcluded)
                } label: {
                    Label(
                        isExcluded ? "Suggest this exercise again" : "Never suggest this exercise",
                        systemImage: isExcluded ? "arrow.uturn.backward" : "hand.raised"
                    )
                    .font(.caption)
                }
                .buttonStyle(.secondary)

                Text(
                    isExcluded
                        ? "Ruled out: plans, Build my own, and routines all leave it out."
                        : "For an exercise that hurts or that you will not do. Undo it here "
                            + "or in Settings → Injuries and limits."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }
            .card(padding: 12)
        }
    }

    private func detail(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .frame(width: 110, alignment: .leading)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            Text(value)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
    }
}

private struct ExercisePoseImages: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let exercise: Exercise
    private let references: ExerciseGuideImageReferences?
    @State private var startImage: Image?
    @State private var peakImage: Image?
    @State private var mainImage: Image?
    @State private var isLoading: Bool
    private let note: String?
    private let video: ExerciseGuideVideo?

    init(exercise: Exercise) {
        self.exercise = exercise
        let references = ExerciseGuideMedia.references(for: exercise.id)
        self.references = references
        _startImage = State(initialValue: nil)
        _peakImage = State(initialValue: nil)
        _mainImage = State(initialValue: nil)
        _isLoading = State(initialValue: references != nil)
        note = references?.note
        video = references?.video
    }

    private var hasPicture: Bool {
        startImage != nil || peakImage != nil || mainImage != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Movement reference")
                .scaledFont(13, weight: .semibold)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))

            if let startImage, let peakImage {
                if reduceMotion {
                    HStack(spacing: 8) {
                        poseCard(startImage, label: ExercisePoseLoop.startLabel)
                        poseCard(peakImage, label: ExercisePoseLoop.peakLabel)
                    }
                } else {
                    ExercisePoseLoop(
                        exerciseName: exercise.name,
                        startImage: startImage,
                        peakImage: peakImage
                    )
                }
            } else if let image = startImage ?? mainImage ?? peakImage {
                poseCard(image, label: "Movement")
            } else if isLoading {
                ProgressView("Loading movement reference")
                    .frame(maxWidth: .infinity, minHeight: 122)
                    .padding(10)
                    .background(Theme.surfaceRaised.resolve(scheme))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
            } else if video == nil {
                VStack(spacing: 7) {
                    Image(systemName: "figure.strengthtraining.traditional")
                        .scaledFont(34)
                    Text("A reference illustration is not available for this exercise yet.")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(maxWidth: .infinity, minHeight: 122)
                .padding(10)
                .background(Theme.surfaceRaised.resolve(scheme))
                .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
            }

            // Some exercises borrow the illustration of a close variant (another
            // implement, or both arms at once). Say so instead of letting it pass.
            if let note {
                Label(note, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if hasPicture {
                Link(
                    "Exercise data by RepDB (repdb.co)",
                    destination: URL(string: "https://repdb.co")!
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }

            if let video {
                ExerciseVideoDemo(video: video)
                    .padding(.top, hasPicture ? 4 : 0)
            }
        }
        .task(id: exercise.id) {
            startImage = nil
            peakImage = nil
            mainImage = nil
            isLoading = references != nil
            guard let references else {
                isLoading = false
                return
            }

            async let startData = ExerciseGuideMedia.loadData(named: references.start)
            async let peakData = ExerciseGuideMedia.loadData(named: references.peak)
            async let mainData = ExerciseGuideMedia.loadData(named: references.main)
            let (start, peak, main) = await (startData, peakData, mainData)
            guard !Task.isCancelled else { return }

            startImage = ExerciseGuideMedia.makeImage(from: start)
            peakImage = ExerciseGuideMedia.makeImage(from: peak)
            mainImage = ExerciseGuideMedia.makeImage(from: main)
            isLoading = false
        }
    }

    private func poseCard(_ image: Image, label: String) -> some View {
        VStack(spacing: 4) {
            image
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(height: 158)
                .accessibilityLabel("\(label) position for \(exercise.name)")
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
        .padding(6)
        .frame(maxWidth: .infinity)
        .background(Theme.surfaceRaised.resolve(scheme))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
    }
}

/// A short loop between the two bundled stills, so the movement reads at a glance.
/// It only cross-fades the existing pictures; no new frames are drawn. Tapping the
/// picture pauses it, and tapping a phase holds that position.
private struct ExercisePoseLoop: View {
    static let startLabel = "Start"
    static let peakLabel = "End position"
    private static let holdSeconds = 1.1
    private static let fadeSeconds = 0.45

    @Environment(\.colorScheme) private var scheme

    let exerciseName: String
    let startImage: Image
    let peakImage: Image

    @State private var showsPeak = false
    @State private var isPlaying = true

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    startImage
                        .resizable()
                        .scaledToFit()
                        .opacity(showsPeak ? 0 : 1)
                    peakImage
                        .resizable()
                        .scaledToFit()
                        .opacity(showsPeak ? 1 : 0)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 230)

                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .scaledFont(11, weight: .semibold)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .padding(8)
                    .background(Theme.surface.resolve(scheme).opacity(0.85), in: Circle())
                    .padding(2)
            }
            .contentShape(Rectangle())
            .onTapGesture { isPlaying.toggle() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "\(showsPeak ? Self.peakLabel : Self.startLabel) position for \(exerciseName)"
            )
            .accessibilityHint(isPlaying ? "Pauses the movement loop" : "Plays the movement loop")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { isPlaying.toggle() }

            HStack(spacing: 6) {
                phaseChip(Self.startLabel, isCurrent: !showsPeak) { hold(peak: false) }
                phaseChip(Self.peakLabel, isCurrent: showsPeak) { hold(peak: true) }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity)
        .background(Theme.surfaceRaised.resolve(scheme))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .task(id: isPlaying) {
            guard isPlaying else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.holdSeconds))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: Self.fadeSeconds)) {
                    showsPeak.toggle()
                }
            }
        }
    }

    private func hold(peak: Bool) {
        isPlaying = false
        withAnimation(.easeInOut(duration: Self.fadeSeconds)) {
            showsPeak = peak
        }
    }

    private func phaseChip(_ title: String, isCurrent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(
                    isCurrent ? Theme.accentInk.resolve(scheme) : Theme.inkMuted.resolve(scheme)
                )
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    isCurrent ? Theme.accent.resolve(scheme).opacity(0.14) : Color.clear,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show the \(title.lowercased()) position")
    }
}

private struct ExerciseGuideImageReferences: Decodable, Sendable {
    let start: String?
    let peak: String?
    let main: String?
    /// Shown under the picture when it is a close variant rather than this exact exercise.
    let note: String?
    /// A YouTube demo, for exercises with no picture or one the stills can't show well.
    let video: ExerciseGuideVideo?
}

private enum ExerciseGuideMedia {
    private static let imageReferences: [String: ExerciseGuideImageReferences] = {
        guard let url = Bundle.module.url(
            forResource: "exercise-guide-images",
            withExtension: "json",
            subdirectory: "ExerciseGuides"
        ), let data = try? Data(contentsOf: url) else {
            return [:]
        }
        return (try? JSONDecoder().decode(
            [String: ExerciseGuideImageReferences].self,
            from: data
        )) ?? [:]
    }()

    static func references(for exerciseID: String) -> ExerciseGuideImageReferences? {
        imageReferences[exerciseID]
    }

    @MainActor
    static func loadData(named name: String?) async -> Data? {
        guard let name else { return nil }
        guard let url = Bundle.module.url(
            forResource: name,
            withExtension: "webp",
            subdirectory: "ExerciseGuides"
        ) else {
            return nil
        }

        // Resource reads happen away from the UI actor so opening a form guide
        // does not synchronously block the sheet animation.
        return await Task.detached(priority: .userInitiated) {
            try? Data(contentsOf: url)
        }.value
    }

    @MainActor
    static func makeImage(from data: Data?) -> Image? {
        guard let data else { return nil }
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        return Image(uiImage: image)
        #elseif canImport(AppKit)
        guard let image = NSImage(data: data) else { return nil }
        return Image(nsImage: image)
        #else
        return nil
        #endif
    }
}
