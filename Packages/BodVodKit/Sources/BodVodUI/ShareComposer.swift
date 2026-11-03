import BodVodCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#endif

/// A video picked from the library, copied somewhere the app can read it.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = ShareFiles.temporaryURL(named: "BodVod-picked.\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// The export running for the share screen, cancelled when the screen goes away for
/// good — its state is released then — but not when the camera covers it for a moment.
private final class ShareJob {
    var task: Task<Void, Never>?

    deinit {
        task?.cancel()
    }
}

/// A made video, and which card it was made from.
private struct MadeVideo: Equatable {
    let key: String
    let url: URL
}

/// The share screen: pick a look, add a photo or a video if you like, and send it.
///
/// Swipe the preview or use the picker to change the look; tap it to play the
/// count-up again. Everything is made on the phone, and nothing leaves it until you
/// choose where it goes.
struct ShareComposer: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: AppModel
    let session: WorkoutSession

    @State private var style: ShareStyle
    @State private var photo: Image?
    @State private var photoVersion = 0
    @State private var photoItem: PhotosPickerItem?
    @State private var videoItem: PhotosPickerItem?
    /// The finished card, for the share sheet.
    @State private var still: Image?
    /// The animated card, once made — offered only while the card it shows is the one
    /// on screen.
    @State private var cardVideo: MadeVideo?
    /// Your own video with the numbers on it, once made.
    @State private var ownVideo: URL?
    /// What is being made right now, if anything.
    @State private var working: String?
    /// 0…1, or below 0 when there is no way to tell.
    @State private var workProgress: Double = 0
    @State private var message: String?
    @State private var copied = false
    @State private var animationStart = Date()
    /// Which card and replay `animationStart` belongs to; any other starts from zero.
    @State private var animatedKey = ""
    @State private var isSettled = false
    @State private var replays = 0
    @State private var job = ShareJob()
    @AppStorage(TrainingCharacter.storageKey) private var storedCharacter = TrainingCharacter.kai.rawValue
    /// Whether the character flexes on the photo look and over your own video. On to
    /// start with when the character shows on Today.
    @State private var includesCharacter: Bool
    #if os(iOS)
    @State private var camera: CameraPicker.Mode?
    #endif

    init(model: AppModel, session: WorkoutSession, initialStyle: ShareStyle = .bold) {
        self.model = model
        self.session = session
        _style = State(initialValue: initialStyle)
        _includesCharacter = State(
            initialValue: UserDefaults.standard.object(forKey: TrainingCharacter.shownKey) as? Bool ?? true
        )
    }

    private var characterChoice: TrainingCharacter { TrainingCharacter(stored: storedCharacter) }

    /// The character as it goes on the card and video, when included.
    private var shareCharacter: ShareCharacter? {
        guard includesCharacter else { return nil }
        return ShareCharacter(
            character: characterChoice,
            level: model.trainingForm.level,
            pose: FlexPose.pose(for: session, catalog: model.catalog)
        )
    }

    /// How long the preview and the card video move for: the count-up, and the flex
    /// when the card shows the character.
    private var movingSeconds: Double {
        let flexes = includesCharacter && style == .photo
        return max(ShareAnimation.countUpSeconds, flexes ? FlexAnimation.duration : 0)
    }

    private var summary: ShareSummary {
        ShareSummary(
            session: session,
            catalog: model.catalog,
            // Records that beat something; a lift's first time is not one to announce.
            records: model.celebratedRecords(fromSession: session.id).count
        )
    }

    private var units: UnitSystem { model.profile.units }

    /// Changes whenever the card does, so the still is redrawn.
    private var contentKey: String { "\(style.rawValue)-\(photoVersion)-\(includesCharacter)" }

    /// Changes whenever the count-up should play: a new card, or a tap.
    private var animationKey: String { "\(contentKey)-\(replays)" }

    /// The photo look with no photo yet is only a prompt, not something to send.
    private var needsPhoto: Bool { style == .photo && photo == nil }

    private var isWorking: Bool { working != nil }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.gutter) {
                preview
                Picker("Look", selection: $style) {
                    ForEach(ShareStyle.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(isWorking)
                Text(style.hint)
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .frame(maxWidth: .infinity, alignment: .leading)

                characterToggle

                if style == .photo {
                    photoControls
                }
                actions
                ownVideoSection

                if let message {
                    NoticeBanner(text: message, symbolName: "exclamationmark.triangle")
                }

                Text(
                    "Made on this phone. Nothing is uploaded — it goes only where you send it, "
                        + "and never shows your bodyweight."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Share")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $camera) { mode in
            CameraPicker(
                mode: mode,
                onPhoto: { image in useCameraPhoto(image) },
                onVideo: { url in job.task = Task { await overlay(on: url) } },
                onDone: { camera = nil }
            )
            .ignoresSafeArea()
        }
        #endif
        .task(id: contentKey) { redrawStill() }
        .task(id: animationKey) { await playCountUp() }
        .onChange(of: photoItem) { _, item in
            Task { await loadPhoto(item) }
        }
        .onChange(of: videoItem) { _, item in
            guard item != nil else { return }
            job.task = Task { await loadVideo(item) }
        }
    }

    // MARK: Preview

    private var preview: some View {
        let size = style.size
        let scale = min(1, 300 / size.width)
        let summary = self.summary
        let key = animationKey
        let character = shareCharacter

        return TimelineView(.animation(minimumInterval: 1.0 / 60, paused: isSettled)) { context in
            ShareCardView(
                summary: summary,
                style: style,
                units: units,
                progress: progress(at: context.date, for: key),
                photo: photo,
                character: character,
                flexSeconds: flexSeconds(at: context.date, for: key)
            )
        }
        .scaleEffect(scale)
        .frame(width: size.width * scale, height: size.height * scale)
        .background {
            // A sticker is transparent; show it over something, as it will be.
            if style == .sticker {
                LinearGradient(
                    colors: [Color(hex: 0x8A6A4F), Color(hex: 0x3B4A5C)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.4), radius: 14, x: 0, y: 6)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { replays += 1 }
        // Swipe between looks, the way a story template picker works. Alongside the
        // scroll view's own drag, and only for a mostly sideways swipe.
        .simultaneousGesture(
            DragGesture(minimumDistance: 30).onEnded { value in
                guard !isWorking,
                      abs(value.translation.width) > abs(value.translation.height) * 1.5
                else { return }
                let all = ShareStyle.allCases
                guard let index = all.firstIndex(of: style) else { return }
                if value.translation.width < -40, index + 1 < all.count {
                    style = all[index + 1]
                } else if value.translation.width > 40, index > 0 {
                    style = all[index - 1]
                }
            }
        )
        .accessibilityLabel("Preview of the \(style.title) card")
        .accessibilityHint("Swipe for another look, or tap to play it again")
    }

    /// Where the count-up is. A card whose count-up has not started yet shows its
    /// start, so switching looks never flashes the finished card first.
    private func progress(at date: Date, for key: String) -> Double {
        if reduceMotion { return 1 }
        guard animatedKey == key else { return 0 }
        if isSettled { return 1 }
        return ShareAnimation.progress(after: date.timeIntervalSince(animationStart))
    }

    /// Seconds into the flex, the same way: held when finished or with Reduce Motion
    /// on, and at the start for a card whose animation has not begun.
    private func flexSeconds(at date: Date, for key: String) -> Double {
        if reduceMotion { return .infinity }
        guard animatedKey == key else { return 0 }
        if isSettled { return .infinity }
        return date.timeIntervalSince(animationStart)
    }

    // MARK: Character

    private var characterToggle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("\(characterChoice.name) flexing", isOn: $includesCharacter)
                .font(Theme.body)
                .toggleStyle(.switch)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text("On the Photo look and over your own video.")
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
        .disabled(isWorking)
    }

    // MARK: Photo

    private var photoControls: some View {
        HStack(spacing: 8) {
            #if os(iOS)
            if CameraPicker.isAvailable {
                Button {
                    camera = .photo
                } label: {
                    Label("Take photo", systemImage: "camera")
                        .font(.caption)
                }
                .buttonStyle(.secondary)
            }
            #endif
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label("Choose photo", systemImage: "photo.on.rectangle")
                    .font(.caption)
            }
            .buttonStyle(.secondary)
            Spacer()
        }
        .disabled(isWorking)
    }

    // MARK: Sending

    private var actions: some View {
        VStack(spacing: 10) {
            if needsPhoto {
                Text("Take or choose a photo, and your numbers go over it.")
                    .font(.caption)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if let still {
                ShareLink(item: still, preview: SharePreview(summary.title, image: still)) {
                    primaryLabel("Share image", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.primary)
            }

            if style == .sticker {
                Button {
                    copySticker()
                } label: {
                    primaryLabel(copied ? "Copied" : "Copy sticker", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
                Text("Then start a story in Instagram, add your photo, and paste it on.")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if style.makesVideo, !needsPhoto {
                if let cardVideo, cardVideo.key == contentKey {
                    ShareLink(item: cardVideo.url) {
                        primaryLabel("Share video", systemImage: "play.rectangle")
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        job.task = Task { await makeCardVideo() }
                    } label: {
                        primaryLabel("Make it a video", systemImage: "film")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)
                }
            }

            if let working {
                if workProgress >= 0 {
                    ProgressView(value: workProgress) {
                        Text(working).font(.caption2)
                    }
                } else {
                    ProgressView {
                        Text(working).font(.caption2)
                    }
                }
            }
        }
    }

    private var ownVideoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(
                title: "Over your own video",
                subtitle: includesCharacter
                    ? "Film a set or pick a clip, and your numbers and \(characterChoice.name) go on top"
                    : "Film a set or pick a clip, and your numbers go on top"
            )
            HStack(spacing: 8) {
                #if os(iOS)
                if CameraPicker.isAvailable {
                    Button {
                        camera = .video
                    } label: {
                        Label("Record", systemImage: "video")
                            .font(.caption)
                    }
                    .buttonStyle(.secondary)
                }
                #endif
                PhotosPicker(selection: $videoItem, matching: .videos) {
                    Label("Choose video", systemImage: "film.stack")
                        .font(.caption)
                }
                .buttonStyle(.secondary)
                Spacer()
            }
            .disabled(isWorking)
            if let ownVideo {
                ShareLink(item: ownVideo) {
                    primaryLabel("Share your video", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.primary)
                .disabled(isWorking)
            }
        }
        .card(padding: 12)
    }

    private func primaryLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .scaledFont(14, weight: .semibold)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
    }

    // MARK: Work

    private func redrawStill() {
        copied = false
        still = ShareRender.image(
            summary: summary, style: style, units: units, photo: photo, character: shareCharacter
        )
    }

    private func playCountUp() async {
        animationStart = Date()
        animatedKey = animationKey
        // With Reduce Motion on, the card simply appears finished.
        guard !reduceMotion else {
            isSettled = true
            return
        }
        isSettled = false
        try? await Task.sleep(for: .seconds(movingSeconds + 0.25))
        guard !Task.isCancelled else { return }
        isSettled = true
    }

    private func use(_ image: Image) {
        photo = image
        photoVersion += 1
        message = nil
        style = .photo
    }

    #if os(iOS)
    /// A camera photo, drawn the right way up at no more than a story needs.
    private func useCameraPhoto(_ image: UIImage) {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let ratio = min(1, 2160 / max(pixels.width, pixels.height, 1))
        let target = CGSize(width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        use(Image(uiImage: small))
    }
    #endif

    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        defer { photoItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = ShareRender.downsampled(data)
        else {
            message = "That photo could not be opened."
            return
        }
        use(Image(decorative: image, scale: 1))
    }

    private func loadVideo(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        defer { videoItem = nil }
        message = nil
        working = "Opening the video…"
        workProgress = -1
        guard let movie = try? await item.loadTransferable(type: PickedMovie.self) else {
            working = nil
            message = "That video could not be opened."
            return
        }
        await overlay(on: movie.url)
    }

    private func copySticker() {
        guard let image = ShareRender.cgImage(summary: summary, style: .sticker, units: units) else {
            return
        }
        ShareRender.copy(image)
        copied = true
    }

    private func makeCardVideo() async {
        let summary = self.summary
        let style = self.style
        let units = self.units
        let photo = self.photo
        let character = style == .photo ? shareCharacter : nil
        let holdsAfter = movingSeconds
        let key = contentKey
        message = nil
        working = "Making the video…"
        workProgress = 0
        defer { working = nil }

        let url = ShareFiles.temporaryURL(named: "BodVod-\(style.rawValue).mp4")
        do {
            try await StoryVideoMaker.animatedCard(
                to: url,
                holdsAfter: holdsAfter,
                frame: { progress, seconds in
                    ShareRender.cgImage(
                        summary: summary, style: style, units: units,
                        progress: progress, photo: photo,
                        character: character, flexSeconds: seconds
                    )
                },
                onProgress: { value in workProgress = value }
            )
            cardVideo = MadeVideo(key: key, url: url)
        } catch is CancellationError {
            return
        } catch {
            message = "The video could not be made: \(error.localizedDescription)"
        }
    }

    /// Lay the numbers over a clip. The clip is a copy made for this, so it is
    /// removed once used, whether or not that worked.
    private func overlay(on source: URL) async {
        message = nil
        ownVideo = nil
        working = includesCharacter
            ? "Putting your numbers and \(characterChoice.name) on the video…"
            : "Putting your numbers on the video…"
        workProgress = -1
        defer {
            working = nil
            try? FileManager.default.removeItem(at: source)
        }
        guard let sticker = ShareRender.cgImage(summary: summary, style: .sticker, units: units) else {
            message = "The card could not be drawn."
            return
        }

        let output = ShareFiles.temporaryURL(named: "BodVod-your-video.mp4")
        do {
            let flex = shareCharacter.map { ShareRender.flexFrames($0) } ?? []
            try await StoryVideoMaker.overlay(sticker, character: flex, on: source, to: output)
            ownVideo = output
        } catch is CancellationError {
            return
        } catch {
            message = "The video could not be made: \(error.localizedDescription)"
        }
    }
}

/// The share screen as a sheet of its own, from History.
struct ShareWorkoutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: AppModel
    let session: WorkoutSession
    @State private var clearedOldFiles = false

    var body: some View {
        NavigationStack {
            ShareComposer(model: model, session: session)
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
        .onAppear {
            // Whatever an earlier share made is done with.
            guard !clearedOldFiles else { return }
            clearedOldFiles = true
            ShareFiles.removeAll()
        }
    }
}
