import Combine
import SwiftUI
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// A backup recovery key on screen, handled with the care it needs.
///
/// Anyone with the key and a backup can read that backup, so the key is only ever on
/// screen while someone is looking at it on purpose:
///
/// - **Gone the moment the app is not in front.** The app-switcher snapshot is taken
///   as the app leaves, and with the app lock off nothing else covers it, so the key
///   would otherwise sit in that snapshot. Showing it again asks for Face ID again.
/// - **Hidden while the screen is recorded, mirrored, or shared**, since that sends
///   the picture somewhere else — from the first frame, not from the first change.
/// - **On the phone, copied to this device only, for two minutes.** A plain copy
///   would travel to the owner's other devices through Universal Clipboard and stay
///   on the clipboard for whatever reads it next; this is long enough to paste into a
///   password manager. Text selection is off for the same reason, since it copies the
///   plain way. The macOS demo has no expiring clipboard, and says only "Copied".
struct RecoveryKeyText: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase

    let key: String
    /// Called when the key should leave the screen, so its owner can clear it.
    let onHide: () -> Void

    /// Updated when capture starts or stops; ``isHidden`` also asks the screen
    /// directly, so the very first frame is right too.
    @State private var captureChanged = false
    /// When the key was last copied, while the label still says so.
    @State private var copiedAt: Date?

    /// How long a copied key stays on the phone's clipboard.
    static let clipboardSeconds: TimeInterval = 120

    #if canImport(UIKit)
    private static let copiedLabel = "Copied for 2 minutes"
    #else
    private static let copiedLabel = "Copied"
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isHidden {
                Label(
                    "Hidden while the screen is being recorded or shared.",
                    systemImage: "eye.slash"
                )
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            } else {
                Text(key)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .privacySensitive()
                    .accessibilityLabel("Recovery key")
                    .accessibilityValue(key)
            }
            HStack(spacing: 8) {
                Button {
                    copy()
                } label: {
                    Label(
                        copiedAt != nil ? Self.copiedLabel : "Copy",
                        systemImage: copiedAt != nil ? "checkmark" : "doc.on.doc"
                    )
                }
                .disabled(isHidden)
                Button("Hide") { onHide() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { onHide() }
        }
        // The label goes back to "Copy" when the clipboard lets the key go. Keyed on
        // the time, so copying again starts the wait again, as it does the expiry.
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            do {
                try await Task.sleep(for: .seconds(Self.clipboardSeconds))
                copiedAt = nil
            } catch {
                // Cancelled: the key left the screen, or was copied again.
            }
        }
        #if os(iOS)
        .onReceive(
            NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)
        ) { _ in
            captureChanged.toggle()
        }
        #endif
    }

    /// Whether the screen is being recorded, mirrored, or shared right now.
    private var isHidden: Bool {
        #if os(iOS)
        // Read so SwiftUI redraws when capture starts or stops.
        _ = captureChanged
        return UIScreen.main.isCaptured
        #else
        return false
        #endif
    }

    private func copy() {
        #if canImport(UIKit)
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: key]],
            options: [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(Self.clipboardSeconds),
            ]
        )
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key, forType: .string)
        #endif
        copiedAt = Date()
    }
}
