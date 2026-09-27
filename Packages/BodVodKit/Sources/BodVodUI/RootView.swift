import BodVodCore
import SwiftUI

/// The app shell.
///
/// Cross-platform on purpose: no `UIKit`, no iOS-only modifiers outside an
/// `#if os(iOS)` guard, so these are literally the same views on iPhone, Watch,
/// and the macOS host used to look at them today.
public struct RootView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AppModel
    @State private var tab: Tab = .today

    enum Tab: String, Hashable, CaseIterable {
        case today, workout, recovery, volume, catalog, settings

        var title: String {
            switch self {
            case .today: "Today"
            case .workout: "Workout"
            case .recovery: "Recovery"
            case .volume: "Volume"
            case .catalog: "Exercises"
            case .settings: "Settings"
            }
        }

        var symbolName: String {
            switch self {
            case .today: "figure.strengthtraining.traditional"
            case .workout: "checklist"
            case .recovery: "waveform.path.ecg"
            case .volume: "chart.bar"
            case .catalog: "list.bullet"
            case .settings: "gearshape"
            }
        }
    }

    public init(model: AppModel = AppModel()) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        TabView(selection: $tab) {
            ForEach(Tab.allCases, id: \.self) { candidate in
                NavigationStack {
                    screen(for: candidate)
                }
                .tabItem {
                    Label(candidate.title, systemImage: candidate.symbolName)
                }
                .tag(candidate)
            }
        }
        // The accent lives on interaction, never on data.
        .tint(Theme.accent.resolve(scheme))
        .background(Theme.plane.resolve(scheme))
        // Dark by default. The light palette is still validated and still works —
        // drop this line to get it back — but the interface is designed for the
        // near-black surface, and every status colour clears 3:1 there rather than
        // two of them needing the icon-and-label fallback to stay readable.
        .preferredColorScheme(.dark)
        // Load once, on appear. `task` rather than `onAppear` so the async store
        // read is structured and cancelled with the view.
        .task { await model.load() }
        // Fold the write-ahead log back into the database on the way out. `scenePhase`
        // rather than an AppKit termination notification, so this stays cross-platform
        // and works the same on iOS.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                Task { await model.flush() }
            }
        }
    }

    @ViewBuilder private func screen(for tab: Tab) -> some View {
        switch tab {
        case .today: TodayView(model: model) { self.tab = .workout }
        case .workout: ActiveWorkoutView(model: model)
        case .recovery: RecoveryView(model: model)
        case .volume: VolumeView(model: model)
        case .catalog: CatalogView(model: model)
        case .settings: SettingsView(model: model)
        }
    }
}

/// The profile controls that actually change engine output, so their effect is
/// visible immediately on the other screens.
public struct SettingsView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                SectionHeader(
                    title: "Profile",
                    subtitle: "These feed the engine directly — change one and the other "
                        + "tabs recompute"
                )

                group("Training") {
                    picker("Goal", selection: Binding(
                        get: { model.profile.goal },
                        set: { model.profile.goal = $0 }
                    ), options: TrainingGoal.allCases) { $0.displayName }

                    if model.profile.goal == .fatLoss {
                        Text(
                            "Workouts focus on time-efficient strength training to help "
                                + "preserve muscle. Nutrition and daily activity also "
                                + "contribute to fat loss."
                        )
                        .font(.caption2)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    }

                    picker("Experience", selection: Binding(
                        get: { model.profile.experience },
                        set: { model.profile.experience = $0 }
                    ), options: ExperienceLevel.allCases) { $0.displayName }

                    picker("Units", selection: Binding(
                        get: { model.profile.units },
                        set: { model.profile.units = $0 }
                    ), options: UnitSystem.allCases) { $0.displayName }
                }

                group("Equipment") {
                    Toggle(
                        "Full gym",
                        isOn: Binding(
                            get: { model.profile.equipment.available.count > 10 },
                            set: { isFull in
                                model.profile.equipment = isFull
                                    ? EquipmentProfile()
                                    : .bodyweightOnly
                            }
                        )
                    )
                    .font(.caption)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    Text(
                        "Switching to bodyweight-only shows what the catalog can still "
                            + "offer with nothing — the check that caught every back "
                            + "exercise needing a bar."
                    )
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                }

                group("Recovery") {
                    HStack {
                        Text("Recovery scale")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        Spacer()
                        Text(model.recovery.scale.formatted(.number.precision(.fractionLength(2))))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    }
                    Slider(
                        value: Binding(
                            get: { model.recovery.scale },
                            set: { model.recovery.scale = min(max($0, 0.5), 2.0) }
                        ),
                        in: 0.5...2.0
                    )
                    Text(
                        "Above 1.0 means you recover faster than the population default. "
                            + "Your logged session RPE suggests "
                            + model.recalibrated.scale
                                .formatted(.number.precision(.fractionLength(2)))
                            + "."
                    )
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button("Apply the RPE-recalibrated value") {
                            model.recovery = model.recalibrated
                            Task { await model.saveSettings() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button("Save") { Task { await model.saveSettings() } }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }

                group("About this build") {
                    detail("Schema", "v\(BodVod.schemaVersion)")
                    detail("Build", BodVod.buildSummary)
                    detail("Exercises", "\(model.catalog.count)")
                    detail("Sessions loaded", "\(model.sessions.count)")
                    Text(
                        "History starts as generated sample data, but it is written to "
                            + "the store on first launch — anything you log from here is "
                            + "really saved and survives quitting."
                    )
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    if let error = model.storeError {
                        NoticeBanner(
                            text: "Store error: \(error)",
                            symbolName: "exclamationmark.triangle"
                        )
                    }
                    Button("Delete everything and reseed sample data") {
                        Task { await model.resetToSampleData() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                LimitationsNotice()

                TransferSection(model: model)

                // Last, and quiet. See `Support.swift` for why it is not louder.
                SupportSection()
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Settings")
    }

    private func group<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            content()
        }
        .card(padding: 12)
    }

    private func picker<T: Hashable>(
        _ label: String,
        selection: Binding<T>,
        options: [T],
        title: @escaping (T) -> String
    ) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            Spacer()
            Picker(label, selection: selection) {
                ForEach(options, id: \.self) { option in
                    Text(title(option)).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            Spacer()
            Text(value)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
    }
}
