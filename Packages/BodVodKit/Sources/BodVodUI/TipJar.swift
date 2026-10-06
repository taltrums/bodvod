import BodVodCore
import StoreKit
import SwiftUI

// The tip jar: one-off App Store tips that unlock nothing.
//
// In-app purchase rather than a link out to a donation site. Apple requires tips for
// an app to go through it, and it is better for the person tipping anyway: no new
// account, no card typed into a web page, and the price shown in their own currency.
//
// The App Store is only contacted when the tip jar is opened. Until then BodVod still
// makes no requests of its own; see docs/SECURITY.md.

/// The tip products. Consumables, so the same tip can be left more than once.
///
/// These ids must match the in-app purchases set up in App Store Connect, and the
/// local test configuration in `Apps/BodVodIOS/TipJar.storekit`.
enum TipJar {
    static let productIDs = [
        "dev.taltrums.bodvod.tip.small",
        "dev.taltrums.bodvod.tip.medium",
        "dev.taltrums.bodvod.tip.large",
    ]
}

/// Loads the tips and takes payment for one.
@MainActor
@Observable
public final class TipJarStore {
    enum Phase: Equatable {
        case idle
        case loading
        case ready
        case unavailable(String)
        /// Ask to Buy: waiting on a parent's approval.
        case pending
        case thanked
    }

    private(set) var products: [Product] = []
    private(set) var phase: Phase = .idle
    private(set) var isPurchasing = false
    private var updates: Task<Void, Never>?

    public init() {}

    /// Finish tips completed outside a purchase call: an Ask to Buy approved later, or
    /// one interrupted by the app closing. Local only; this asks the App Store nothing.
    func startListening() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                await self?.finish(result)
            }
        }
    }

    /// Fetch the tips and their local prices. Only ever called when the tip jar is on
    /// screen, so the App Store is not contacted by someone who never opens it.
    func load() async {
        guard products.isEmpty, phase != .loading else { return }
        phase = .loading
        do {
            let found = try await Product.products(for: TipJar.productIDs)
            products = found.sorted { $0.price < $1.price }
            phase = products.isEmpty
                ? .unavailable("The tip jar is not available right now.")
                : .ready
        } catch {
            phase = .unavailable("The App Store could not be reached. Try again later.")
        }
    }

    func reload() async {
        products = []
        phase = .idle
        await load()
    }

    func buy(_ product: Product) async {
        guard !isPurchasing else { return }
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                await finish(result)
            case .pending:
                phase = .pending
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            phase = .unavailable("The tip did not go through, and you were not charged.")
        }
    }

    /// A tip grants nothing, so there is nothing to withhold from an unverified one;
    /// it is finished either way so the App Store stops redelivering it. Only a
    /// verified one is thanked for.
    private func finish(_ result: VerificationResult<StoreKit.Transaction>) async {
        switch result {
        case .verified(let transaction):
            await transaction.finish()
            phase = .thanked
        case .unverified(let transaction, _):
            await transaction.finish()
        }
    }
}

/// When the one-time tip prompt is due, kept per install.
///
/// `UserDefaults`, like the onboarding flag: a fact about this install, not about
/// your training, so it never travels inside an export. The rule itself is
/// ``TipPromptPolicy`` in Core, where it is tested.
enum TipPrompt {
    static let firstLaunchKey = "tipPrompt.v1.firstLaunch"
    static let shownKey = "tipPrompt.v1.shown"

    /// Start the clock on first launch. Someone updating from a version without the
    /// prompt starts it on the update, so nobody is asked the day it arrives.
    static func recordFirstLaunch(now: Date = .now) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: firstLaunchKey) == nil {
            defaults.set(now, forKey: firstLaunchKey)
        }
    }

    static func isDue(workoutCount: Int, now: Date = .now) -> Bool {
        let defaults = UserDefaults.standard
        return TipPromptPolicy.standard.isDue(
            firstLaunch: defaults.object(forKey: firstLaunchKey) as? Date,
            now: now,
            workoutCount: workoutCount,
            alreadyShown: defaults.bool(forKey: shownKey)
        )
    }

    /// Recorded as it is shown, not when it is answered, so however it is dismissed
    /// (Not now, a swipe, the app closing) it is never shown again.
    static func markShown() {
        UserDefaults.standard.set(true, forKey: shownKey)
    }
}

/// The tip jar row near the top of Settings.
///
/// One line, near the top where it can be found, rather than a card at the bottom
/// that nobody scrolls to. It opens the tip jar and does nothing on its own.
struct TipJarRow: View {
    @Environment(\.colorScheme) private var scheme
    @State private var isOpen = false

    var body: some View {
        Button {
            isOpen = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.accent.resolve(scheme))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tip jar")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    Text("BodVod is free. A tip helps keep it that way.")
                        .font(.caption2)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .card(padding: 12)
        .sheet(isPresented: $isOpen) {
            TipJarView(asks: false)
        }
    }
}

/// The tip jar itself, and the one-time prompt.
///
/// `asks` is the prompt: the same tips, under a line saying why it has appeared and
/// that it will not appear again, with a way to say no.
struct TipJarView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    /// The app's store when there is one, so a tip finished in the background is
    /// thanked for; a local one otherwise, so the view works anywhere.
    @Environment(TipJarStore.self) private var shared: TipJarStore?
    @State private var local = TipJarStore()
    let asks: Bool

    private var store: TipJarStore { shared ?? local }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Image(systemName: "heart.circle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(Theme.accent.resolve(scheme))

                    Text(asks ? "Enjoying BodVod?" : "Tip jar")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))

                    Text(
                        "BodVod is free, with no subscription, no account and no ads, and "
                            + "nothing in it is locked behind a payment. If it has earned a "
                            + "place in your training, a tip helps keep it going."
                    )
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)

                    if asks {
                        Text(
                            "This is the only time BodVod will ask. The tip jar stays in "
                                + "Settings if you ever want it."
                        )
                        .font(.caption2)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    tips

                    Text(
                        "Paid through the App Store. A tip is a one-off, unlocks nothing, "
                            + "and BodVod is the same either way. BodVod sends nothing about "
                            + "you or your training."
                    )
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(asks ? "Not now" : "Close") { dismiss() }
                }
            }
        }
        .task { await store.load() }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }

    @ViewBuilder private var tips: some View {
        switch store.phase {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        case .unavailable(let reason):
            VStack(alignment: .leading, spacing: 8) {
                NoticeBanner(text: reason, symbolName: "exclamationmark.triangle")
                Button("Try again") { Task { await store.reload() } }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        case .pending:
            note("Waiting for approval. Thank you for asking.", symbol: "hourglass")
        case .thanked:
            note("Thank you. It genuinely helps.", symbol: "heart.fill")
        case .ready:
            VStack(spacing: 8) {
                ForEach(store.products, id: \.id) { product in
                    Button {
                        Task { await store.buy(product) }
                    } label: {
                        HStack {
                            Text(product.displayName)
                                .font(.system(size: 13, weight: .medium))
                            Spacer()
                            Text(product.displayPrice)
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isPurchasing)
                }
            }
        }
    }

    /// A good-news line. Not a ``NoticeBanner``, which is coloured as a warning.
    private func note(_ text: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent.resolve(scheme))
            Text(text)
                .font(.caption)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
