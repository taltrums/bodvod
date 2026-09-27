import BodVodCore
import BodVodSecurity
import SwiftUI

/// Whether the first-launch introduction has been seen, per device.
///
/// `UserDefaults`, like the app-lock setting: it is a fact about this install, not
/// about your training, and a restored backup on a new phone should still introduce
/// the app — including how that phone's recovery key works.
enum Onboarding {
    static let completedKey = "onboarding.v1.completed"

    static var isComplete: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    static func markComplete() {
        UserDefaults.standard.set(true, forKey: completedKey)
    }
}

/// The first-launch introduction: what BodVod does, how to feed it, and — the part
/// that matters most — how backups and the recovery key keep your history safe.
///
/// Recovery is explained up front rather than discovered in Settings, because the
/// moment someone needs it is after the phone is already gone.
struct OnboardingView: View {
    @Environment(\.colorScheme) private var scheme
    /// Offered on the last page so the lock can be turned on without a trip to Settings.
    let lock: AppLock?
    let onFinish: () -> Void

    @State private var page = 0
    @State private var recoveryKey: String?
    @State private var keyMessage: String?
    private let keys = BackupKeyManager()
    private static let pageCount = 5

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if page < Self.pageCount - 1 {
                    Button("Skip") { onFinish() }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 12)
            .frame(height: 36)

            ScrollView {
                pageContent
                    .frame(maxWidth: 560, alignment: .leading)
                    .padding(Theme.gutter)
                    .frame(maxWidth: .infinity)
            }

            controls
        }
        .background(Theme.plane.resolve(scheme).ignoresSafeArea())
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(width: 560, height: 680)
        #endif
    }

    // MARK: Pages

    @ViewBuilder private var pageContent: some View {
        switch page {
        case 0: welcome
        case 1: howItWorks
        case 2: logging
        case 3: backups
        default: privacy
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("figure.strengthtraining.traditional", "Welcome to BodVod")
            paragraph(
                "BodVod plans each workout from what your body has recovered from and "
                    + "what this week still needs — and it shows its reasoning next to "
                    + "every number, so you can tell when it is wrong."
            )
            point("iphone", "Everything stays on this phone",
                  "No account, no cloud, no tracking. Nothing is uploaded, ever.")
            point("heart.text.square", "It only knows what you log",
                  "Not your sleep, health, or medical history. It is not medical advice, "
                    + "and training carries a risk of injury — use your judgement.")
        }
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("wand.and.stars", "How your plan is made")
            point("waveform.path.ecg", "Recovery",
                  "Every set tires the muscles it works, and that fatigue fades on a "
                    + "timer. Tired muscles are steered away from, not banned.")
            point("chart.bar", "Weekly volume",
                  "Each muscle needs a minimum number of sets a week, shared across the "
                    + "sessions you train. Whatever is still owed comes first.")
            point("battery.50percent", "How you feel",
                  "One optional question a day. Say you feel rough and you get fewer sets, "
                    + "each a rep further from failure; mark a rest day and there is no "
                    + "plan at all.")
            point("scope", "Focus",
                  "Pick Push, Legs, Chest and so on for a session, or leave it on Auto.")
            point("info.circle", "Tap ⓘ anywhere",
                  "Every number has an explanation: what it is, how it is worked out, and "
                    + "what you can do about it. Settings → How BodVod works lists them all.")
        }
    }

    private var logging: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("checklist", "Log what really happened")
            point("checkmark.circle", "Reps and reps in reserve",
                  "Tick off each set with the reps you actually did and your reps in "
                    + "reserve (RIR) — how many more you could have done. Reach the top of "
                    + "the rep range with reps to spare, and the weight goes up next time.")
            point("slider.horizontal.3", "How hard the session felt",
                  "When you finish, rate the whole workout from 1 to 10. BodVod checks its "
                    + "recovery model against that, and suggests retuning it to you.")
            point("arrow.uturn.backward", "Mistakes are fine",
                  "Records and recovery are worked out from your log, so correcting a set "
                    + "corrects everything that came from it.")
        }
    }

    private var backups: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("key", "Keep your history safe")
            paragraph(
                "Your history lives only on this phone. If the phone is lost or reset, a "
                    + "backup is the only way to get it back — so make one now and then."
            )

            VStack(alignment: .leading, spacing: 12) {
                step(1, "Make an encrypted backup",
                     "Settings → Your data → Encrypted backup. Save the .bodvod file "
                        + "somewhere you would still have without this phone: iCloud Drive, "
                        + "Files, or an email to yourself.")
                step(2, "Write down your recovery key",
                     "55 characters that open your backups on any device. Keep them on "
                        + "paper, somewhere safe — not only on this phone.")
                step(3, "Restoring on a new phone",
                     "Install BodVod, go to Settings → Your data → Import, pick the backup, "
                        + "and enter the recovery key. The new phone then keeps using the "
                        + "same key.")
            }
            .card(padding: 12)

            NoticeBanner(
                text: "Nobody can open an encrypted backup without its recovery key — "
                    + "including you. Lose both the phone and the key, and those backups "
                    + "are gone for good. A plain JSON export is always available too.",
                symbolName: "exclamationmark.triangle"
            )

            if let recoveryKey {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your recovery key")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    Text(recoveryKey)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Write it down now. You can see it again any time in Settings → "
                        + "Your data → Show recovery key.")
                        .font(.caption2)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .card(padding: 12)
            } else {
                Button {
                    Task { await revealKey() }
                } label: {
                    Label("Show my recovery key now", systemImage: "key")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.bordered)
                Text("Or later, from Settings → Your data.")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }

            if let keyMessage {
                Text(keyMessage)
                    .font(.caption2)
                    .foregroundStyle(Theme.statusWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("lock", "Keep it private")
            point("lock.shield", "Always on",
                  "iOS encrypts your history whenever the phone is locked. There is "
                    + "nothing to set up.")
            if let lock {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(
                        "Lock BodVod with \(DeviceOwnerAuthentication.methodName)",
                        isOn: Binding(
                            get: { lock.policy.isEnabled },
                            set: { enabled in Task { await lock.setEnabled(enabled) } }
                        )
                    )
                    .font(.system(size: 13, weight: .medium))
                    .toggleStyle(.switch)

                    Text(
                        "Optional. Asks when you open BodVod and hides your log in the app "
                            + "switcher. Change it any time in Settings → Privacy."
                    )
                    .font(.caption2)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)

                    if let message = lock.message {
                        Text(message)
                            .font(.caption2)
                            .foregroundStyle(Theme.statusWarning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .card(padding: 12)
            }
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0..<Self.pageCount, id: \.self) { index in
                    Circle()
                        .fill(index == page
                            ? Theme.accent.resolve(scheme)
                            : Theme.inkMuted.resolve(scheme).opacity(0.4))
                        .frame(width: 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(page + 1) of \(Self.pageCount)")

            HStack(spacing: 10) {
                if page > 0 {
                    Button("Back") { page -= 1 }
                        .buttonStyle(.bordered)
                }
                Spacer()
                Button {
                    if page < Self.pageCount - 1 {
                        page += 1
                    } else {
                        onFinish()
                    }
                } label: {
                    Text(page < Self.pageCount - 1 ? "Next" : "Start training")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(Theme.gutter)
    }

    // MARK: Pieces

    private func hero(_ symbol: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Theme.accent.resolve(scheme))
            Text(title)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 4)
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.accent.resolve(scheme))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func step(_ number: Int, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.plane.resolve(scheme))
                .frame(width: 22, height: 22)
                .background(Theme.accent.resolve(scheme), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func revealKey() async {
        if let failure = await DeviceOwnerAuthentication.authenticate(
            reason: "Show your backup recovery key", allowWithoutPasscode: true
        ) {
            keyMessage = failure
            return
        }
        do {
            recoveryKey = try keys.recoveryKey()
            keyMessage = nil
        } catch {
            keyMessage = "Could not read the backup key: \(error)"
        }
    }
}
