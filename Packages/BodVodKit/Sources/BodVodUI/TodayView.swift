import BodVodCore
import SwiftUI

/// The day's plan: what to lift, how much, and why.
///
/// The "why" is the point. Every other tracker hands you a number; this shows the
/// reasoning next to it, which is the only way you can tell when it is wrong.
public struct TodayView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    private let onOpenWorkout: () -> Void
    /// The exercise just ruled out from a plan card, kept for its Undo.
    @State private var justExcluded: Exercise?
    /// The day someone chose to keep the lighter plan, so a new day's suggestion
    /// can still appear if Today stays open overnight.
    @State private var dismissedSleepRestSuggestionDay: Date?
    /// A day being planned from the week at the top or the quest panel.
    @State private var dayToPlan: DayToPlan?
    @State private var showsPastWorkout = false
    @State private var showsChat = false
    @AppStorage(TrainingCharacter.shownKey) private var showsCharacter = true

    public init(model: AppModel, onOpenWorkout: @escaping () -> Void = {}) {
        self.model = model
        self.onOpenWorkout = onOpenWorkout
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                VStack(alignment: .leading, spacing: 10) {
                    WeekStrip(model: model) { dayToPlan = DayToPlan(day: $0) }
                    problems
                    if dismissedSleepRestSuggestionDay.map({
                        Calendar.current.isDate($0, inSameDayAs: model.asOf)
                    }) != true,
                       let sleepHours = model.todayVeryShortSleepHours
                    {
                        HealthSleepRestPrompt(model: model, hours: sleepHours) {
                            dismissedSleepRestSuggestionDay = Calendar.current.startOfDay(
                                for: model.asOf
                            )
                        }
                    }
                    questPanel
                }
                if showsCharacter {
                    TrainingCharacterCard(
                        form: model.trainingForm, coins: model.coins, stepsToday: model.stepsToday,
                        focus: model.questMuscleFocus
                    )
                }
                HeroArcCard(model: model)
                WalkingTrailCard(model: model)
                HealthWorkoutPrompt(model: model) { showsPastWorkout = true }
                keepQuestionCard
                ReadinessRow(model: model)
                SleepLifestyleLink(model: model)
                if model.activeSession == nil {
                    placePicker
                }
                focusPicker
                plan
                moreLinks
                // Where the loads are actually being prescribed, not buried in a licence.
                LimitationsNotice(isCompact: true)
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Today")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showsChat = true
                } label: {
                    Label("Ask BodVod", systemImage: "bubble.left.and.text.bubble.right")
                }
            }
        }
        .sheet(isPresented: $showsChat) {
            FitnessChatView(context: model.coachContext, offline: model.offlineCoach)
        }
        .sheet(item: $dayToPlan) { item in
            PlanDaySheet(model: model, day: item.day)
        }
        .sheet(isPresented: $showsPastWorkout, onDismiss: {
            if model.activeSession != nil {
                model.outsideWorkoutLoggedManually()
                onOpenWorkout()
            }
        }) {
            PastWorkoutSheet(model: model)
        }
    }

    @ViewBuilder private var problems: some View {
        DraftPersistenceNotice(model: model)
        if let problem = model.storageUnavailableReason {
            NoticeBanner(text: problem, symbolName: "exclamationmark.triangle")
        }
        if let problem = model.loadProblemSummary {
            NoticeBanner(text: problem, symbolName: "exclamationmark.triangle")
        }
        if let error = model.catalogError {
            NoticeBanner(
                text: "Catalog failed to load: \(error)",
                symbolName: "exclamationmark.triangle"
            )
        }
    }

    // MARK: The quest

    /// Today's workout, framed as the day's quest: what it is at a glance, and one
    /// button to start it. Everything else on the screen is supporting detail, so this
    /// is the only System window here and the only filled button.
    @ViewBuilder private var questPanel: some View {
        if let active = model.activeSession {
            let total = active.entries.reduce(0) { $0 + $1.sets.count }
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.isLoggingPastWorkout ? "Logging a past workout" : "Workout in progress")
                        .font(Theme.title)
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    Text(model.garminUnits == nil
                         ? "\(active.completedSetCount) of \(total) sets logged"
                         : "Logging on Garmin · \(total) planned sets")
                        .font(Theme.body)
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                }
                if model.garminUnits == nil {
                    QuestProgressBar(
                        fraction: total > 0 ? Double(active.completedSetCount) / Double(total) : 0
                    )
                }
                TrainingAnatomy(exercises: model.questExercises)
                Button(action: onOpenWorkout) {
                    Label(model.garminUnits == nil ? "Continue" : "Watch sync", systemImage: "arrow.right")
                }
                .buttonStyle(.primary)
            }
            .systemPanel("Quest in progress", symbolName: "bolt.fill")
        } else if model.plan.isEmpty {
            let isRest = model.profile.isRestDay(model.asOf)
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(isRest ? "Rest and recover" : "Nothing planned")
                        .font(Theme.title)
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    Text(
                        isRest
                            ? "A rest day. Recovery keeps updating as your last sessions fade."
                            : "Nothing to plan right now. The notes below say why."
                    )
                    .font(Theme.body)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    scheduleLine
                }
                // The generated session is a suggestion, not an instruction. Building
                // your own is always there.
                Button {
                    model.startFreestyleWorkout()
                    onOpenWorkout()
                } label: {
                    Label("Build my own workout", systemImage: "square.and.pencil")
                }
                .buttonStyle(.secondaryFullWidth)
                .disabled(!model.canStartWorkout)
            }
            .systemPanel(isRest ? "Rest day" : "No quest today", symbolName: "moon.zzz")
        } else {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    questSummary
                    Text(model.plan.prefix(3).map(\.exercise.name).joined(separator: " · "))
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                    scheduleLine
                }
                TrainingAnatomy(exercises: model.plan.map(\.exercise))
                if model.fatigue.systemic >= Deload.systemicFatigueThreshold {
                    HStack(spacing: 2) {
                        StatusChip(
                            text: "Whole-body fatigue looks high — a lighter day may help",
                            tint: Theme.statusCritical,
                            symbolName: "exclamationmark.triangle.fill"
                        )
                        InfoButton(topic: .deload)
                    }
                }
                VStack(spacing: 8) {
                    Button {
                        model.startWorkout()
                        onOpenWorkout()
                    } label: {
                        Label("Start workout", systemImage: "play.fill")
                    }
                    .buttonStyle(.primary)

                    // A peer option, not buried in a menu.
                    Button {
                        model.startFreestyleWorkout()
                        onOpenWorkout()
                    } label: {
                        Text("Build my own instead")
                    }
                    .buttonStyle(.secondaryFullWidth)
                }
                .disabled(!model.canStartWorkout)
            }
            .systemPanel("Daily quest", symbolName: "scroll")
        }
    }

    /// The quest at a glance: how many lifts, how long, how many sets, what it hits.
    private var questSummary: some View {
        let sets = model.plan.reduce(0) { $0 + $1.prescription.sets }
        let minutes = model.generated.map { Int($0.estimatedMinutes.rounded()) }
        let place: String = model.todaysPlace.map { "\($0.displayName) · " } ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(model.plan.count)")
                    .scaledFont(Theme.displaySize, weight: .bold, design: .rounded)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    .contentTransition(.numericText())
                Text(model.plan.count == 1 ? "lift" : "lifts")
                    .scaledFont(20, weight: .semibold, design: .rounded)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                Spacer(minLength: 8)
                if let minutes, minutes > 0 {
                    Label("\(minutes) min", systemImage: "clock")
                        .font(Theme.body.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                }
            }
            Text(
                "\(sets) working sets · "
                    + place
                    + (model.focus == .auto ? "Auto focus" : model.focus.displayName)
            )
            .font(Theme.body)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Schedule

    /// Today's plan in one quiet line, and the way to change it. Nothing on a day with
    /// nothing planned, on a rest day, or once today's workout is logged.
    @ViewBuilder private var scheduleLine: some View {
        let today = model.today
        if model.workouts(on: today).isEmpty, !model.profile.isRestDay(model.asOf),
           let text = Self.scheduleText(model.schedule.plan(on: today))
        {
            Button {
                dayToPlan = DayToPlan(day: today)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .scaledFont(12, weight: .semibold)
                    Text(text)
                        .font(Theme.caption.weight(.medium))
                        .multilineTextAlignment(.leading)
                }
                .foregroundStyle(Theme.accentInk.resolve(scheme))
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Changes when you plan to train today")
        }
    }

    /// "Planned for 18:00 · Change", or `nil` when nothing is planned for today.
    static func scheduleText(_ plan: DayPlan) -> String? {
        switch plan {
        case .usual(let time?), .planned(let time): "Planned for \(time.formatted()) · Change"
        case .usual(nil): "Set a time for today"
        case .notTraining: "Not training today · Change"
        case .none: nil
        }
    }

    /// After a run of unanswered questions, whether to keep them coming: no nagging,
    /// and one tap to stop.
    @ViewBuilder private var keepQuestionCard: some View {
        if model.asksToKeepDailyQuestion {
            VStack(alignment: .leading, spacing: 10) {
                Text("Keep the daily question?")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(
                    "The last \(ReminderPlanner.unansweredLimit) went unanswered. If it isn't "
                        + "helping, turn it off. It's in Settings → Reminders if you want it back."
                )
                .font(Theme.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Keep asking") { model.keepDailyQuestion() }
                        .buttonStyle(.secondary)
                    Button("Turn off") { model.stopDailyQuestion() }
                        .buttonStyle(.secondary)
                }
            }
            .card()
        }
    }

    // MARK: Place

    /// Where today's workout happens. Your usual place comes first; any other is just
    /// for today, and the plan is made from what is usually there.
    private var placePicker: some View {
        let usual = model.profile.usualPlace
        let today = model.todaysPlace
        let others = EquipmentPreset.allCases.filter { $0 != usual }
        let subtitle = today.map { "Just for today. \($0.summary)." }
            ?? "Your usual place. Training somewhere else today? Pick it."

        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Where today", subtitle: subtitle)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    placeButton(usual?.displayName ?? "My equipment", isSelected: today == nil) {
                        model.todaysPlace = nil
                    }
                    ForEach(others, id: \.self) { place in
                        placeButton(place.displayName, isSelected: today == place) {
                            model.todaysPlace = place
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .sensoryFeedback(.selection, trigger: today)
        }
    }

    private func placeButton(
        _ title: String, isSelected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(title, action: action)
            .buttonStyle(ChipButtonStyle(isSelected: isSelected))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Focus

    /// What today's session concentrates on. Auto leaves it to recovery and weekly
    /// volume; any other choice narrows the plan to that split or body part, and the
    /// engine still decides which exercises and how heavy.
    private var focusPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Focus", subtitle: model.focus.summary, info: .focus)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(WorkoutFocus.pickerGroups.enumerated()), id: \.offset) { index, group in
                        if index > 0 {
                            Divider()
                                .frame(height: 20)
                                .overlay(Theme.gridline.resolve(scheme))
                        }
                        ForEach(group, id: \.self) { focus in
                            focusButton(focus)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .sensoryFeedback(.selection, trigger: model.focus)
            if model.focus == .auto, let suggestion = model.focusSuggestion {
                Button {
                    model.focus = suggestion.focus
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lightbulb")
                            .scaledFont(13, weight: .semibold)
                        Text("Try \(suggestion.focus.displayName): \(suggestion.reason)")
                            .font(Theme.caption)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Theme.accentInk.resolve(scheme))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Switches today's focus to \(suggestion.focus.displayName)")
            }
        }
    }

    private func focusButton(_ focus: WorkoutFocus) -> some View {
        let isSelected = model.focus == focus
        return Button(focus.displayName) { model.focus = focus }
            .buttonStyle(ChipButtonStyle(isSelected: isSelected))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: More

    /// Everything that is not today's workout, one tap away instead of stacked under
    /// it: the week's numbers, records, and how the plan was put together. Today is
    /// for starting the session, so it carries only what that needs.
    private var moreLinks: some View {
        SettingsRowGroup {
            link(
                "This week", symbolName: "calendar",
                value: "\(model.sessionsThisWeek) of \(model.profile.daysPerWeek)"
            ) {
                summary
            }
            if !model.records.isEmpty {
                SettingsRowDivider()
                link("Personal records", symbolName: "trophy", value: "\(model.records.count)") {
                    recordsSection
                }
            }
            if model.generated != nil || !model.plan.isEmpty {
                SettingsRowDivider()
                link("How this plan was made", symbolName: "wand.and.stars") {
                    planNotes
                }
            }
        }
    }

    private func link<Content: View>(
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

    // MARK: How the plan was made

    /// What the generator wants you to know, and the optional on-device refinement.
    /// Below the plan rather than above it: useful, but not what you came for.
    @ViewBuilder private var planNotes: some View {
        if model.generated != nil || !model.plan.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                generatorNotes
                aiControls
            }
        }
    }

    /// The time estimate, and anything the generator could not fit. Shown rather than
    /// hidden — a session that quietly omits work reads as "you are covered" when you
    /// are not.
    @ViewBuilder private var generatorNotes: some View {
        if let generated = model.generated {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .scaledFont(13)
                        .foregroundStyle(Theme.accentInk.resolve(scheme))
                    Text(
                        "Built for "
                            + "\(generated.budgetMinutes) min · estimated "
                            + String(format: "%.0f", generated.estimatedMinutes)
                            + " min"
                    )
                    .font(Theme.caption.weight(.medium))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    Spacer(minLength: 4)
                    InfoButton(topic: .howPlansWork)
                }
                ForEach(generated.notes, id: \.self) { note in
                    Text(note)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .card()
        }
    }

    /// Optional on-device refinement. The ordinary generated plan remains available
    /// immediately and stays in place whenever Apple’s local model is unavailable.
    @ViewBuilder private var aiControls: some View {
        if !model.plan.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("On-device suggestions", systemImage: "sparkles")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))

                if model.isPersonalizingPlan {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Considering your training on this device…")
                            .font(Theme.caption)
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    }
                } else if let reason = model.localAIUnavailableReason {
                    Text(reason)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Button {
                        Task { await model.personalizePlanWithLocalAI() }
                    } label: {
                        Label(
                            model.didPersonalizePlan
                                ? "Refresh suggestions"
                                : "Personalize this workout",
                            systemImage: "sparkles"
                        )
                    }
                    .buttonStyle(.secondary)
                    .disabled(model.isPersonalizingPlan)
                }

                if let message = model.localAIMessage, !model.isPersonalizingPlan {
                    Text(message)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("Runs on this device when Apple’s model is available. The workout engine still decides equipment, recovery, time, and loads.")
                    .font(.caption)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .card()
        }
    }

    // MARK: This week

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            // A KPI grid of stat tiles, not a grouped bar chart of four numbers. Two
            // across, so each number gets room on a phone.
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                tiles
            }
            HStack(spacing: 10) {
                NavigationLink {
                    ProgressScreen(model: model)
                } label: {
                    Label("Progress", systemImage: "chart.line.uptrend.xyaxis")
                }
                .buttonStyle(.secondaryFullWidth)
                NavigationLink {
                    HistoryListView(model: model)
                } label: {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(.secondaryFullWidth)
            }
        }
    }

    @ViewBuilder private var tiles: some View {
        StatTile(
            label: "Sessions",
            value: "\(model.sessionsThisWeek)",
            caption: "of \(model.profile.daysPerWeek) planned"
        )
        StatTile(
            label: "Effective sets",
            value: String(format: "%.0f", model.weeklySetTotal),
            caption: "across all muscles",
            info: .effectiveSets
        )
        StatTile(
            label: "Systemic",
            value: "\(Int((model.fatigue.systemic * 100).rounded()))%",
            caption: "whole-body fatigue",
            info: .systemicFatigue
        )
        StatTile(
            label: "Under minimum",
            value: "\(model.underTrained.count)",
            caption: model.underTrained.isEmpty
                ? "every muscle has its weekly minimum"
                : "furthest behind: \(model.underTrained[0].muscle.displayName)",
            accent: model.underTrained.isEmpty ? Theme.statusGood : Theme.statusWarning,
            symbolName: model.underTrained.isEmpty ? "checkmark.circle" : "arrow.down.circle",
            info: .volumeLandmarks
        )
    }

    /// All-time bests, most recent first. Capped: this is a summary, and an
    /// exhaustive PR list belongs on its own screen if it ever earns one.
    @ViewBuilder private var recordsSection: some View {
        if !model.records.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(
                    title: "Personal records",
                    subtitle: "\(model.records.count) all-time bests, from your log",
                    info: .records
                )
                VStack(spacing: 0) {
                    let recent = Array(model.recentRecords.prefix(8))
                    ForEach(Array(recent.enumerated()), id: \.element.slotID) { index, record in
                        RecordRow(
                            record: record,
                            exerciseName: model.exerciseName(for: record),
                            units: model.profile.units
                        )
                        if index < recent.count - 1 {
                            Divider().overlay(Theme.gridline.resolve(scheme))
                        }
                    }
                }
                .card()
            }
        }
    }

    // MARK: The plan

    @ViewBuilder private var plan: some View {
        if !model.plan.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(
                    title: "The plan",
                    subtitle: "Tap a lift to see why it's here and how heavy",
                    info: .progression
                )
                // Only while it is still ruled out: allowing it back from Settings or a
                // form guide makes the notice untrue.
                if let excluded = justExcluded, model.isExcluded(exerciseID: excluded.id) {
                    excludedNotice(excluded)
                }
                ForEach(model.plan) { planned in
                    PrescriptionCard(
                        planned: planned,
                        units: model.profile.units,
                        onExclude: { exclude(planned.exercise) }
                    )
                }
            }
        }
    }
}

extension TodayView {
    /// Rule an exercise out from its card. The plan rebuilds without it straight away,
    /// which is the confirmation; the notice above the plan offers the way back.
    private func exclude(_ exercise: Exercise) {
        model.setExercise(exercise.id, excluded: true)
        justExcluded = exercise
    }

    private func excludedNotice(_ exercise: Exercise) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "hand.raised")
                .scaledFont(12, weight: .semibold)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            Text(
                "\(exercise.name) will not be suggested again. Settings → Injuries and "
                    + "limits lists everything you have ruled out."
            )
            .font(Theme.caption)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Undo") {
                model.setExercise(exercise.id, excluded: false)
                justExcluded = nil
            }
            .buttonStyle(.secondary)
        }
        .card()
    }
}

/// One exercise's card: the prescription up front, the reasoning and the loading a
/// tap away.
///
/// Collapsed by default so the plan reads as a list you can scan — what, and how
/// heavy — and the "why" is there the moment you want it, not competing for
/// attention before you do.
struct PrescriptionCard: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let planned: PlannedExercise
    let units: UnitSystem
    /// Offered as "Never suggest this" when set.
    var onExclude: (() -> Void)?

    @State private var isExpanded = false

    private var prescription: Prescription { planned.prescription }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(planned.exercise.name)
                                .font(Theme.headline)
                                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                                .multilineTextAlignment(.leading)
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(prescription.summary(in: units))
                                    .scaledFont(20, weight: .bold, design: .rounded)
                                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                                if let change = prescription.changeFromLastKg, abs(change) > 0.001 {
                                    Text(
                                        "\(change > 0 ? "+" : "−")"
                                            + Mass.formatted(abs(change), in: units)
                                    )
                                    .scaledFont(13, weight: .semibold)
                                    .foregroundStyle(change > 0 ? Theme.statusGood : Theme.statusCritical)
                                }
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.down")
                            .scaledFont(13, weight: .semibold)
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isExpanded ? "Hides the details" : "Shows why and how heavy")

                if let onExclude {
                    Menu {
                        Button(role: .destructive) {
                            onExclude()
                        } label: {
                            Label("Never suggest this", systemImage: "hand.raised")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .scaledFont(15, weight: .semibold)
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            .frame(minWidth: 32, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("More options for \(planned.exercise.name)")
                }
            }

            HStack(spacing: 2) {
                StatusChip(
                    text: prescription.reason.displayName,
                    tint: prescription.reason.tint,
                    symbolName: prescription.reason.symbolName
                )
                // One ⓘ per card: the progression explanation links on to RIR, rest,
                // loading, and the estimated max, rather than an ⓘ on every line.
                InfoButton(topic: .progression)
            }

            if isExpanded {
                details
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .card()
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prescription.reason.explanation)
                .font(Theme.body)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)

            // Why this exercise is here at all, as distinct from why the load is what
            // it is. Two different decisions, two different explanations.
            if let score = planned.score {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .scaledFont(12)
                        .foregroundStyle(Theme.accentInk.resolve(scheme))
                    Text(score.rationale)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Details are text, deliberately: none of this is magnitude data, so
            // none of it should be a chart.
            VStack(alignment: .leading, spacing: 6) {
                detail("Target", "\(prescription.reps) reps in \(prescription.repRange.description)"
                    + " · \(prescription.targetRIR.formatted(.number.precision(.fractionLength(0...1)))) RIR")
                detail("Rest", "\(prescription.restSeconds)s")
                if let plates = planned.plates {
                    detail("Load", plates.loadingDescription)
                }
                if let estimate = planned.estimate {
                    detail(
                        "Est. 1RM",
                        Mass.formatted(estimate.valueKg, in: units)
                            + " (\(Mass.formatted(estimate.lowKg, in: units, includeUnit: false))–"
                            + "\(Mass.formatted(estimate.highKg, in: units)))"
                    )
                }
                if let last = planned.lastPerformed {
                    detail("Last done", last.formatted(.relative(presentation: .named)))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.surfaceRaised.resolve(scheme))
            )
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(Theme.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(Theme.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
