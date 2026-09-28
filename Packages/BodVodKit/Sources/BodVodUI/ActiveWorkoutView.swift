import BodVodCore
import SwiftUI

/// Logging a workout, set by set.
///
/// This is the screen that gets used with a barbell waiting and one hand free, so
/// the target sits in front of you and logging a set is a single tap. Editing reps,
/// load, or RIR is available but never required — friction here is what stops people
/// logging at all, and an unlogged set is worth nothing to the engine.
public struct ActiveWorkoutView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel

    /// When the current rest period ends. Drives the countdown.
    @State private var restEndsAt: Date?
    /// Why the current rest is longer than prescribed, when it is.
    @State private var restNote: String?
    @State private var isFinishing = false
    /// Discard is armed by the first tap and committed by the second.
    @State private var isConfirmingDiscard = false
    /// Shown when adding an exercise to a workout you are building yourself.
    @State private var isPickingExercise = false
    @State private var pickerQuery = ""
    @State private var reportedRPE: Double = 7
    @State private var selectedGuide: Exercise?

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                if let session = model.activeSession {
                    header(session)
                    if let restEndsAt {
                        RestTimer(endsAt: restEndsAt, note: restNote) {
                            self.restEndsAt = nil
                        }
                    }
                    ForEach(session.orderedEntries) { entry in
                        entryCard(entry)
                    }
                    addExerciseControl
                    finishControls(session)
                } else {
                    empty
                    TemplatesSection(model: model)
                    HistorySection(model: model)
                }
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Workout")
        .onAppear(perform: syncExercisePickerWithSession)
        .onChange(of: model.activeSession?.id) { _, _ in
            syncExercisePickerWithSession()
        }
        .sheet(item: $selectedGuide) { exercise in
            ExerciseGuideSheet(exercise: exercise)
        }
    }

    // MARK: Header

    private func header(_ session: WorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.isFreestyle ? "Your own workout" : "In progress")
                .font(.caption)
                .foregroundStyle(Theme.accent.resolve(scheme))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(session.completedSetCount)")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text("of \(totalSets(session)) sets logged")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            }
            Text(
                "Volume so far "
                    + Mass.formatted(session.totalVolumeLoadKg, in: model.profile.units)
            )
            .font(.caption)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            // RIR is the column people ask about, so it gets its explanation up here
            // rather than an ⓘ on every set row.
            HStack(spacing: 2) {
                Text("Log reps, weight, and RIR — reps you had left")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                InfoButton(topic: .rir)
            }

            // Records are detected live, not at the end: a PR only feels like one
            // in the moment the set goes down.
            let earned = model.activeRecords
            if !earned.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    StatusChip(
                        text: earned.count == 1
                            ? "1 personal record"
                            : "\(earned.count) personal records",
                        tint: Theme.statusWarning,
                        symbolName: "trophy.fill"
                    )
                    ForEach(earned, id: \.slotID) { record in
                        RecordRow(
                            record: record,
                            exerciseName: model.exerciseName(for: record),
                            units: model.profile.units,
                            isNew: true
                        )
                    }
                }
                .card(padding: 12)
            }

            if let error = model.storeError {
                NoticeBanner(text: "Save failed: \(error)", symbolName: "exclamationmark.triangle")
            }
        }
    }

    private func totalSets(_ session: WorkoutSession) -> Int {
        session.entries.reduce(0) { $0 + $1.sets.count }
    }

    /// Starting an empty freestyle session from Today should land in the builder,
    /// with the exercise list already open. Also clear the picker when the active
    /// session changes to a generated workout or ends.
    private func syncExercisePickerWithSession() {
        isPickingExercise = model.isFreestyle && model.activeSession?.entries.isEmpty == true
        if isPickingExercise { pickerQuery = "" }
    }

    // MARK: Exercise

    private func entryCard(_ entry: ExerciseEntry) -> some View {
        let exercise = model.catalog.exercise(id: entry.exerciseID)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(exercise?.name ?? entry.exerciseID)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 8)
                if !model.activeRecords(forExercise: entry.exerciseID).isEmpty {
                    StatusChip(
                        text: "PR", tint: Theme.statusWarning, symbolName: "trophy.fill"
                    )
                }
                if entry.isFinished {
                    StatusChip(
                        text: "Done", tint: Theme.statusGood, symbolName: "checkmark.circle"
                    )
                }
                // Only offered while nothing here is logged — removing completed sets
                // would be silent data loss, so those must be un-ticked first.
                if entry.completedSetCount == 0 {
                    Button {
                        model.removeExercise(entryID: entry.id)
                    } label: {
                        Image(systemName: "minus.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    }
                    .buttonStyle(.plain)
                    .help("Remove this exercise")
                }
            }

            if let exercise, !exercise.cues.execution.isEmpty {
                // One cue, not three: this is read mid-set.
                Text(exercise.cues.execution)
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let exercise {
                Button {
                    selectedGuide = exercise
                } label: {
                    Label("Form guide", systemImage: "book.pages")
                        .font(.caption2.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, record in
                SetRow(
                    number: index + 1,
                    record: record,
                    units: model.profile.units,
                    tracksWeight: exercise?.loadStyle.tracksWeight ?? true,
                    onChange: { reps, weight, rir in
                        model.update(
                            setID: record.id, inEntry: entry.id,
                            reps: reps, weightKg: weight, rir: rir
                        )
                    },
                    onToggle: {
                        if record.isCompleted {
                            model.uncompleteSet(setID: record.id, inEntry: entry.id)
                        } else {
                            model.completeSet(setID: record.id, inEntry: entry.id)
                            let prescribed = entry.targetRestSeconds
                                ?? exercise?.defaultRestSeconds ?? 120
                            let seconds = RestAdvice.seconds(
                                prescribed: prescribed,
                                loggedRIR: record.rir,
                                targetRIR: model.todaysTargetRIR
                            )
                            startRest(
                                seconds: seconds,
                                note: seconds > prescribed
                                    ? "Longer than planned: that set was closer to failure "
                                        + "than your target."
                                    : nil
                            )
                        }
                    }
                )
            }

            Button {
                model.addSet(toEntry: entry.id)
            } label: {
                Label("Add a set", systemImage: "plus")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .card(padding: 12)
    }

    /// Available on any workout, not only hand-built ones — swapping in an extra
    /// exercise mid-session is normal, and refusing would be pointless purity.
    @ViewBuilder private var addExerciseControl: some View {
        if isPickingExercise {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Add an exercise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    Spacer()
                    Button("Done") {
                        isPickingExercise = false
                        pickerQuery = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                TextField("Search", text: $pickerQuery)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                let matches = model.addableExercises(matching: pickerQuery)
                if matches.isEmpty {
                    Text("Nothing matches, or you already have them all in this session.")
                        .font(.caption2)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                } else {
                    // Capped: this is a picker inside a card, not the catalog browser.
                    // Search narrows it, and the Exercises tab is there for browsing.
                    ForEach(matches.prefix(12), id: \.id) { exercise in
                        Button {
                            model.addExercise(exercise)
                            pickerQuery = ""
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.accent.resolve(scheme))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(exercise.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                                    Text(
                                        exercise.primaryMuscles.map(\.displayName)
                                            .joined(separator: ", ")
                                    )
                                    .font(.system(size: 9))
                                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                                }
                                Spacer()
                            }
                            .padding(.vertical, 3)
                        }
                        .buttonStyle(.plain)
                    }
                    if matches.count > 12 {
                        Text("\(matches.count - 12) more — narrow the search.")
                            .font(.caption2)
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    }
                }
            }
            .card(padding: 12)
        } else {
            Button {
                isPickingExercise = true
            } label: {
                Label("Add an exercise", systemImage: "plus")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private func startRest(seconds: Int, note: String? = nil) {
        // Counted from the real clock: a rest timer that follows `asOf` would not
        // tick, and this is the one thing on screen that must run in real time.
        restEndsAt = Date().addingTimeInterval(TimeInterval(seconds))
        restNote = note
    }

    // MARK: Finishing

    private func finishControls(_ session: WorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if isFinishing {
                HStack(spacing: 2) {
                    Text("How hard was that session?")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    InfoButton(topic: .sessionRPE)
                }
                Text(
                    "One number, 1 to 10. This is what the recovery model checks itself "
                        + "against — if it says you are fresh and you keep reporting 9s, it "
                        + "is wrong about you and retunes."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Slider(value: $reportedRPE, in: 1...10, step: 0.5)
                    Text(reportedRPE.formatted(.number.precision(.fractionLength(0...1))))
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        .frame(width: 34, alignment: .trailing)
                }

                HStack(spacing: 8) {
                    Button("Save workout") {
                        Task {
                            await model.finishWorkout(sessionRPE: reportedRPE)
                            isFinishing = false
                            restEndsAt = nil
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button("Back") { isFinishing = false }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            } else {
                HStack(spacing: 8) {
                    Button("Finish workout") { isFinishing = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(session.completedSetCount == 0)
                    if isConfirmingDiscard {
                        Button("Discard \(session.completedSetCount) logged sets") {
                            model.cancelWorkout()
                            isConfirmingDiscard = false
                            restEndsAt = nil
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(Theme.statusCritical)
                        Button("Keep") { isConfirmingDiscard = false }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else {
                        Button("Discard") { isConfirmingDiscard = true }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                if isConfirmingDiscard {
                    // Nothing has been written to disk yet, so there is nothing to
                    // recover from — which is exactly why this asks twice.
                    Text("This throws the workout away. It has not been saved, so it "
                        + "cannot be recovered.")
                        .font(.caption2)
                        .foregroundStyle(Theme.statusCritical)
                        .fixedSize(horizontal: false, vertical: true)
                } else if session.completedSetCount == 0 {
                    Text("Log at least one set before finishing.")
                        .font(.caption2)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }

                // Offered here rather than at the start: saving a routine should capture
                // what you actually did, including the set you dropped.
                if !session.entries.isEmpty, !isConfirmingDiscard {
                    Divider().overlay(Theme.gridline.resolve(scheme))
                    SaveAsTemplateControl(model: model)
                }
            }
        }
        .card(padding: 12)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No workout in progress")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text("Start one from Today, and every set you log feeds straight back into "
                + "recovery, volume, and the next prescription.")
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Start today's workout") { model.startWorkout() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(model.plan.isEmpty)

                Button("Build my own") {
                    model.startFreestyleWorkout()
                    isPickingExercise = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .card(padding: 12)
    }
}

/// One set: the target, the fields, and a single tap to log it.
struct SetRow: View {
    @Environment(\.colorScheme) private var scheme

    let number: Int
    let record: SetRecord
    let units: UnitSystem
    let tracksWeight: Bool
    let onChange: (Int?, Double?, Double?) -> Void
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("\(number)")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(width: 14, alignment: .trailing)

            stepper(
                label: "reps",
                value: "\(record.reps)",
                onDown: { onChange(max(0, record.reps - 1), nil, nil) },
                onUp: { onChange(record.reps + 1, nil, nil) }
            )

            if tracksWeight {
                let step = units == .metric ? 2.5 : Mass.kgPerPound * 5
                stepper(
                    label: units.abbreviation,
                    value: Mass.formatted(record.weightKg, in: units, includeUnit: false),
                    onDown: { onChange(nil, max(0, record.weightKg - step), nil) },
                    onUp: { onChange(nil, record.weightKg + step, nil) }
                )
            }

            stepper(
                label: "RIR",
                value: record.rir.map {
                    $0.formatted(.number.precision(.fractionLength(0...1)))
                } ?? "—",
                onDown: { onChange(nil, nil, max(0, (record.rir ?? 2) - 1)) },
                onUp: { onChange(nil, nil, min(5, (record.rir ?? 2) + 1)) }
            )

            Spacer(minLength: 4)

            Button {
                onToggle()
            } label: {
                Image(systemName: record.isCompleted
                    ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(record.isCompleted
                        ? Theme.statusGood
                        : Theme.inkMuted.resolve(scheme))
            }
            .buttonStyle(.plain)
            .help(record.isCompleted ? "Undo this set" : "Log this set")
        }
        .padding(.vertical, 3)
        .opacity(record.isCompleted ? 0.55 : 1)
    }

    private func stepper(
        label: String,
        value: String,
        onDown: @escaping () -> Void,
        onUp: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 2) {
            Button { onDown() } label: {
                Image(systemName: "minus").font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(record.isCompleted)

            VStack(spacing: 0) {
                Text(value)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(label)
                    .font(.system(size: 8))
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
            .frame(minWidth: 34)

            Button { onUp() } label: {
                Image(systemName: "plus").font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(record.isCompleted)
        }
    }
}

/// Rest countdown.
///
/// `TimelineView` rather than a `Timer`: there is no timer to start, cancel, or leak
/// when the view goes away, and the countdown is a pure function of the clock.
struct RestTimer: View {
    @Environment(\.colorScheme) private var scheme

    let endsAt: Date
    /// Why this rest is longer than prescribed, when it is.
    var note: String?
    let onDismiss: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, endsAt.timeIntervalSince(context.date))
            HStack(spacing: 10) {
                Image(systemName: remaining > 0 ? "timer" : "checkmark.circle.fill")
                    .foregroundStyle(remaining > 0
                        ? Theme.accent.resolve(scheme)
                        : Theme.statusGood)
                VStack(alignment: .leading, spacing: 1) {
                    Text(remaining > 0 ? "Rest" : "Rest done")
                        .font(.caption2)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    Text(format(remaining))
                        .font(.system(size: 20, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    if let note, remaining > 0 {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Button("Skip") { onDismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .card(padding: 12)
        }
    }

    private func format(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
