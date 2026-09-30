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

    public init(model: AppModel, onOpenWorkout: @escaping () -> Void = {}) {
        self.model = model
        self.onOpenWorkout = onOpenWorkout
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                header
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
                ReadinessRow(model: model)
                focusPicker
                generatorNotes
                aiControls
                startControls
                summary
                plan
                recordsSection
                // Where the loads are actually being prescribed, not buried in a licence.
                LimitationsNotice(isCompact: true)
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Today")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.asOf, format: .dateTime.weekday(.wide).day().month(.wide))
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            // Exactly one hero figure per view. The number stays in primary ink and
            // the accent rides the unit beside it — a big figure wearing the accent
            // reads as a link, and the accent is reserved for things you can touch.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(model.plan.count)")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text("lifts")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Theme.accent.resolve(scheme))
            }
            if model.fatigue.systemic >= Deload.systemicFatigueThreshold {
                HStack(spacing: 2) {
                    StatusChip(
                        text: "Systemic fatigue high — deload advised",
                        tint: Theme.statusCritical,
                        symbolName: "exclamationmark.triangle.fill"
                    )
                    InfoButton(topic: .deload)
                }
            }
        }
    }

    /// What today's session concentrates on. Auto leaves it to recovery and weekly
    /// volume; any other choice narrows the plan to that split or body part, and the
    /// engine still decides which exercises and how heavy.
    private var focusPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Focus", subtitle: model.focus.summary, info: .focus)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(WorkoutFocus.pickerGroups.enumerated()), id: \.offset) { index, group in
                        if index > 0 {
                            Divider()
                                .frame(height: 18)
                                .overlay(Theme.gridline.resolve(scheme))
                        }
                        ForEach(group, id: \.self) { focus in
                            focusButton(focus)
                        }
                    }
                }
            }
            if model.focus == .auto, let suggestion = model.focusSuggestion {
                Button {
                    model.focus = suggestion.focus
                } label: {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "lightbulb")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Suggested: \(suggestion.focus.displayName) — \(suggestion.reason)")
                            .font(.caption2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Theme.accent.resolve(scheme))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Switches today's focus to \(suggestion.focus.displayName)")
            }
        }
        .card(padding: 12)
    }

    private func focusButton(_ focus: WorkoutFocus) -> some View {
        let isSelected = model.focus == focus
        return Button(focus.displayName) { model.focus = focus }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(isSelected ? Theme.accent.resolve(scheme) : Theme.inkMuted.resolve(scheme))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// What the generator wants you to know: the time estimate, and anything it could
    /// not fit. Shown rather than hidden — a session that quietly omits work reads as
    /// "you are covered" when you are not.
    @ViewBuilder private var generatorNotes: some View {
        if let generated = model.generated {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent.resolve(scheme))
                    Text(
                        "Generated for "
                            + "\(generated.budgetMinutes) min · estimated "
                            + String(format: "%.0f", generated.estimatedMinutes)
                            + " min"
                    )
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    Spacer(minLength: 4)
                    InfoButton(topic: .howPlansWork)
                }
                ForEach(generated.notes, id: \.self) { note in
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .card(padding: 12)
        }
    }

    /// Optional on-device refinement. The ordinary generated plan remains available
    /// immediately and stays in place whenever Apple’s local model is unavailable.
    @ViewBuilder private var aiControls: some View {
        if !model.plan.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("On-device workout suggestions", systemImage: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))

                if model.isPersonalizingPlan {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Considering your training on this device…")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    }
                } else if let reason = model.localAIUnavailableReason {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Button {
                        Task { await model.personalizePlanWithLocalAI() }
                    } label: {
                        Label(
                            model.didPersonalizePlan
                                ? "Refresh on-device suggestions"
                                : "Personalize this workout",
                            systemImage: "sparkles"
                        )
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isPersonalizingPlan)
                }

                if let message = model.localAIMessage, !model.isPersonalizingPlan {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("When available, Apple’s model runs on this device. The standard workout engine always controls equipment, recovery, time, and prescriptions.")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .card(padding: 12)
        }
    }

    /// Starting a workout is the primary action on this screen, so it sits above
    /// the summary rather than under the plan.
    @ViewBuilder private var startControls: some View {
        if let active = model.activeSession {
            Button(action: onOpenWorkout) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.isLoggingPastWorkout ? "Logging a past workout" : "Workout in progress")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        Text("\(active.completedSetCount) sets logged so far")
                            .font(.caption2)
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    }
                    Spacer()
                    Image(systemName: "arrow.right.circle.fill")
                        .foregroundStyle(Theme.accent.resolve(scheme))
                }
            }
            .buttonStyle(.plain)
            .card(padding: 12)
        } else {
            VStack(spacing: 6) {
                Button {
                    model.startWorkout()
                    onOpenWorkout()
                } label: {
                    Label("Start this workout", systemImage: "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.plan.isEmpty)

                // The generated session is a suggestion, not an instruction. Building
                // your own is a peer option, not buried in a menu.
                Button {
                    model.startFreestyleWorkout()
                    onOpenWorkout()
                } label: {
                    Label("Build my own instead", systemImage: "square.and.pencil")
                        .font(.caption)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader(title: "This week")
                NavigationLink {
                    ProgressScreen(model: model)
                } label: {
                    Label("Progress", systemImage: "chart.line.uptrend.xyaxis")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                NavigationLink {
                    HistoryListView(model: model)
                } label: {
                    Label("History", systemImage: "clock.arrow.circlepath")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
            }
            // A KPI row of stat tiles, not a grouped bar chart of four numbers.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { tiles }
                VStack(spacing: 8) { tiles }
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
            label: "Under MEV",
            value: "\(model.underTrained.count)",
            caption: model.underTrained.isEmpty
                ? "nothing lagging"
                : "worst: \(model.underTrained[0].muscle.displayName)",
            accent: model.underTrained.isEmpty ? Theme.statusGood : Theme.statusWarning,
            symbolName: model.underTrained.isEmpty ? "checkmark.circle" : "arrow.down.circle",
            info: .volumeLandmarks
        )
    }

    /// All-time bests, most recent first. Capped: this is a summary, and an
    /// exhaustive PR list belongs on its own screen if it ever earns one.
    @ViewBuilder private var recordsSection: some View {
        if !model.records.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(
                    title: "Personal records",
                    subtitle: "\(model.records.count) all-time bests, derived from your log",
                    info: .records
                )
                VStack(spacing: 0) {
                    ForEach(Array(model.recentRecords.prefix(8)), id: \.slotID) { record in
                        RecordRow(
                            record: record,
                            exerciseName: model.exerciseName(for: record),
                            units: model.profile.units
                        )
                        Divider().overlay(Theme.gridline.resolve(scheme))
                    }
                }
                .card(padding: 12)
            }
        }
    }

    private var plan: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(
                title: "The plan",
                subtitle: "Prescriptions from your logged history",
                info: .progression
            )
            if model.plan.isEmpty {
                Text(
                    model.profile.isRestDay(model.asOf)
                        ? "A rest day — nothing is planned."
                        : "Nothing to plan right now — the note above says why."
                )
                    .font(.callout)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .padding(.vertical, 24)
            } else {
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
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            Text(
                "\(exercise.name) will not be suggested again. Settings → Injuries and "
                    + "limits lists everything you have ruled out."
            )
            .font(.caption2)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Undo") {
                model.setExercise(exercise.id, excluded: false)
                justExcluded = nil
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .card(padding: 10)
    }
}

/// One exercise's card: the prescription, the reasoning, and the loading.
struct PrescriptionCard: View {
    @Environment(\.colorScheme) private var scheme

    let planned: PlannedExercise
    let units: UnitSystem
    /// Offered as "Never suggest this" when set.
    var onExclude: (() -> Void)?

    private var prescription: Prescription { planned.prescription }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(planned.exercise.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 8)
                StatusChip(
                    text: prescription.reason.displayName,
                    tint: prescription.reason.tint,
                    symbolName: prescription.reason.symbolName
                )
                // One ⓘ per card: the progression explanation links on to RIR, rest,
                // loading, and the estimated max, rather than an ⓘ on every line.
                InfoButton(topic: .progression)
                if let onExclude {
                    Menu {
                        Button(role: .destructive) {
                            onExclude()
                        } label: {
                            Label("Never suggest this", systemImage: "hand.raised")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            .frame(minWidth: 24, minHeight: 24)
                            .contentShape(Rectangle())
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("More options for \(planned.exercise.name)")
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(prescription.summary(in: units))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                if let change = prescription.changeFromLastKg, abs(change) > 0.001 {
                    Text(
                        "\(change > 0 ? "+" : "−")"
                            + Mass.formatted(abs(change), in: units)
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(change > 0 ? Theme.statusGood : Theme.statusCritical)
                }
            }

            Text(prescription.reason.explanation)
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)

            // Why this exercise is here at all, as distinct from why the load is what
            // it is. Two different decisions, two different explanations.
            if let score = planned.score {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.accent.resolve(scheme))
                    Text(score.rationale)
                        .font(.caption2)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Details are text, deliberately: none of this is magnitude data, so
            // none of it should be a chart.
            VStack(alignment: .leading, spacing: 3) {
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
        }
        .card(padding: 12)
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(.caption2)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
