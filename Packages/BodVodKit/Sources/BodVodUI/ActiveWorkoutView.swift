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
    @State private var isFinishing = false
    /// Discard is armed by the first tap and committed by the second.
    @State private var isConfirmingDiscard = false
    @State private var reportedRPE: Double = 7

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                if let session = model.activeSession {
                    header(session)
                    if let restEndsAt {
                        RestTimer(endsAt: restEndsAt) { self.restEndsAt = nil }
                    }
                    ForEach(session.orderedEntries) { entry in
                        entryCard(entry)
                    }
                    finishControls(session)
                } else {
                    empty
                }
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Workout")
    }

    // MARK: Header

    private func header(_ session: WorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("In progress")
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
            }

            if let exercise, !exercise.cues.execution.isEmpty {
                // One cue, not three: this is read mid-set.
                Text(exercise.cues.execution)
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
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
                            startRest(seconds: entry.targetRestSeconds
                                ?? exercise?.defaultRestSeconds ?? 120)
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

    private func startRest(seconds: Int) {
        // Counted from the real clock: a rest timer that follows `asOf` would not
        // tick, and this is the one thing on screen that must run in real time.
        restEndsAt = Date().addingTimeInterval(TimeInterval(seconds))
    }

    // MARK: Finishing

    private func finishControls(_ session: WorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if isFinishing {
                Text("How hard was that session?")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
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
            Button("Start today's workout") { model.startWorkout() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.plan.isEmpty)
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
