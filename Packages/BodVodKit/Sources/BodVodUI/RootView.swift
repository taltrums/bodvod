import BodVodCore
import BodVodLiveActivity
import BodVodSecurity
import Combine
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
    @State private var lock = AppLock()
    @State private var tipJar = TipJarStore()
    #if DEBUG && targetEnvironment(simulator)
    @State private var screenshotPath: [ScreenshotScreen] = []
    @State private var screenshotSheet: ScreenshotScreen?
    @State private var preparedScreenshot = false
    #endif
    /// The first-launch introduction. Held back while the app is locked, so it never
    /// appears on top of the lock screen.
    @State private var showsIntroduction = !Onboarding.isComplete || !Onboarding.questionsAsked
    /// An install that saw the introduction before the questions about you existed is
    /// asked just those, once.
    @State private var asksQuestionsOnly = Onboarding.isComplete
    /// The one-time Apple Health invitation, and whether it only asks for steps.
    @State private var showsHealthInvite = false
    @State private var invitesForSteps = false
    /// Checked once per launch, at the first moment nothing covers the app, so it
    /// never tries to appear over a sheet left open in a tab.
    @State private var checkedHealthInvite = false
    /// The day a reminder's "Other time…" asked to plan, once nothing covers the app.
    @State private var plannedDay: DayToPlan?
    /// The theme picked in Settings.
    @AppStorage(AppTheme.storageKey) private var storedTheme = AppTheme.midnight.rawValue

    /// Five tabs, not six: an iPhone tab bar shows five, and a sixth pushed Settings
    /// behind a "More" tab. Recovery and Volume are both "how is my body doing", so
    /// they share one tab with a switch at the top.
    enum Tab: String, Hashable, CaseIterable {
        case today, workout, body, catalog, settings

        var title: String {
            switch self {
            case .today: "Today"
            case .workout: "Workout"
            case .body: "Body"
            case .catalog: "Exercises"
            case .settings: "Settings"
            }
        }

        var symbolName: String {
            switch self {
            case .today: "sun.max"
            case .workout: "figure.strengthtraining.traditional"
            case .body: "waveform.path.ecg"
            case .catalog: "dumbbell"
            case .settings: "gearshape"
            }
        }
    }

    public init(model: AppModel = AppModel()) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        // Set before anything below reads a colour.
        let theme = Theme.use(AppTheme(stored: storedTheme))
        presentedContent(theme: theme)
        .environment(lock)
        .environment(tipJar)
        // So every ⓘ explanation can use your numbers — your landmarks, your recovery
        // scale — rather than the defaults.
        .environment(model)
        #if os(iOS)
        .modifier(WorkoutAudioIntegration(model: model, isCovered: isCovered))
        .modifier(RestLiveActivityIntegration(model: model, hidesDetails: lock.policy.isEnabled))
        #endif
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            ForEach(Tab.allCases, id: \.self) { candidate in
                Group {
                    #if DEBUG && targetEnvironment(simulator)
                    if ScreenshotLaunch.isEnabled {
                        NavigationStack(path: screenshotPath(for: candidate)) {
                            screen(for: candidate)
                                .navigationDestination(for: ScreenshotScreen.self) { destination in
                                    screenshotDestination(destination)
                                }
                        }
                    } else {
                        NavigationStack {
                            screen(for: candidate)
                        }
                    }
                    #else
                    NavigationStack {
                        screen(for: candidate)
                    }
                    #endif
                }
                .tabItem {
                    Label(candidate.title, systemImage: candidate.symbolName)
                }
                // A mark on the Workout tab while one is in progress, so a workout
                // left open is never a surprise.
                .badge(candidate == .workout && model.activeSession != nil ? Text("•") : nil)
                .tag(candidate)
            }
        }
    }

    private func styledContent(theme: AppTheme) -> some View {
        tabs
        .disabled(model.isRestoringArchive)
        // The colour tokens are read as statics, not observed, so a new theme
        // rebuilds the screens to pick it up. The workout itself lives in the model
        // and survives; only on-screen state like scroll position starts over.
        .id(theme)
        // The accent lives on interaction, never on data. Resolved in the theme's own
        // mode: this view's environment still has the system's until the preference
        // below takes effect.
        .tint(Theme.accentInk.resolve(theme.colorScheme ?? scheme))
        .background(Theme.plane.resolve(theme.colorScheme ?? scheme))
        // Each theme runs in one mode, except Match iPhone, which passes nil to follow
        // the system. Midnight, the default, is dark: the interface is designed for
        // the near-black surface, and every status colour clears 3:1 there rather
        // than two of them needing the icon-and-label fallback.
        .preferredColorScheme(theme.colorScheme)
    }

    private func lifecycleContent(theme: AppTheme) -> some View {
        styledContent(theme: theme)
        // Load once, on appear. `task` rather than `onAppear` so the async store
        // read is structured and cancelled with the view.
        .task {
            let wasTraining = model.activeSession != nil
            await model.load()
            // A workout put back after the app was closed opens where you left it, not
            // behind Today.
            if !wasTraining, model.activeSession != nil { tab = .workout }
            // A notification tapped to open BodVod: its screen, now there is something
            // to show.
            openTappedNotification()
            offerHealthInviteIfDue()
            #if DEBUG && targetEnvironment(simulator)
            await prepareScreenshotIfRequested()
            #endif
        }
        // Starts the clock for the one-time tip prompt, and finishes any tip completed
        // while the app was closed. Neither contacts the App Store.
        .task {
            TipPrompt.recordFirstLaunch()
            tipJar.startListening()
        }
        // Fold the write-ahead log back into the database on the way out. `scenePhase`
        // rather than an AppKit termination notification, so this stays cross-platform
        // and works the same on iOS.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                Task { await model.flush() }
            }
        }
        // The optional app lock. `initial: true` so a cold launch with the lock on asks
        // straight away rather than waiting for the first background-and-return.
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .background:
                lock.sceneDidEnterBackground()
            case .active:
                model.syncClock()
                openTappedNotification()
                // On launch too, since this runs with `initial: true`. A night's sleep
                // or a run may have arrived since the last read; a profile loaded
                // meanwhile keeps the readings (see `AppModel.profile`).
                Task { await model.refreshHealth() }
                // Answers given from a reminder while BodVod was away, and the
                // reminders put back in line with the plan.
                Task {
                    await model.refreshSchedule()
                    if model.draftError != nil, model.canRetryDraftPersistence {
                        await model.retryDraftPersistence()
                    }
                }
                Task { await lock.sceneDidBecomeActive() }
                offerHealthInviteIfDue()
            default:
                break
            }
        }
        // Unlocked, or the lock decided not to lock: the first chance to invite.
        .onChange(of: isCovered) { _, covered in
            if !covered {
                offerHealthInviteIfDue()
                offerDayToPlan()
            }
        }
    }

    private func notificationContent(theme: AppTheme) -> some View {
        lifecycleContent(theme: theme)
        // A reminder's button tapped while BodVod is open.
        .onReceive(
            NotificationCenter.default.publisher(for: ScheduleStorage.didAnswer)
                .receive(on: DispatchQueue.main)
        ) { _ in
            Task { await model.refreshSchedule() }
        }
        // A notification tapped, with BodVod open or in the background.
        .onReceive(
            NotificationCenter.default.publisher(for: NotificationTaps.didTap)
                .receive(on: DispatchQueue.main)
        ) { _ in
            openTappedNotification()
        }
        // The rest countdown on the Lock Screen or in the Dynamic Island, tapped.
        .onOpenURL { url in
            if url == RestActivityLink.url { tab = .workout }
        }
        // Midnight, or the phone's clock or time zone changing: every reminder's time
        // is worked out again from the plan.
        .onReceive(Self.clockChanges) { _ in
            model.syncClock()
            Task { await model.refreshHealth() }
            Task { await model.syncReminders() }
        }
        .onChange(of: model.dayToPlan) { _, _ in offerDayToPlan() }
    }

    private func presentedContent(theme: AppTheme) -> some View {
        notificationContent(theme: theme)
        // The cover, while locked — and whenever the app is not in the foreground with
        // the lock on, which is what keeps the app-switcher snapshot from showing your
        // log. The overlay is in this view's own frame, so the very first frame of a
        // locked launch is covered.
        .overlay {
            if isCovered {
                PrivacyCover(lock: lock, showsUnlock: lock.isLocked && scenePhase == .active)
            }
        }
        // An overlay sits underneath anything presented over this view — a sheet, the
        // share sheet, the camera — so on the phone the cover is also a window of its
        // own, above the app's, that covers all of them.
        #if os(iOS)
        .background {
            PrivacyCoverHost(
                lock: lock,
                isCovering: isCovered,
                showsUnlock: lock.isLocked && scenePhase == .active
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: introductionBinding, onDismiss: introductionDismissed) {
            OnboardingView(lock: lock, model: model, questionsOnly: asksQuestionsOnly) {
                finishIntroduction()
            }
        }
        #else
        .sheet(isPresented: introductionBinding, onDismiss: introductionDismissed) {
            OnboardingView(lock: lock, model: model, questionsOnly: asksQuestionsOnly) {
                finishIntroduction()
            }
        }
        #endif
        .sheet(isPresented: $showsHealthInvite, onDismiss: offerDayToPlan) {
            HealthInviteView(model: model, asksForSteps: invitesForSteps)
        }
        .sheet(item: $plannedDay) { item in
            PlanDaySheet(model: model, day: item.day)
        }
        #if DEBUG && targetEnvironment(simulator)
        .sheet(item: $screenshotSheet) { destination in
            screenshotDestination(destination)
                .presentationDetents([.large])
        }
        #endif
    }

    #if DEBUG && targetEnvironment(simulator)
    private func screenshotPath(for candidate: Tab) -> Binding<[ScreenshotScreen]> {
        Binding(
            get: { candidate == ScreenshotLaunch.screen.tab ? screenshotPath : [] },
            set: { if candidate == ScreenshotLaunch.screen.tab { screenshotPath = $0 } }
        )
    }

    private func prepareScreenshotIfRequested() async {
        guard ScreenshotLaunch.isEnabled, !preparedScreenshot else { return }
        preparedScreenshot = true
        let destination = ScreenshotLaunch.screen
        model.cancelWorkout()
        tab = destination.tab
        switch destination {
        case .today, .recovery:
            break
        case .workout:
            model.profile.warmUpSets = false
            let exerciseIDs = [
                "barbell-bench-press", "barbell-row", "dumbbell-shoulder-press",
            ]
            let routine = WorkoutTemplate(
                name: "Upper body",
                items: exerciseIDs.enumerated().map { index, exerciseID in
                    TemplateItem(exerciseID: exerciseID, order: index, sets: 3, reps: 8)
                },
                createdAt: model.asOf
            )
            await model.startWorkout(from: routine)
            if let entry = model.activeSession?.orderedEntries.first {
                for record in entry.sets.prefix(2) {
                    model.completeSet(setID: record.id, inEntry: entry.id)
                }
                let seconds = RestAdvice.seconds(
                    prescribed: entry.targetRestSeconds ?? 120,
                    loggedRIR: entry.sets.first?.rir,
                    targetRIR: model.todaysTargetRIR
                )
                model.startRest(after: entry.id, seconds: seconds)
            }
        case .explanation, .form, .chat, .tipjar:
            screenshotSheet = destination
        case .progress, .character, .themes, .history:
            screenshotPath = [destination]
        }
        await Task.yield()
        if destination != .chat { ScreenshotLaunch.markReady() }
    }

    @ViewBuilder private func screenshotDestination(_ destination: ScreenshotScreen) -> some View {
        switch destination {
        case .explanation:
            InfoSheet(start: .progression)
        case .form:
            if let exercise = model.catalog.exercise(id: "barbell-bench-press") {
                ExerciseGuideSheet(exercise: exercise)
            }
        case .progress:
            ProgressScreen(model: model)
        case .character:
            ScrollView {
                TrainingCharacterSettings(model: model)
                    .padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            .navigationTitle("Character")
        case .themes:
            ScrollView {
                AppearanceSettings(coins: model.coins)
                    .padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            .navigationTitle("Theme")
        case .history:
            HistoryListView(model: model)
        case .chat:
            FitnessChatView(context: model.coachContext, offline: model.offlineCoach)
        case .tipjar:
            TipJarView(asks: false)
        case .today, .workout, .recovery:
            EmptyView()
        }
    }
    #endif

    /// Whether the privacy cover is up.
    private var isCovered: Bool {
        lock.isLocked
            || (lock.policy.isEnabled && (scenePhase != .active || lock.isDecidingWhetherToLock))
    }

    private var introductionBinding: Binding<Bool> {
        Binding(
            get: { showsIntroduction && !lock.isLocked },
            set: { isShown in
                if !isShown { showsIntroduction = false }
            }
        )
    }

    private func finishIntroduction() {
        Onboarding.markComplete()
        showsIntroduction = false
    }

    private func introductionDismissed() {
        offerHealthInviteIfDue()
        offerDayToPlan()
    }

    /// The time picker for the day a reminder asked about, never over the
    /// introduction, the lock or the Apple Health invitation.
    private func offerDayToPlan() {
        guard let day = model.dayToPlan, !showsIntroduction, !showsHealthInvite, !isCovered
        else { return }
        model.dayToPlan = nil
        plannedDay = DayToPlan(day: day)
    }

    /// The screen the last tapped notification is about: the rest alert opens the
    /// workout, a reminder to start opens the workout or Today, and the rest open Today.
    /// Waits for the first load, so a workout put back from storage counts.
    private func openTappedNotification() {
        guard model.hasLoaded, let destination = NotificationTaps.take() else { return }
        switch destination {
        case .today:
            tab = .today
        case .workout:
            tab = .workout
        case .startWorkout:
            tab = model.activeSession == nil ? .today : .workout
        }
    }

    /// The day turning over, and the phone's clock or time zone being changed, on the
    /// main thread.
    private static var clockChanges: AnyPublisher<Notification, Never> {
        let center = NotificationCenter.default
        return Publishers.Merge3(
            center.publisher(for: .NSCalendarDayChanged),
            center.publisher(for: .NSSystemTimeZoneDidChange),
            center.publisher(for: .NSSystemClockDidChange)
        )
        .receive(on: DispatchQueue.main)
        .eraseToAnyPublisher()
    }

    /// After the introduction, never over it or over the lock. Someone who has never
    /// turned Apple Health on is asked whether to; someone who turned it on before
    /// steps were read is asked for steps. Once per phone, either way.
    private func offerHealthInviteIfDue() {
        guard model.hasLoaded, model.activeSession == nil, !checkedHealthInvite,
              !showsIntroduction, !isCovered, plannedDay == nil else { return }
        checkedHealthInvite = true
        guard model.isHealthInviteDue else { return }
        invitesForSteps = model.asksForNewHealthAccess
        model.markHealthInviteShown()
        showsHealthInvite = true
    }

    @ViewBuilder private func screen(for tab: Tab) -> some View {
        switch tab {
        case .today: TodayView(model: model) { self.tab = .workout }
        case .workout: ActiveWorkoutView(model: model)
        case .body: BodyView(model: model)
        case .catalog: CatalogView(model: model)
        case .settings: SettingsView(model: model)
        }
    }
}

/// The profile controls that actually change engine output, so their effect is
/// visible immediately on the other screens.
public struct SettingsView: View {
    @Environment(\.colorScheme) private var scheme
    #if os(iOS)
    @Environment(WorkoutAudio.self) private var workoutAudio: WorkoutAudio?
    @Environment(VoiceLogger.self) private var voiceLogger: VoiceLogger?
    #endif
    /// Optional so the view still works outside ``RootView``, which provides it.
    @Environment(AppLock.self) private var lock: AppLock?
    @Bindable var model: AppModel
    /// Saving over settings that could not be read asks first: it cannot be undone.
    @State private var confirmsReplacingSettings = false
    @State private var showsGuide = false
    @State private var showsIntroduction = false
    /// Deleting every workout asks first: it cannot be undone.
    @State private var confirmsDeletion = false
    /// Which half of the tab is showing.
    @State private var page: Page = .profile
    /// Whether Apple Health is on, for its row.
    @AppStorage(HealthPreferences.enabledKey) private var usesAppleHealth = false
    /// The theme's name, shown on its row.
    @AppStorage(AppTheme.storageKey) private var storedTheme = AppTheme.midnight.rawValue
    /// The character's name, shown on its row.
    @AppStorage(TrainingCharacter.storageKey) private var storedCharacter = TrainingCharacter.kai.rawValue
    /// The tip jar, opened from its row.
    @State private var showsTipJar = false

    /// Profile and app settings, under one tab — the same split as Body's Recovery
    /// and Volume — so neither half is a long scroll past the other.
    enum Page: String, CaseIterable, Hashable {
        case profile, app

        var title: String {
            switch self {
            case .profile: "Profile"
            case .app: "App"
            }
        }
    }

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                switch page {
                case .profile: profilePage
                case .app: appPage
                }
            }
            .padding(Theme.gutter)
        }
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Settings")
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Show", selection: $page) {
                ForEach(Page.allCases, id: \.self) { candidate in
                    Text(candidate.title).tag(candidate)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 8)
            .background(Theme.plane.resolve(scheme))
        }
        // Profile changes are saved as they are made. Until now only the Recovery
        // group's Save button wrote them, so a new goal or experience level quietly
        // reverted on the next launch.
        .onChange(of: model.profile) { _, _ in
            Task { await model.saveSettings() }
        }
        .onChange(of: model.recovery) { _, _ in
            Task { await model.saveSettings() }
        }
    }

    // MARK: Pages
    //
    // Each half of the tab is a short list of rows, and each row opens its own page.
    // The groups used to sit one under another, which made both halves a long scroll
    // where everything competed for attention.

    /// You and your training: everything that feeds the engine.
    private var profilePage: some View {
        VStack(alignment: .leading, spacing: Theme.gutter) {
            profileSummary

            SettingsRowGroup {
                row("Training", symbolName: "figure.strengthtraining.traditional",
                    value: model.profile.goal.displayName) { trainingGroup }
                SettingsRowDivider()
                row("Schedule", symbolName: "calendar.badge.clock") { ScheduleView(model: model) }
                SettingsRowDivider()
                row("Body", symbolName: "figure.arms.open") { BodySettings(model: model) }
                SettingsRowDivider()
                row("Equipment", symbolName: "dumbbell") { EquipmentSettings(model: model) }
            }

            SettingsRowGroup {
                row("Injuries and limits", symbolName: "bandage") {
                    ExclusionSettings(model: model)
                }
                SettingsRowDivider()
                row("Priority muscles", symbolName: "star") { PrioritySettings(model: model) }
                SettingsRowDivider()
                row("During a workout", symbolName: "timer") { WorkoutSettings(model: model) }
                SettingsRowDivider()
                row("Recovery", symbolName: "waveform.path.ecg") { recoveryGroup }
            }

            #if os(iOS)
            if model.garmin.transport != nil {
                SettingsRowGroup {
                    row("Garmin", symbolName: "applewatch", value: model.garmin.watch ?? "Set up") {
                        GarminSettings(model: model)
                    }
                }
            }
            #endif

            if model.isAppleHealthAvailable {
                SettingsRowGroup {
                    row("Apple Health", symbolName: "heart.text.square",
                        value: usesAppleHealth ? "On" : "Off") {
                        HealthSettings(model: model)
                    }
                }
            }

            Text("Everything here feeds the engine directly. Change one and the other tabs recompute.")
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The app itself: how it looks, privacy, your data, and the rest.
    private var appPage: some View {
        VStack(alignment: .leading, spacing: Theme.gutter) {
            SettingsRowGroup {
                row("Theme", symbolName: "paintpalette", value: AppTheme(stored: storedTheme).name) {
                    AppearanceSettings(coins: model.coins)
                }
                SettingsRowDivider()
                row(
                    "Character",
                    symbolName: "figure.stand",
                    value: TrainingCharacter(stored: storedCharacter).name
                ) {
                    TrainingCharacterSettings(model: model)
                }
                SettingsRowDivider()
                // A sheet rather than a pushed page: the tip jar is also the one-time
                // prompt after a workout, and has its own Close button.
                Button {
                    showsTipJar = true
                } label: {
                    SettingsRow(title: "Tip jar", symbolName: "heart")
                }
                .buttonStyle(.plain)
                SettingsRowDivider()
                row(
                    "Reminders",
                    symbolName: "bell",
                    value: model.reminderSettings.isAnyOn ? "On" : "Off"
                ) {
                    ReminderSettings(model: model)
                }
                SettingsRowDivider()
                if lock != nil {
                    row("Privacy", symbolName: "lock") { privacyGroup }
                    SettingsRowDivider()
                }
                row("Your data", symbolName: "externaldrive") { TransferSection(model: model) }
                #if os(iOS)
                if let workoutAudio {
                    SettingsRowDivider()
                    row(
                        "Voice", symbolName: "headphones",
                        value: workoutAudio.isEnabled || voiceLogger?.isEnabled == true ? "On" : "Off"
                    ) {
                        WorkoutAudioSettings(audio: workoutAudio, voice: voiceLogger)
                    }
                }
                #endif
            }

            SettingsRowGroup {
                row("How BodVod works", symbolName: "book") { guideGroup }
                SettingsRowDivider()
                row("What BodVod doesn't know", symbolName: "exclamationmark.shield") {
                    LimitationsNotice()
                }
                SettingsRowDivider()
                row("Privacy policy", symbolName: "hand.raised") { PrivacyPolicyView() }
                SettingsRowDivider()
                row("Terms of use", symbolName: "doc.text") { TermsOfUseView() }
                SettingsRowDivider()
                row("About this build", symbolName: "info.circle") { aboutGroup }
            }
        }
        .sheet(isPresented: $showsTipJar) {
            TipJarView(asks: false)
        }
    }

    /// Who the plan is for, at a glance, above the rows that change it.
    private var profileSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.profile.goal.displayName)
                .font(Theme.title)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text(
                "\(model.profile.experience.displayName) · "
                    + "\(model.profile.daysPerWeek)× a week · "
                    + "\(model.profile.sessionMinutes) min"
            )
            .font(Theme.body)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
        .card()
        .accessibilityElement(children: .combine)
    }

    /// A row that opens `content` on a page of its own.
    private func row<Content: View>(
        _ title: String,
        symbolName: String,
        value: String? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        NavigationLink {
            SettingsDetailPage(title) { content() }
        } label: {
            SettingsRow(title: title, symbolName: symbolName, value: value)
        }
        .buttonStyle(.plain)
    }

    // MARK: Groups

    private var trainingGroup: some View {
        group("Training") {
            picker("Goal", info: .goal, selection: Binding(
                get: { model.profile.goal },
                set: { model.profile.goal = $0 }
            ), options: TrainingGoal.allCases) { $0.displayName }

            if model.profile.goal == .fatLoss {
                Text(
                    "Workouts stick to strength training that fits your time. "
                        + "What you eat and how active you are day to day "
                        + "play a big part in fat loss too."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            }

            picker("Experience", info: .experience, selection: Binding(
                get: { model.profile.experience },
                set: { model.profile.experience = $0 }
            ), options: ExperienceLevel.allCases) { $0.displayName }

            HStack {
                Text("Session length")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                InfoButton(topic: .sessionLength)
                Spacer()
                Stepper(
                    value: Binding(
                        get: { model.profile.sessionMinutes },
                        set: { model.profile.sessionMinutes = min(max($0, 20), 120) }
                    ),
                    in: 20...120,
                    step: 5
                ) {
                    Text("\(model.profile.sessionMinutes) min")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                }
                .fixedSize()
            }

            HStack {
                Text("Sessions per week")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                InfoButton(topic: .trainingDays)
                Spacer()
                Stepper(
                    value: Binding(
                        get: { model.profile.daysPerWeek },
                        set: { model.profile.daysPerWeek = min(max($0, 1), 7) }
                    ),
                    in: 1...7
                ) {
                    Text("\(model.profile.daysPerWeek)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                }
                .fixedSize()
            }
            let usualDays = model.schedule.usualWeekdays.count
            if usualDays > 0, usualDays != model.profile.daysPerWeek {
                Text(
                    "Your usual week in Schedule has \(usualDays) "
                        + (usualDays == 1 ? "day." : "days.")
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }

            picker("Units", selection: Binding(
                get: { model.profile.units },
                set: { model.profile.units = $0 }
            ), options: UnitSystem.allCases) { $0.displayName }
        }
    }

    /// The one knob on the recovery estimate. Saved as it moves, like the rest of the
    /// profile, so there is no Save button to forget.
    private var recoveryGroup: some View {
        let scale = model.recovery.scale
        let suggested = model.recalibrated.scale
        return group("Recovery", info: .sessionRPE) {
            HStack {
                Text("Recovery speed")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                Spacer()
                Text(recoverySpeedLabel(scale))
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
            .accessibilityLabel("Recovery speed")
            .accessibilityValue(recoverySpeedLabel(scale))
            Text(
                "How quickly BodVod assumes you recover between workouts, against its "
                    + "starting estimate. Slide right if you usually feel fresher than it "
                    + "expects, left if you feel more worn. From how hard you've rated your "
                    + "sessions, about \(recoverySpeedLabel(suggested)) looks right."
            )
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)

            if abs(suggested - scale) >= 0.005 {
                Button("Use \(suggested.formatted(.number.precision(.fractionLength(2))))×") {
                    model.recovery = model.recalibrated
                }
                .buttonStyle(.secondary)
            }
        }
    }

    /// "1.20×, faster": the number and what it means.
    private func recoverySpeedLabel(_ scale: Double) -> String {
        let number = scale.formatted(.number.precision(.fractionLength(2))) + "×"
        if abs(scale - 1) < 0.005 { return number + ", the starting estimate" }
        return number + (scale > 1 ? ", faster" : ", slower")
    }

    private var aboutGroup: some View {
        group("About this build") {
            detail("Schema", "v\(BodVod.schemaVersion)")
            detail("Build", BodVod.buildSummary)
            detail("Exercises", "\(model.catalog.count)")
            detail("Sessions loaded", "\(model.sessions.count)")
            Text(
                model.seedsSampleHistory
                    ? "History starts as generated sample data, but it is written to "
                        + "the store on first launch — anything you log from here is "
                        + "really saved and survives quitting."
                    : "Every workout you save is kept on this phone and survives "
                        + "quitting."
            )
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
            if let problem = model.storageUnavailableReason {
                NoticeBanner(text: problem, symbolName: "exclamationmark.triangle")
            }
            if let error = model.historyLoadError {
                NoticeBanner(
                    text: "Saved workouts could not be read: \(error)",
                    symbolName: "exclamationmark.triangle"
                )
            }
            if let error = model.settingsLoadError {
                NoticeBanner(
                    text: "Saved settings could not be read: \(error)",
                    symbolName: "exclamationmark.triangle"
                )
                if model.settingsUnreadable {
                    Button("Replace them with the settings in use") {
                        confirmsReplacingSettings = true
                    }
                    .buttonStyle(.secondary)
                    .confirmationDialog(
                        "Replace the saved settings?",
                        isPresented: $confirmsReplacingSettings,
                        titleVisibility: .visible
                    ) {
                        Button("Replace", role: .destructive) {
                            Task { await model.replaceUnreadableSettings() }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(
                            "The settings shown here are saved over the ones that "
                                + "could not be read, so they are kept from now on. "
                                + "An update that could have read the old ones will "
                                + "no longer have them."
                        )
                    }
                }
            }
            if let error = model.storeError {
                NoticeBanner(
                    text: "Store error: \(error)",
                    symbolName: "exclamationmark.triangle"
                )
            }
            Button(role: .destructive) {
                confirmsDeletion = true
            } label: {
                Text(
                    model.seedsSampleHistory
                        ? "Delete all workouts and reseed sample data"
                        : "Delete all workouts and routines"
                )
            }
            .buttonStyle(.secondary)
            .confirmationDialog(
                "Delete every workout and routine?",
                isPresented: $confirmsDeletion,
                titleVisibility: .visible
            ) {
                Button("Delete all workouts", role: .destructive) {
                    Task { await model.deleteAllWorkouts() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "Your records, recovery, and progress go with them, and this "
                        + "cannot be undone. Your settings stay. A backup keeps your "
                        + "workouts but not your routines, so make one first if you "
                        + "might want them back."
                )
            }
        }
    }

    /// Every explanation in one place, and the introduction again for anyone who
    /// skipped it.
    private var guideGroup: some View {
        group("How BodVod works") {
            Text(
                "What every number means and how it is worked out. The same explanations "
                    + "sit behind each ⓘ in the app."
            )
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    showsGuide = true
                } label: {
                    Label("Open the guide", systemImage: "book")
                        .font(.caption)
                }
                .buttonStyle(.secondary)

                Button {
                    showsIntroduction = true
                } label: {
                    Label("Show the introduction", systemImage: "sparkles")
                        .font(.caption)
                }
                .buttonStyle(.secondary)
            }
        }
        .sheet(isPresented: $showsGuide) {
            InfoSheet(start: nil)
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $showsIntroduction) {
            OnboardingView(lock: lock, model: model) { showsIntroduction = false }
        }
        #else
        .sheet(isPresented: $showsIntroduction) {
            OnboardingView(lock: lock, model: model) { showsIntroduction = false }
        }
        #endif
    }

    @ViewBuilder private var privacyGroup: some View {
        if let lock {
            group("Privacy", info: .appLock) {
                Toggle(
                    "Lock with \(DeviceOwnerAuthentication.methodName)",
                    isOn: Binding(
                        get: { lock.policy.isEnabled },
                        set: { enabled in Task { await lock.setEnabled(enabled) } }
                    )
                )
                .font(.caption)
                .toggleStyle(.switch)
                .controlSize(.mini)

                if lock.policy.isEnabled {
                    picker("Ask again", selection: Binding(
                        get: { lock.policy.timeout },
                        set: { lock.setTimeout($0) }
                    ), options: AppLockTimeout.allCases) { $0.displayName }
                }

                Text(
                    "Asks for \(DeviceOwnerAuthentication.methodName) when you open BodVod "
                        + "and hides your log in the app switcher. Separately, your history "
                        + "is encrypted by iOS whenever the phone is locked, whether or not "
                        + "this is on."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)

                if let message = lock.message {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(Theme.statusInk(Theme.statusWarning, scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func group<Content: View>(
        _ title: String,
        info: InfoTopic? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                Text(title)
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                if let info {
                    InfoButton(topic: info)
                }
            }
            content()
        }
        .card(padding: 12)
    }

    private func picker<T: Hashable>(
        _ label: String,
        info: InfoTopic? = nil,
        selection: Binding<T>,
        options: [T],
        title: @escaping (T) -> String
    ) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            if let info {
                InfoButton(topic: info)
            }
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

/// Recovery and Volume, under one tab.
///
/// Both answer "how is my body doing" — one by fatigue, one by weekly sets — so they
/// sit behind a single switch rather than taking two of the five tab slots.
struct BodyView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var page: Page = .recovery

    enum Page: String, CaseIterable, Hashable {
        case recovery, volume

        var title: String {
            switch self {
            case .recovery: "Recovery"
            case .volume: "Volume"
            }
        }
    }

    var body: some View {
        Group {
            switch page {
            case .recovery: RecoveryView(model: model)
            case .volume: VolumeView(model: model)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Show", selection: $page) {
                ForEach(Page.allCases, id: \.self) { candidate in
                    Text(candidate.title).tag(candidate)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 8)
            .background(Theme.plane.resolve(scheme))
        }
        .navigationTitle("Body")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
