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
    /// The exercise whose stand-ins are showing, if any.
    @State private var swappingEntry: UUID?
    /// "Straight on to the next exercise" — shown instead of a rest inside a superset.
    @State private var supersetCue: String?
    @State private var showsPastWorkout = false
    /// The workout just saved, for the finish screen.
    @State private var finished: WorkoutSession?
    /// Set while a save is in flight, so a second tap cannot save it twice.
    @State private var isSaving = false
    /// The one-time tip prompt. See ``TipPrompt``.
    @State private var showsTipPrompt = false

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                if let session = model.activeSession {
                    header(session)
                    if let supersetCue {
                        supersetCueCard(supersetCue)
                    }
                    if let restEndsAt {
                        RestTimer(endsAt: restEndsAt, note: restNote) {
                            stopRest()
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
                    HistorySection(model: model, onLogPastWorkout: { showsPastWorkout = true })
                }
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Workout")
        .onAppear(perform: syncExercisePickerWithSession)
        .onChange(of: model.activeSession?.id) { _, id in
            syncExercisePickerWithSession()
            // Gone — saved, discarded, or deleted with everything else from Settings —
            // so nothing of it should be waiting when the next one starts.
            if id == nil {
                stopRest()
                isFinishing = false
                isConfirmingDiscard = false
                supersetCue = nil
            }
        }
        .sheet(item: $selectedGuide) { exercise in
            ExerciseGuideSheet(exercise: exercise)
        }
        .sheet(isPresented: $showsPastWorkout) {
            PastWorkoutSheet(model: model)
        }
        // The tip prompt, if it is due, comes after the finish screen is closed: never
        // mid-workout, and never on top of the moment itself.
        .sheet(item: $finished, onDismiss: offerTipIfDue) { session in
            WorkoutCompleteView(model: model, session: session)
        }
        .sheet(isPresented: $showsTipPrompt) {
            TipJarView(asks: true)
        }
    }

    private func offerTipIfDue() {
        guard TipPrompt.isDue(workoutCount: model.sessions.count) else { return }
        TipPrompt.markShown()
        showsTipPrompt = true
    }

    // MARK: Header

    private func header(_ session: WorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(
                model.isLoggingPastWorkout
                    ? "Logging a past workout"
                    : model.isFreestyle ? "Your own workout" : "In progress"
            )
            .font(.caption)
            .foregroundStyle(Theme.accent.resolve(scheme))
            if let minutes = model.pastWorkoutMinutes {
                let when = session.startedAt.formatted(
                    .dateTime.weekday(.wide).day().month(.wide).hour().minute()
                )
                Text("\(when) · \(minutes) min")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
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
        let session = model.activeSession
        let supersetLabel = session?.supersetLabel(for: entry.id)
        let following = session.flatMap { current in
            current.orderedEntries.drop { $0.id != entry.id }.dropFirst().first
        }
        // Linking with the next exercise means something only when it is not already
        // in this superset.
        let canLinkNext = following.map {
            $0.supersetGroup == nil || $0.supersetGroup != entry.supersetGroup
        } ?? false
        let hasWorkLeft = entry.sets.contains { !$0.isCompleted && $0.kind != .warmup }
        let numbers = HistoryFormat.setNumbers(entry.sets)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(exercise?.name ?? entry.exerciseID)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 8)
                if let supersetLabel {
                    StatusChip(
                        text: "Superset \(supersetLabel)",
                        tint: Theme.inkSecondary.resolve(scheme),
                        symbolName: "link"
                    )
                }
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
                // Only when there is something in it: an empty menu is a dead end.
                if hasWorkLeft || canLinkNext || supersetLabel != nil || entry.completedSetCount == 0 {
                    entryMenu(
                        entry,
                        isInSuperset: supersetLabel != nil,
                        canLinkNext: canLinkNext,
                        canSwap: hasWorkLeft
                    )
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

            if swappingEntry == entry.id {
                swapPicker(entry)
            }

            ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, record in
                SetRow(
                    number: numbers[index],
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
                            afterLogging(record, in: entry, exercise: exercise)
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
        // A superset's exercises share a rule down their leading edge, so the group
        // reads as one block without a box around it.
        .overlay(alignment: .leading) {
            if supersetLabel != nil {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Theme.inkMuted.resolve(scheme))
                    .frame(width: 3)
                    .padding(.vertical, 12)
            }
        }
    }

    /// Everything you can do to an exercise besides logging it.
    private func entryMenu(
        _ entry: ExerciseEntry,
        isInSuperset: Bool,
        canLinkNext: Bool,
        canSwap: Bool
    ) -> some View {
        Menu {
            if canSwap {
                Button {
                    swappingEntry = entry.id
                } label: {
                    Label("Swap exercise", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            if canLinkNext {
                Button {
                    model.linkWithNext(entryID: entry.id)
                } label: {
                    Label(
                        isInSuperset
                            ? "Add the next exercise to this superset"
                            : "Superset with the next exercise",
                        systemImage: "link"
                    )
                }
            }
            if isInSuperset {
                Button {
                    model.unlinkSuperset(entryID: entry.id)
                } label: {
                    Label("Take out of the superset", systemImage: "scissors")
                }
            }
            // Only offered while nothing here is logged — removing completed sets
            // would be silent data loss, so those must be un-ticked first.
            if entry.completedSetCount == 0 {
                Button(role: .destructive) {
                    model.removeExercise(entryID: entry.id)
                } label: {
                    Label("Remove exercise", systemImage: "minus.circle")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 14))
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(minWidth: 24, minHeight: 24)
                .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Options for this exercise")
    }

    /// Stand-ins for an exercise: the closest few, by the muscles they train.
    private func swapPicker(_ entry: ExerciseEntry) -> some View {
        let options = model.alternatives(forEntry: entry.id)
        let logged = entry.completedWorkingSets.count

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(logged > 0 ? "Swap the rest for…" : "Swap for…")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer()
                Button("Cancel") { swappingEntry = nil }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if logged > 0 {
                Text(
                    "The \(logged) set\(logged == 1 ? "" : "s") you logged stay here; the "
                        + "sets still to do move to the new exercise."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }
            if options.isEmpty {
                Text(
                    "Nothing else works the same muscles with your equipment and exclusions. "
                        + "Add any exercise instead, below."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(options) { option in
                    Button {
                        model.swapExercise(entryID: entry.id, to: option)
                        swappingEntry = nil
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.accent.resolve(scheme))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.name)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                                Text(
                                    option.primaryMuscles.map(\.displayName).joined(separator: ", ")
                                        + " · " + option.pattern.displayName
                                )
                                .font(.system(size: 9))
                                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            }
                            Spacer()
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .background(Theme.surfaceRaised.resolve(scheme))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
    }

    private func supersetCueCard(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "link")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent.resolve(scheme))
            Text(text)
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("OK") { supersetCue = nil }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .card(padding: 10)
    }

    /// After a set is ticked off: a rest, a short one after a warm-up, or — inside a
    /// superset — straight on to the next exercise, resting after the round.
    private func afterLogging(_ record: SetRecord, in entry: ExerciseEntry, exercise: Exercise?) {
        // Writing down a workout that already happened: there is nothing to time.
        guard !model.isLoggingPastWorkout else { return }

        if record.kind == .warmup {
            supersetCue = nil
            startRest(seconds: WarmUp.restSeconds, note: "A warm-up set: a short rest.", next: nextUp(after: entry))
            return
        }

        if let next = model.activeSession?.nextInSuperset(after: entry.id) {
            supersetCue = "Superset: straight on to \(exerciseName(next)). Rest after the round."
            stopRest()
            return
        }

        supersetCue = nil
        let prescribed = entry.targetRestSeconds ?? exercise?.defaultRestSeconds ?? 120
        let seconds = RestAdvice.seconds(
            prescribed: prescribed,
            loggedRIR: record.rir,
            targetRIR: model.todaysTargetRIR
        )
        startRest(
            seconds: seconds,
            note: seconds > prescribed
                ? "Longer than planned: that set was closer to failure than your target."
                : nil,
            next: nextUp(after: entry)
        )
    }

    /// The exercise the next set belongs to, for the rest alert: the first in a
    /// superset with sets to do, this one if it has more, or the next one that does.
    private func nextUp(after entry: ExerciseEntry) -> String? {
        guard let session = model.activeSession else { return nil }
        let group = session.superset(containing: entry.id)
        if let first = group.first(where: { $0.nextPendingSet != nil }) {
            return exerciseName(first)
        }
        let ordered = session.orderedEntries
        guard let index = ordered.firstIndex(where: { $0.id == entry.id }) else { return nil }
        if ordered[index].nextPendingSet != nil {
            return exerciseName(ordered[index])
        }
        return ordered[(index + 1)...].first { $0.nextPendingSet != nil }.map(exerciseName)
    }

    private func exerciseName(_ entry: ExerciseEntry) -> String {
        model.catalog.exercise(id: entry.exerciseID)?.name ?? entry.exerciseID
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

    private func startRest(seconds: Int, note: String? = nil, next: String? = nil) {
        // Counted from the real clock: a rest timer that follows `asOf` would not
        // tick, and this is the one thing on screen that must run in real time.
        let end = Date().addingTimeInterval(TimeInterval(seconds))
        restEndsAt = end
        restNote = note
        // For when the phone is in a pocket by the time it is up.
        RestAlerts.schedule(at: end, next: next)
    }

    private func stopRest() {
        restEndsAt = nil
        restNote = nil
        RestAlerts.cancel()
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
                        guard !isSaving else { return }
                        isSaving = true
                        Task {
                            let saved = await model.finishWorkout(sessionRPE: reportedRPE)
                            isSaving = false
                            isFinishing = false
                            supersetCue = nil
                            stopRest()
                            finished = saved
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isSaving)
                    Button("Back") { isFinishing = false }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            } else {
                HStack(spacing: 8) {
                    Button("Finish workout") { isFinishing = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        // Warm-ups alone are not a workout.
                        .disabled(session.completedSets.isEmpty)
                    if isConfirmingDiscard {
                        Button("Discard \(session.completedSetCount) logged sets") {
                            model.cancelWorkout()
                            isConfirmingDiscard = false
                            supersetCue = nil
                            stopRest()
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
                } else if session.completedSets.isEmpty {
                    Text("Log at least one working set before finishing.")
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
            Text(record.kind == .warmup ? "W" : "\(number)")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(width: 14, alignment: .trailing)
                .accessibilityLabel(record.kind == .warmup ? "Warm-up set" : "Set \(number)")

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
            // A tap when rest is up, for a phone lying face-up on the bench. Only on the
            // way to zero, not when a new rest starts.
            .sensoryFeedback(.success, trigger: remaining <= 0) { wasDone, isDone in
                !wasDone && isDone
            }
        }
    }

    private func format(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
