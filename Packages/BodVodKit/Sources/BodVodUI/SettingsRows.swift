import SwiftUI

// The building blocks of the Settings tab: grouped rows that each open a page.

/// One row: an icon tile, a title, an optional current value, and a chevron.
struct SettingsRow: View {
    @Environment(\.colorScheme) private var scheme

    let title: String
    let symbolName: String
    var value: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbolName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.accentInk.resolve(scheme))
                .frame(width: 32, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.accent.resolve(scheme).opacity(0.15))
                )
            Text(title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .lineLimit(1)
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(Theme.body)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

/// A card holding a few rows, like a grouped list.
struct SettingsRowGroup<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        return VStack(spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity)
        .background(Theme.surface.resolve(scheme))
        .overlay(shape.strokeBorder(Theme.gridline.resolve(scheme).opacity(0.7), lineWidth: 1))
        .clipShape(shape)
    }
}

/// The hairline between rows, inset past the icon so the icons read as a column.
struct SettingsRowDivider: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Rectangle()
            .fill(Theme.gridline.resolve(scheme))
            .frame(height: 1)
            .padding(.leading, 58)
    }
}

/// The page a row opens: its settings, scrolling, on the plane.
struct SettingsDetailPage<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    private let title: String
    private let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                content
            }
            .padding(Theme.gutter)
        }
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .background(Theme.plane.resolve(scheme))
        .navigationTitle(title)
    }
}
