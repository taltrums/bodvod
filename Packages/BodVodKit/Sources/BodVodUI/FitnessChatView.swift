import BodVodCore
import SwiftUI

/// A chat for fitness questions, answered by Apple's on-device model with the
/// person's own BodVod data as context.
///
/// Fitness only: urgent-sounding symptoms get a fixed reply before the model sees
/// them, and the model marks anything off-topic, which gets a fixed reply too. The
/// conversation lives in this view's state, so closing the sheet forgets it.
struct FitnessChatView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    let context: FitnessChatContext

    @State private var messages: [ChatMessage] = []
    @State private var draft = ""
    @State private var isResponding = false
    @FocusState private var isTyping: Bool
    private let unavailableReason = FitnessCoachAI.unavailableReason

    private static let thinkingID = "thinking"

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let unavailableReason {
                            unavailable(unavailableReason)
                        } else if messages.isEmpty {
                            intro
                        }
                        ForEach(messages) { message in
                            bubble(message).id(message.id)
                        }
                        if isResponding {
                            thinking.id(Self.thinkingID)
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
                if unavailableReason == nil { composer }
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
                            draft = ""
                        }
                        .disabled(isResponding)
                    }
                }
            }
        }
    }

    // MARK: Empty and unavailable

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            SystemLabel(text: "Coach", symbolName: "bubble.left.and.text.bubble.right")
            VStack(alignment: .leading, spacing: 6) {
                Text("Ask about training")
                    .font(Theme.title)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(
                    "Workouts, lifts, rest, recovery and today's plan. "
                        + "It knows your goal and recent training, and only answers fitness questions."
                )
                .font(Theme.body)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(FitnessChatPolicy.starters, id: \.self) { starter in
                    Button(starter) { send(starter) }
                        .buttonStyle(ChipButtonStyle(isSelected: false))
                        .multilineTextAlignment(.leading)
                }
            }
            notes
        }
        .card()
    }

    private func unavailable(_ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SystemLabel(text: "Coach", symbolName: "bubble.left.and.text.bubble.right")
            Text("The chat isn't available")
                .font(Theme.title)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text(reason)
                .font(Theme.body)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            note(FitnessChatPolicy.disclaimer, symbolName: "info.circle")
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

        if FitnessChatPolicy.soundsUrgent(question) {
            messages.append(ChatMessage(role: .notice, text: FitnessChatPolicy.urgentReply))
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
                messages.append(ChatMessage(role: .notice, text: FitnessChatPolicy.failedReply))
            }
        }
    }
}
