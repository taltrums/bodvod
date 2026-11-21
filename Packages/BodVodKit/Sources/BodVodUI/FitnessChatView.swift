import BodVodCore
import SwiftUI

/// A chat for fitness questions, answered by Apple's on-device model with the
/// person's own BodVod data as context, or, where that model isn't available, by
/// the built-in ``OfflineCoach``.
///
/// Fitness only: urgent-sounding symptoms get a fixed reply before the model sees
/// them, and the model marks anything off-topic, which gets a fixed reply too. The
/// conversation lives in this view's state, so closing the sheet forgets it.
struct FitnessChatView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    let context: FitnessChatContext
    let offline: OfflineCoach

    @State private var messages: [ChatMessage] = []
    @State private var draft = ""
    @State private var isResponding = false
    /// Follow-up questions under the latest offline answer.
    @State private var suggestions: [String] = []
    @FocusState private var isTyping: Bool
    /// Apple's model when it's ready; otherwise the built-in guide answers.
    private var usesModel: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if ScreenshotLaunch.isEnabled,
           ProcessInfo.processInfo.arguments.contains("--screenshot-offline-coach") {
            return false
        }
        #endif
        return FitnessCoachAI.unavailableReason == nil
    }

    private static let thinkingID = "thinking"

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if messages.isEmpty {
                            intro
                        }
                        ForEach(messages) { message in
                            bubble(message).id(message.id)
                        }
                        if isResponding {
                            thinking.id(Self.thinkingID)
                        } else if !suggestions.isEmpty {
                            followUps
                        }
                    }
                    .padding(Theme.gutter)
                    .animation(.snappy, value: messages)
                    .animation(.snappy, value: isResponding)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) {
                    guard let last = messages.last else { return }
                    withAnimation(.snappy) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
                .onChange(of: isResponding) {
                    guard isResponding else { return }
                    withAnimation(.snappy) { proxy.scrollTo(Self.thinkingID, anchor: .bottom) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                composer
            }
            .background(Theme.plane.resolve(scheme))
            .navigationTitle("Ask BodVod")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                if !messages.isEmpty {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Clear") {
                            messages = []
                            suggestions = []
                            draft = ""
                        }
                        .disabled(isResponding)
                    }
                }
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        .task {
            guard ProcessInfo.processInfo.arguments.contains("--screenshots"),
                  ProcessInfo.processInfo.arguments.contains("--screenshot-question"),
                  messages.isEmpty else { return }
            send("How long should I rest between heavy sets?")
            if !isResponding { ScreenshotLaunch.markReady() }
        }
        .onChange(of: isResponding) { _, responding in
            if ScreenshotLaunch.isEnabled, ScreenshotLaunch.screen == .chat,
               !responding, messages.count > 1 {
                ScreenshotLaunch.markReady()
            }
        }
        #endif
    }

    // MARK: Empty and unavailable

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            SystemLabel(text: "Coach", symbolName: "bubble.left.and.text.bubble.right")
            VStack(alignment: .leading, spacing: 6) {
                Text("Ask about training")
                    .font(Theme.title)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(introText)
                .font(Theme.body)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(usesModel ? FitnessChatPolicy.starters : OfflineCoach.starters, id: \.self) { starter in
                    Button(starter) { send(starter) }
                        .buttonStyle(ChipButtonStyle(isSelected: false))
                        .multilineTextAlignment(.leading)
                }
            }
            notes
        }
        .card()
    }

    private var introText: String {
        if usesModel {
            return "Workouts, lifts, rest, recovery and today's plan. "
                + "It knows your goal and recent training, and only answers fitness questions."
        }
        return "Your plan, recovery, an exercise's form, rest, cardio, sleep and protein. "
            + "Answers come from BodVod's built-in guide and your training, so it "
            + "covers common questions rather than everything."
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            note(
                usesModel ? FitnessChatPolicy.disclaimer : FitnessChatPolicy.offlineDisclaimer,
                symbolName: "info.circle"
            )
            note(FitnessChatPolicy.privacyNote, symbolName: "lock")
        }
    }

    private func note(_ text: String, symbolName: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: symbolName)
                .scaledFont(10)
            Text(text)
                .font(.caption2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Theme.inkMuted.resolve(scheme))
    }

    // MARK: Messages

    @ViewBuilder private func bubble(_ message: ChatMessage) -> some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .font(Theme.body)
                    .foregroundStyle(Theme.onAccent.resolve(scheme))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
                            .fill(Theme.accent.resolve(scheme))
                    )
                    .textSelection(.enabled)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        case .coach:
            Text(message.text)
                .font(Theme.body)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .card(padding: 12)
                .transition(.opacity)
        case .notice:
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.square")
                    .scaledFont(13, weight: .semibold)
                    .foregroundStyle(Theme.system.resolve(scheme))
                Text(message.text)
                    .font(Theme.body)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.systemRadius, style: .continuous)
                    .fill(Theme.surfaceRaised.resolve(scheme))
            )
            .transition(.opacity)
        }
    }

    private var followUps: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button(suggestion) { send(suggestion) }
                        .buttonStyle(ChipButtonStyle(isSelected: false))
                }
            }
        }
        .transition(.opacity)
    }

    private var thinking: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("Thinking…")
                .font(Theme.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    // MARK: Composer

    private var canSend: Bool {
        !isResponding && FitnessChatPolicy.cleaned(draft) != nil
    }

    private var composer: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask a fitness question", text: $draft, axis: .vertical)
                    .font(Theme.body)
                    .lineLimit(1...4)
                    .focused($isTyping)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
                            .fill(Theme.surface.resolve(scheme))
                    )
                Button {
                    send(draft)
                } label: {
                    Image(systemName: "arrow.up")
                        .scaledFont(17, weight: .bold)
                        .foregroundStyle(
                            canSend ? Theme.onAccent.resolve(scheme) : Theme.inkMuted.resolve(scheme)
                        )
                        .frame(width: 44, height: 44)
                        .background(
                            Circle().fill(
                                canSend ? Theme.accent.resolve(scheme) : Theme.surfaceRaised.resolve(scheme)
                            )
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("Send")
            }
            if !messages.isEmpty {
                Text("Suggestions only, not medical advice.")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(Theme.plane.resolve(scheme))
    }

    // MARK: Sending

    private func send(_ text: String) {
        guard !isResponding, let question = FitnessChatPolicy.cleaned(text) else { return }
        let history = messages
        messages.append(ChatMessage(role: .user, text: question))
        draft = ""
        suggestions = []

        if FitnessChatPolicy.soundsUrgent(question) {
            messages.append(ChatMessage(role: .notice, text: FitnessChatPolicy.urgentReply))
            return
        }

        guard usesModel else {
            answerOffline(question)
            return
        }

        isResponding = true
        Task {
            let answer = await FitnessCoachAI.reply(
                to: question, history: history, context: context
            )
            isResponding = false
            switch answer {
            case .answer(let text):
                messages.append(ChatMessage(role: .coach, text: text))
            case .offTopic:
                messages.append(ChatMessage(role: .notice, text: FitnessChatPolicy.offTopicReply))
            case .failed:
                // The model didn't answer: the built-in guide still can.
                answerOffline(question)
            }
        }
    }

    private func answerOffline(_ question: String) {
        let reply = offline.reply(to: question)
        messages.append(ChatMessage(role: reply.isAnswer ? .coach : .notice, text: reply.text))
        suggestions = reply.suggestions
    }
}
