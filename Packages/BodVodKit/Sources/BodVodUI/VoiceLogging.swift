#if os(iOS)
import AVFAudio
import BodVodCore
import Observation
import Speech
import SwiftUI
import UIKit

/// Logging a set by saying it: "bench press, 60 kilos, 8 reps".
///
/// Listens only after a tap, stops by itself when you pause, and turns speech into
/// text on the iPhone: recognition is required to run on the device, and when the
/// device can't, voice logging stays off rather than sending audio anywhere. The
/// microphone can be the iPhone's own or one in earphones, headphones or glasses.
@MainActor
@Observable
final class VoiceLogger {
    private static let enabledKey = "voiceLogging.enabled"

    private(set) var isEnabled = UserDefaults.standard.bool(forKey: enabledKey)
    private(set) var isListening = false
    /// What has been heard so far while listening.
    private(set) var transcript = ""
    /// Why voice logging can't be used right now, in plain words.
    private(set) var problem: String?
    /// Set when the fix is in the iPhone's Settings app.
    private(set) var needsSettings = false

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var stopTimer: Task<Void, Never>?
    @ObservationIgnored private var limitTimer: Task<Void, Never>?
    @ObservationIgnored private var onHeard: ((String) -> Void)?

    /// How long a pause ends listening, once something has been said.
    private static let pause: Duration = .milliseconds(1600)
    /// How long to wait for the first word.
    private static let firstWordWait: Duration = .seconds(6)
    /// The longest one listen lasts.
    private static let longest: Duration = .seconds(15)

    // MARK: Turning it on

    func setEnabled(_ enabled: Bool) async {
        if enabled, let problem = await prepare() {
            self.problem = problem
            isEnabled = false
        } else {
            if !enabled { cancel() }
            problem = nil
            needsSettings = false
            isEnabled = enabled
        }
        UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
    }

    /// Ask for the microphone and speech recognition, and check speech can be turned
    /// into text on this iPhone. Returns what is in the way, if anything.
    private func prepare() async -> String? {
        needsSettings = false
        switch await Self.speechAuthorization() {
        case .authorized:
            break
        case .denied, .restricted:
            needsSettings = true
            return "Speech recognition is off for BodVod. You can allow it in Settings."
        default:
            return "Speech recognition wasn't allowed."
        }
        guard await Self.microphoneAuthorization() else {
            needsSettings = true
            return "The microphone is off for BodVod. You can allow it in Settings."
        }
        let recognizer = Self.makeRecognizer()
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            return "This iPhone can't turn speech into text on the device for English, so voice logging stays off."
        }
        self.recognizer = recognizer
        return nil
    }

    nonisolated private static func speechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }

    nonisolated private static func microphoneAuthorization() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    /// English, the language the app reads sets in: the phone's own English if it
    /// uses one, so accents are heard as well as they can be.
    private static func makeRecognizer() -> SFSpeechRecognizer? {
        let current = Locale.current
        let locale = current.language.languageCode == .english ? current : Locale(identifier: "en-US")
        return SFSpeechRecognizer(locale: locale)
    }

    // MARK: Listening

    /// Start listening. `onHeard` gets what was said once you pause.
    func start(expecting words: [String], onHeard: @escaping (String) -> Void) async {
        guard isEnabled, !isListening else { return }
        if let problem = await prepare() {
            self.problem = problem
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            problem = "Speech recognition isn't available right now. Try again in a moment."
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = words + ["reps", "kilos", "pounds", "in reserve", "done"]

        do {
            let session = AVAudioSession.sharedInstance()
            // Bluetooth so the microphone in earphones or glasses is used when they
            // are connected.
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.allowBluetooth, .duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let input = engine.inputNode
            guard input.outputFormat(forBus: 0).channelCount > 0 else {
                throw VoiceLoggerError.noMicrophone
            }
            Self.installTap(on: input, feeding: request)
            engine.prepare()
            try engine.start()
        } catch {
            tearDown()
            problem = "The microphone couldn't start. Try again in a moment."
            return
        }

        self.request = request
        self.onHeard = onHeard
        transcript = ""
        problem = nil
        isListening = true
        // Held only until listening ends, which a timer guarantees.
        task = Self.recognize(with: recognizer, request: request) { text, ended in
            Task { @MainActor in self.update(text, ended: ended) }
        }
        stopTimer = after(Self.firstWordWait)
        limitTimer = after(Self.longest)
    }

    /// Stop now and use what was heard.
    func finish() {
        guard isListening else { return }
        let heard = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let deliver = onHeard
        tearDown()
        if heard.isEmpty {
            problem = "Didn't hear a set. Tap Say a set and try again."
        } else {
            deliver?(heard)
        }
    }

    /// Stop and forget what was heard: the app went to the background, the workout
    /// ended, or voice logging was turned off.
    func cancel() {
        guard isListening else { return }
        tearDown()
    }

    func clearProblem() {
        problem = nil
    }

    private func update(_ text: String?, ended: Bool) {
        guard isListening else { return }
        if let text, !text.isEmpty {
            transcript = text
            stopTimer?.cancel()
            stopTimer = after(Self.pause)
        }
        if ended { finish() }
    }

    private func after(_ delay: Duration) -> Task<Void, Never> {
        Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.finish()
        }
    }

    private func tearDown() {
        stopTimer?.cancel()
        limitTimer?.cancel()
        stopTimer = nil
        limitTimer = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        onHeard = nil
        isListening = false
        transcript = ""
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // Outside the main actor: the tap and the recognition callback run on audio and
    // speech threads, and a closure made on the main actor would trap there.

    nonisolated private static func installTap(
        on input: AVAudioInputNode,
        feeding request: SFSpeechAudioBufferRecognitionRequest
    ) {
        let box = RequestBox(request)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            box.request.append(buffer)
        }
    }

    nonisolated private static func recognize(
        with recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onUpdate: @escaping @Sendable (String?, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            onUpdate(result?.bestTranscription.formattedString, result?.isFinal == true || error != nil)
        }
    }
}

private enum VoiceLoggerError: Error {
    case noMicrophone
}

/// The request is only appended to from the audio thread while listening, and only
/// ended on the main actor after the tap is removed.
private final class RequestBox: @unchecked Sendable {
    let request: SFSpeechAudioBufferRecognitionRequest
    init(_ request: SFSpeechAudioBufferRecognitionRequest) { self.request = request }
}

// MARK: - In the workout

/// "Say a set", under the workout header: tap, say it, and it is logged, with an
/// Undo for when it was heard wrong.
struct VoiceLogControl: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(WorkoutAudio.self) private var workoutAudio: WorkoutAudio?
    let model: AppModel
    let voice: VoiceLogger
    /// Called after a set is logged, so a rest can start as it does after a tap.
    let onLogged: (VoiceLoggedSet) -> Void
    let onUndo: (VoiceLoggedSet) -> Void

    @State private var note: Note?
    @State private var showsHowTo = false

    private enum Note: Equatable {
        case logged(VoiceLoggedSet)
        case problem(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    if voice.isListening {
                        voice.finish()
                    } else {
                        listen()
                    }
                } label: {
                    if voice.isListening {
                        Label("Listening… tap when done", systemImage: "waveform")
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                    } else {
                        Label("Say a set", systemImage: "mic.fill")
                    }
                }
                .buttonStyle(.secondaryFullWidth)
                .accessibilityHint("Say the exercise, weight and reps, like bench press, 60 kilos, 8 reps.")

                Button {
                    showsHowTo = true
                } label: {
                    Image(systemName: "questionmark.circle")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .accessibilityLabel("How to log a set by voice")
            }

            if !voice.isEnabled, !voice.isListening, voice.problem == nil, note == nil {
                Text("Tap the mic and say what you did. The first time, BodVod asks to use the microphone.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if voice.isListening {
                Text(voice.transcript.isEmpty ? "Say it like \u{201C}bench press, 60 kilos, 8 reps\u{201D}" : voice.transcript)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            } else if let problem = voice.problem {
                problemRow(problem)
            } else if let note {
                switch note {
                case .logged(let logged):
                    loggedRow(logged)
                case .problem(let text):
                    problemRow(text)
                }
            }
        }
        .animation(.snappy, value: voice.isListening)
        .animation(.snappy, value: note)
        .sensoryFeedback(.success, trigger: note) { _, new in
            if case .some(.logged) = new { return true }
            return false
        }
        .sheet(isPresented: $showsHowTo) {
            NavigationStack {
                ScrollView {
                    VoiceHowTo()
                        .padding(Theme.gutter)
                }
                .background(Theme.plane.resolve(scheme))
                .navigationTitle("Log sets by voice")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showsHowTo = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .task(id: note) {
            // A logged set's note goes after a while; a problem stays until the next try.
            guard case .some(.logged) = note else { return }
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { note = nil }
        }
    }

    private func listen() {
        note = nil
        voice.clearProblem()
        workoutAudio?.hush()
        Task {
            // The first tap turns voice logging on, which asks for the microphone and
            // speech recognition. If either is refused, the problem shows below.
            if !voice.isEnabled {
                await voice.setEnabled(true)
                guard voice.isEnabled else { return }
            }
            await voice.start(expecting: model.voiceLoggingExerciseNames) { heard in
                handle(model.logSpokenSet(heard))
            }
        }
    }

    private func handle(_ result: VoiceLogResult) {
        switch result {
        case .logged(let logged):
            note = .logged(logged)
            onLogged(logged)
            workoutAudio?.speak("Logged. " + logged.spoken)
        case .notInWorkout(let name):
            note = .problem("\(name) isn't in this workout. Add it, then say the set again.")
        case .unclearExercise:
            note = .problem("More than one exercise fits. Say its full name.")
        case .notUnderstood(let heard):
            note = .problem("Heard \u{201C}\(heard)\u{201D}, but not a set. Try \u{201C}60 kilos, 8 reps\u{201D}.")
        case .nothingLeft:
            note = .problem("No exercise in this workout has a set left to log.")
        }
    }

    private func loggedRow(_ logged: VoiceLoggedSet) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.statusGood)
            Text("Logged \(logged.summary)")
                .font(Theme.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Undo") {
                onUndo(logged)
                note = nil
            }
            .buttonStyle(.secondary)
        }
    }

    private func problemRow(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(text, systemImage: "mic.slash")
                .font(Theme.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            if voice.needsSettings, voice.problem == text {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.secondary)
            }
        }
    }
}

// MARK: - How to

/// The short how-to: connecting earphones or glasses, hearing cues, and what to say.
/// Shown in Settings › Voice and from the ? beside Say a set.
struct VoiceHowTo: View {
    @Environment(\.colorScheme) private var scheme

    private let steps: [(symbol: String, title: String, detail: String)] = [
        (
            "headphones",
            "Connect your earphones or glasses",
            "Pair them in the iPhone's Bluetooth settings, or plug them in. AirPods, other headphones and audio glasses such as Meta glasses all work."
        ),
        (
            "speaker.wave.2",
            "Turn on spoken prompts",
            "In Settings › Voice, turn on Spoken workout prompts and pick your earphones as the audio output. Tap Test spoken prompt to check. Prompts never play through the phone's speaker."
        ),
        (
            "mic",
            "Tap Say a set in a workout",
            "The mic button sits under the workout header. The first time, allow the microphone and speech recognition when asked. Speech is turned into text on this iPhone."
        ),
        (
            "figure.strengthtraining.traditional",
            "Say what you did",
            "There's no wake word: tap first, then speak. BodVod stops listening when you pause, logs the set and starts your rest."
        ),
    ]

    private let examples: [(said: String, meaning: String)] = [
        ("Bench press, 60 kilos, 8 reps", "logs your next bench press set"),
        ("8 reps at 60", "logs the exercise you're on"),
        ("Squat, 100 kilos for 5, 2 in reserve", "adds reps in reserve"),
        ("Done", "logs the next set as planned"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gutter) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(index + 1)")
                            .scaledFont(13, weight: .bold, design: .rounded)
                            .foregroundStyle(Theme.accentInk.resolve(scheme))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Theme.surfaceRaised.resolve(scheme)))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Label(step.title, systemImage: step.symbol)
                                .font(Theme.headline)
                                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                            Text(step.detail)
                                .font(Theme.caption)
                                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .card(padding: 12)

            VStack(alignment: .leading, spacing: 10) {
                Text("What to say")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                ForEach(examples, id: \.said) { example in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\u{201C}\(example.said)\u{201D}")
                            .font(Theme.body.weight(.semibold))
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        Text(example.meaning)
                            .font(Theme.caption)
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    }
                }
                Text("Say kilos or pounds, or leave it out to use your units. If a set goes in wrong, tap Undo.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                Label {
                    Text("Without touching the phone: say \u{201C}Hey Siri, log a set in BodVod\u{201D} through AirPods, or put it on the Action Button in the Shortcuts app. Siri asks what you did. Siri does this listening, under Apple's Siri privacy rules.")
                } icon: {
                    Image(systemName: "waveform.badge.mic")
                }
                .font(Theme.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }
            .card(padding: 12)
        }
    }
}
#endif
