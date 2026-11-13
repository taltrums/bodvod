#if os(iOS)
import AVFAudio
import AVKit
import BodVodCore
import Combine
import Observation
import SwiftUI

/// Spoken workout cues for earphones, headphones or glasses: wired, USB-C or Bluetooth.
/// Never the phone's own speaker, so a gym doesn't hear your next set.
@MainActor
@Observable
final class WorkoutAudio {
    private static let enabledKey = "workoutAudio.enabled"
    private(set) var isEnabled = UserDefaults.standard.bool(forKey: enabledKey)
    private(set) var outputName: String?
    private var isForeground = false
    private var isInterrupted = false
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var restTask: Task<Void, Never>?

    init() {
        synthesizer.usesApplicationAudioSession = false
        refreshRoute()
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if !enabled { stop() }
    }

    func setForeground(_ active: Bool) {
        isForeground = active
        if !active { stop() }
    }

    func refreshRoute() {
        outputName = AVAudioSession.sharedInstance().currentRoute.outputs.first {
            [.headphones, .usbAudio, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
                .contains($0.portType)
        }?.portName
        if outputName == nil { synthesizer.stopSpeaking(at: .immediate) }
    }

    func speak(_ text: String) {
        refreshRoute()
        guard isEnabled, isForeground, !isInterrupted, outputName != nil else { return }
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(AVSpeechUtterance(string: text))
    }

    func scheduleRest(_ rest: RestPeriod?, nextPrompt: String?) {
        restTask?.cancel()
        restTask = nil
        guard isEnabled, isForeground, !isInterrupted, let rest else { return }
        let remaining = rest.endsAt.timeIntervalSinceNow
        guard remaining > 0 else { return }
        restTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(remaining))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.speak(nextPrompt.map { "Rest is up. " + $0 } ?? "Rest is up.")
        }
    }

    /// Stop talking without dropping a rest cue still to come: about to listen.
    func hush() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    func stop() {
        restTask?.cancel()
        restTask = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    func setInterrupted(_ interrupted: Bool) {
        isInterrupted = interrupted
        if interrupted { stop() }
    }
}

/// Keeps audio owned by the app shell when the user switches tabs or themes.
struct WorkoutAudioIntegration: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    let model: AppModel
    let isCovered: Bool
    @State private var audio = WorkoutAudio()
    @State private var voice = VoiceLogger()

    func body(content: Content) -> some View {
        content
            .environment(audio)
            .environment(voice)
            .onChange(of: scenePhase, initial: true) { _, _ in updateLifecycle() }
            .onChange(of: isCovered) { _, _ in updateLifecycle() }
            .onChange(of: audio.isEnabled) { _, _ in updateRest() }
            .onChange(of: model.activeRest) { old, rest in
                if let rest, old == nil, !model.isLoggingPastWorkout {
                    let remaining = Int(rest.endsAt.timeIntervalSinceNow.rounded(.up))
                    if remaining > 0 { audio.speak("Rest for \(remaining) seconds.") }
                }
                updateRest()
            }
            .onChange(of: model.activeSession) { _, session in
                if session == nil {
                    audio.stop()
                    voice.cancel()
                }
                updateRest()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
                .receive(on: RunLoop.main)) { _ in
                audio.refreshRoute()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                .receive(on: RunLoop.main)) { notification in
                guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
                audio.setInterrupted(type == AVAudioSession.InterruptionType.began.rawValue)
                updateRest()
            }
    }

    private func updateLifecycle() {
        audio.setForeground(scenePhase == .active && !isCovered)
        if scenePhase != .active || isCovered { voice.cancel() }
        audio.refreshRoute()
        updateRest()
    }

    private func updateRest() {
        let rest = model.activeSession == nil || model.isLoggingPastWorkout ? nil : model.activeRest
        audio.scheduleRest(rest, nextPrompt: model.nextSetAudioPrompt(after: rest?.entryID))
    }
}

extension AppModel {
    func nextSetAudioPrompt(after entryID: UUID? = nil) -> String? {
        guard let session = activeSession else { return nil }
        let next = session.nextPendingEntry(after: entryID ?? session.lastLoggedEntryID)
        guard let next, let set = next.nextPendingSet,
              let exercise = catalog.exercise(id: next.exerciseID), exercise.supportsRepLogging
        else { return nil }

        var text = "\(exercise.name). \(set.kind == .warmup ? "Warm-up" : "Next set"), \(set.reps) reps."
        if exercise.loadStyle.tracksWeight, set.weightKg != 0 {
            let amount = Mass.formatted(abs(set.weightKg), in: profile.units, includeUnit: false)
            let unit = profile.units == .metric ? "kilograms" : "pounds"
            text += " \(amount) \(unit)"
            if set.weightKg < 0 { text += " of assistance" }
            if exercise.loadStyle == .dumbbellPair { text += " per hand" }
            text += "."
        }
        return text
    }
}

struct WorkoutAudioSettings: View {
    @Environment(\.colorScheme) private var scheme
    let audio: WorkoutAudio
    let voice: VoiceLogger?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                Text("Hear your next set and rest cues in your earphones, headphones or audio glasses. Connect them to your iPhone, then choose them as the audio output below.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))

                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Spoken workout prompts", isOn: Binding(
                        get: { audio.isEnabled }, set: { audio.setEnabled($0) }
                    ))
                    .font(Theme.body)
                    Text("Hear rest cues and the next exercise, reps and weight while BodVod is open. Rest notifications can alert you when the phone is locked.")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)

                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Audio output").font(Theme.headline)
                            Text(audio.outputName ?? "Connect earphones or headphones")
                                .font(Theme.caption)
                                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        }
                        Spacer()
                        WorkoutAudioRoutePicker()
                            .frame(width: 44, height: 44)
                    }
                    Button("Test spoken prompt") {
                        audio.speak("BodVod workout prompts are ready.")
                    }
                    .buttonStyle(.secondary)
                    .disabled(!audio.isEnabled || audio.outputName == nil)
                }
                .card(padding: 12)

                if let voice {
                    voiceSection(voice)
                }
                if GlassesBridge.shared.connect != nil {
                    glassesSection
                }

                Text("How it works")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    .padding(.top, 4)
                VoiceHowTo()
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Voice")
        .onAppear { audio.refreshRoute() }
    }
}

extension WorkoutAudioSettings {
    /// Only in builds that link Meta's glasses toolkit.
    private var glassesSection: some View {
        let glasses = GlassesBridge.shared
        return VStack(alignment: .leading, spacing: 12) {
            Text("Hey Meta")
                .font(Theme.headline)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text("Say \u{201C}Hey Meta, start BodVod\u{201D} to open your workout and log a set by voice. Needs Developer Mode in the Meta AI app and Log sets by voice turned on.")
                .font(Theme.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            if glasses.isConnected {
                Label("Connected to Meta AI", systemImage: "checkmark.circle.fill")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            } else {
                Button("Connect Meta glasses") {
                    Task { await glasses.connect?() }
                }
                .buttonStyle(.secondary)
            }
            if let problem = glasses.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: 12)
    }

    private func voiceSection(_ voice: VoiceLogger) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Log sets by voice", isOn: Binding(
                get: { voice.isEnabled },
                set: { enabled in Task { await voice.setEnabled(enabled) } }
            ))
            .font(Theme.body)
            Text("In a workout, tap Say a set and say what you did, like \u{201C}bench press, 60 kilos, 8 reps\u{201D}. BodVod listens only after you tap, stops when you pause, and turns speech into text on this iPhone. Nothing you say is recorded or kept.")
                .font(Theme.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            if let problem = voice.problem {
                Label(problem, systemImage: "mic.slash")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                if voice.needsSettings {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.secondary)
                }
            }
        }
        .card(padding: 12)
    }
}

private struct WorkoutAudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = .secondaryLabel
        picker.activeTintColor = .systemBlue
        picker.accessibilityLabel = "Choose earphones or headphones"
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif
