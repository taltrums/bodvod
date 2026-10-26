import BodVodCore
import SwiftUI

// The views behind every ⓘ. The explanations themselves live in
// `BodVodCore/Guide/InfoLibrary.swift`, built from the engine's own constants.

// MARK: - Views

/// A small ⓘ that opens the explanation for one metric.
struct InfoButton: View {
    @Environment(\.colorScheme) private var scheme
    let topic: InfoTopic
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(minWidth: 24, minHeight: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About \(topic.title)")
        .sheet(isPresented: $isPresented) {
            InfoSheet(start: topic)
        }
    }
}

/// The explanation sheet. Starts on one topic, or on the full guide when `start` is nil.
struct InfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let start: InfoTopic?

    var body: some View {
        NavigationStack {
            Group {
                if let start {
                    InfoTopicView(topic: start)
                } else {
                    InfoGuideView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 540)
        #endif
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// One topic: what it is, how it is worked out, and what you can do about it.
struct InfoTopicView: View {
    @Environment(\.colorScheme) private var scheme
    /// Optional so the sheet still works outside ``RootView``; explanations then use
    /// the default profile.
    @Environment(AppModel.self) private var model: AppModel?
    let topic: InfoTopic

    var body: some View {
        let content = InfoLibrary.content(
            for: topic,
            profile: model?.profile ?? UserProfile(),
            recovery: model?.recovery ?? .default
        )
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: topic.symbolName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.accentInk.resolve(scheme))
                        .frame(width: 26)
                    Text(content.summary)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 4)

                ForEach(content.sections) { section in
                    sectionCard(section)
                }

                if !content.related.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Related")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            .padding(.bottom, 6)
                        ForEach(content.related) { related in
                            NavigationLink {
                                InfoTopicView(topic: related)
                            } label: {
                                InfoRow(topic: related)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .card(padding: 12)
                }

                NavigationLink {
                    InfoGuideView()
                } label: {
                    Label("Everything BodVod measures", systemImage: "list.bullet")
                        .font(.caption)
                }
                .padding(.top, 4)
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle(topic.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func sectionCard(_ section: InfoSection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.heading)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            if !section.body.isEmpty {
                Text(section.body)
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(section.facts) { fact in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(fact.label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        .frame(maxWidth: 150, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(fact.value)
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }
}

/// Every topic, grouped: the "how does this work?" index.
struct InfoGuideView: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                Text(
                    "What every number in BodVod means, how it is worked out, and what you "
                        + "can do about it. The same explanations sit behind each ⓘ."
                )
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)

                ForEach(InfoTopic.groups) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(group.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                            .padding(.bottom, 6)
                        ForEach(group.topics) { topic in
                            NavigationLink {
                                InfoTopicView(topic: topic)
                            } label: {
                                InfoRow(topic: topic)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .card(padding: 12)
                }
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("How BodVod works")
    }
}

struct InfoRow: View {
    @Environment(\.colorScheme) private var scheme
    let topic: InfoTopic

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: topic.symbolName)
                .font(.system(size: 13))
                .foregroundStyle(Theme.accentInk.resolve(scheme))
                .frame(width: 22)
            Text(topic.title)
                .font(.caption)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}
