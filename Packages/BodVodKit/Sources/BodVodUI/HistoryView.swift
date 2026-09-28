import BodVodCore
import SwiftUI

// Your log, read back and corrected.
//
// Nothing downstream of the log is stored — records, recovery, volume, and the next
// plan are all recomputed from it — so correcting a set here corrects everything that
// came from it. That is also why editing works on a draft and saves once: a half-made
// change never reaches the store, and Cancel leaves nothing behind.

/// The last few workouts, and the way into the rest. Shown where a workout starts,
/// so what you did last time is a glance away from what you do next.
struct HistorySection: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    var limit = 5
    /// Offered as "Log a past workout" when set.
    var onLogPastWorkout: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(
                title: "History",
                subtitle: model.sessions.isEmpty ? nil : "Open a workout to see it or correct it",
                info: .history
            )

            if model.sessions.isEmpty {
                Text(
                    "Nothing logged yet. Finished workouts appear here, and any set in them "
                        + "can be corrected later."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(model.history.prefix(limit))) { session in
                        NavigationLink {
                            SessionDetailView(model: model, sessionID: session.id)
                        } label: {
                            SessionRow(session: session, units: model.profile.units)
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(Theme.gridline.resolve(scheme))
                    }
                }

                if model.sessions.count > limit {
                    NavigationLink {
                        HistoryListView(model: model)
                    } label: {
                        Label("All \(model.sessions.count) workouts", systemImage: "list.bullet")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            // For the session you did without your phone.
            if let onLogPastWorkout {
                Button {
                    onLogPastWorkout()
                } label: {
                    Label("Log a past workout", systemImage: "calendar.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .card(padding: 12)
    }
}

/// Every workout, a month at a time.
struct HistoryListView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.gutter) {
                if model.sessions.isEmpty {
                    Text("Nothing logged yet.")
                        .font(.callout)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .padding(.vertical, 24)
                }
                ForEach(WorkoutHistory.months(model.sessions)) { month in
                    monthSection(month)
                }
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("History")
    }

    private func monthSection(_ month: HistoryMonth) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(month.start, format: .dateTime.month(.wide).year())
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 8)
                Text(
                    HistoryFormat.count(month.sessions.count, "workout") + " · "
                        + HistoryFormat.count(month.setCount, "set")
                )
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
            VStack(spacing: 0) {
                ForEach(month.sessions) { session in
                    NavigationLink {
                        SessionDetailView(model: model, sessionID: session.id)
                    } label: {
                        SessionRow(session: session, units: model.profile.units)
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(Theme.gridline.resolve(scheme))
                }
            }
            .card(padding: 12)
        }
    }
}

/// One workout in a list: what it was, when, and how much.
struct SessionRow: View {
    @Environment(\.colorScheme) private var scheme
    let session: WorkoutSession
    let units: UnitSystem

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(HistoryFormat.title(session))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    .lineLimit(1)
                Text(
                    session.startedAt,
                    format: .dateTime.weekday(.abbreviated).day().month(.abbreviated)
                        .hour().minute()
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                Text(HistoryFormat.summary(session, units: units))
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
            Spacer(minLength: 8)
            if let rpe = session.sessionRPE {
                Text("RPE " + HistoryFormat.decimal(rpe))
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

/// One logged workout: read it, correct it, reuse it, or delete it.
struct SessionDetailView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: AppModel
    let sessionID: UUID

    /// The copy being edited, or `nil` while reading. Changes land here and reach the
    /// store only on Save.
    @State private var draft: WorkoutSession?
    @State private var isSaving = false
    /// Deleting is armed by the first tap and committed by the second, like
    /// discarding a workout in progress.
    @State private var isConfirmingDelete = false
    @State private var failed = false
    @State private var showsShare = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                if let draft {
                    editor(draft)
                } else if let session = model.session(id: sessionID) {
                    reader(session)
                } else {
                    // Shown after a delete rather than popping straight back: the list
                    // behind may already have closed this screen on its own, and a
                    // second dismiss would close the list too.
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Workout deleted", systemImage: "trash")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        Text(
                            "Records, recovery, and weekly volume no longer count it."
                        )
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        Button("Back") { dismiss() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .card(padding: 12)
                }
            }
            .padding(Theme.gutter)
        }
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .background(Theme.plane.resolve(scheme))
        .navigationTitle(draft == nil ? "Workout" : "Edit workout")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        // While editing, leaving has to be a decision — Save or Cancel — rather than a
        // swipe that quietly drops the changes.
        .navigationBarBackButtonHidden(draft != nil)
        #endif
        .sheet(isPresented: $showsShare) {
            if let session = model.session(id: sessionID) {
                ShareWorkoutSheet(model: model, session: session)
            }
        }
    }

    // MARK: Reading

    @ViewBuilder private func reader(_ session: WorkoutSession) -> some View {
        header(session)

        let earned = model.records(fromSession: session.id)
        if !earned.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SectionHeader(
                    title: "Records from this workout",
                    subtitle: "Bests set here that still stand",
                    info: .records
                )
                ForEach(earned, id: \.slotID) { record in
                    RecordRow(
                        record: record,
                        exerciseName: model.exerciseName(for: record),
                        units: model.profile.units
                    )
                }
            }
            .card(padding: 12)
        }

        ForEach(session.orderedEntries) { entry in
            entryCard(entry)
        }

        actions(session)
    }

    private func header(_ session: WorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(
                session.startedAt,
                format: .dateTime.weekday(.wide).day().month(.wide).year().hour().minute()
            )
            .font(.caption)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            Text(HistoryFormat.title(session))
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            Text(HistoryFormat.summary(session, units: model.profile.units))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            HStack(spacing: 10) {
                if let duration = session.duration, duration > 0 {
                    Label(HistoryFormat.duration(duration), systemImage: "clock")
                }
                if let rpe = session.sessionRPE {
                    Label("RPE " + HistoryFormat.decimal(rpe), systemImage: "slider.horizontal.3")
                } else {
                    Label("Not rated", systemImage: "slider.horizontal.3")
                }
            }
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            if let notes = session.notes, !notes.isEmpty {
                Text(notes)
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }

    private func entryCard(_ entry: ExerciseEntry) -> some View {
        let exercise = model.catalog.exercise(id: entry.exerciseID)
        let tracksWeight = exercise?.loadStyle.tracksWeight ?? true

        return VStack(alignment: .leading, spacing: 6) {
            Text(exercise?.name ?? entry.exerciseID)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            let numbers = HistoryFormat.setNumbers(entry.sets)
            ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, record in
                setLine(number: numbers[index], record: record, tracksWeight: tracksWeight)
            }
        }
        .card(padding: 12)
    }

    private func setLine(number: Int, record: SetRecord, tracksWeight: Bool) -> some View {
        HStack(spacing: 8) {
            Text(record.kind == .warmup ? "W" : "\(number)")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(width: 16, alignment: .trailing)
            Text(HistoryFormat.load(record, tracksWeight: tracksWeight, units: model.profile.units))
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Spacer(minLength: 8)
            if let rir = record.rir {
                Text(HistoryFormat.decimal(rir) + " RIR")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
            if record.kind != .working {
                Text(record.kind.displayName)
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
            if !record.isCompleted {
                Text("not done")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
        }
        .opacity(record.isCompleted ? 1 : 0.55)
    }

    private func actions(_ session: WorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    isConfirmingDelete = false
                    draft = session
                } label: {
                    Label("Edit workout", systemImage: "pencil")
                        .font(.caption)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                if isConfirmingDelete {
                    Button("Delete for good") {
                        Task { await delete() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.statusCritical)
                    Button("Keep") { isConfirmingDelete = false }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Button("Delete") { isConfirmingDelete = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            if isConfirmingDelete {
                Text(
                    "This removes the workout and everything it counts toward — records, "
                        + "recovery, and weekly volume. It cannot be undone, except from a "
                        + "backup that has it."
                )
                .font(.caption2)
                .foregroundStyle(Theme.statusCritical)
                .fixedSize(horizontal: false, vertical: true)
            }

            if failed, let error = model.storeError {
                NoticeBanner(text: "Save failed: \(error)", symbolName: "exclamationmark.triangle")
            }

            Button {
                showsShare = true
            } label: {
                Label("Share as a picture", systemImage: "square.and.arrow.up")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Divider().overlay(Theme.gridline.resolve(scheme))
            // Repeating a good session is a routine away.
            SaveAsTemplateControl(model: model, session: session)
        }
        .card(padding: 12)
    }

    private func delete() async {
        failed = false
        if await model.deleteSession(id: sessionID) {
            isConfirmingDelete = false
        } else {
            failed = true
        }
    }

    // MARK: Editing

    @ViewBuilder private func editor(_ draft: WorkoutSession) -> some View {
        detailsEditor(draft)

        ForEach(draft.orderedEntries) { entry in
            entryEditor(entry)
        }

        if draft.entries.isEmpty {
            Text("Every exercise has been removed.")
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }

        editorActions(draft)
    }

    private func detailsEditor(_ draft: WorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Name")
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            TextField("Workout", text: Binding(
                get: { self.draft?.title ?? "" },
                set: { self.draft?.title = $0 }
            ))
            .textFieldStyle(.roundedBorder)
            .font(.caption)

            HStack(spacing: 2) {
                Text("How hard it felt")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                InfoButton(topic: .sessionRPE)
            }
            if let rpe = draft.sessionRPE {
                HStack {
                    Slider(
                        value: Binding(
                            get: { self.draft?.sessionRPE ?? rpe },
                            set: { self.draft?.setSessionRPE($0) }
                        ),
                        in: WorkoutSession.sessionRPERange,
                        step: 0.5
                    )
                    Text(HistoryFormat.decimal(rpe))
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        .frame(width: 34, alignment: .trailing)
                }
                Button("Remove the rating") { self.draft?.setSessionRPE(nil) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                Button("Rate it") { self.draft?.setSessionRPE(7) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Text("Notes")
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            TextField("How it went", text: Binding(
                get: { self.draft?.notes ?? "" },
                set: { self.draft?.notes = $0.isEmpty ? nil : $0 }
            ), axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .font(.caption)
            .lineLimit(1...4)
        }
        .card(padding: 12)
    }

    private func entryEditor(_ entry: ExerciseEntry) -> some View {
        let exercise = model.catalog.exercise(id: entry.exerciseID)
        let tracksWeight = exercise?.loadStyle.tracksWeight ?? true

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(exercise?.name ?? entry.exerciseID)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 8)
                Button {
                    _ = self.draft?.removeEntry(id: entry.id)
                } label: {
                    Label("Remove", systemImage: "trash")
                        .font(.caption2)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Remove this exercise from the workout")
            }

            let numbers = HistoryFormat.setNumbers(entry.sets)
            ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, record in
                SetEditorRow(
                    number: numbers[index],
                    record: record,
                    units: model.profile.units,
                    tracksWeight: tracksWeight,
                    onReps: { reps in
                        _ = self.draft?.updateSet(id: record.id, inEntry: entry.id, reps: reps)
                    },
                    onWeight: { kg in
                        _ = self.draft?.updateSet(id: record.id, inEntry: entry.id, weightKg: kg)
                    },
                    onRIR: { rir in
                        _ = self.draft?.setRIR(rir, forSet: record.id, inEntry: entry.id)
                    },
                    onDelete: {
                        _ = self.draft?.removeSet(id: record.id, inEntry: entry.id)
                    }
                )
            }
        }
        .card(padding: 12)
    }

    private func editorActions(_ draft: WorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if draft.completedSets.isEmpty {
                // The same rule as finishing a workout: without a working set, a session
                // is not history.
                Text("No working set is left, so saving deletes this workout.")
                    .font(.caption2)
                    .foregroundStyle(Theme.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(
                    "Records, recovery, and weekly volume are worked out again from the "
                        + "corrected workout as soon as it is saved."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }

            if failed, let error = model.storeError {
                NoticeBanner(text: "Save failed: \(error)", symbolName: "exclamationmark.triangle")
            }

            HStack(spacing: 8) {
                Button(draft.completedSets.isEmpty ? "Save and delete" : "Save changes") {
                    Task { await save(draft) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(draft.completedSets.isEmpty ? Theme.statusCritical : Theme.accent.resolve(scheme))
                .disabled(isSaving)

                Button("Cancel") {
                    failed = false
                    self.draft = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isSaving)
            }
        }
        .card(padding: 12)
    }

    private func save(_ edited: WorkoutSession) async {
        isSaving = true
        failed = false
        let saved = await model.saveEdits(to: edited)
        isSaving = false
        guard saved else {
            failed = true
            return
        }
        // Saving an emptied workout deleted it; the screen then says so.
        draft = nil
    }
}

/// One logged set, corrected by typing — a mis-logged 100 kg that should have been
/// 10 is one edit, not thirty-six taps of a stepper.
struct SetEditorRow: View {
    @Environment(\.colorScheme) private var scheme

    let number: Int
    let record: SetRecord
    let units: UnitSystem
    let tracksWeight: Bool
    let onReps: (Int) -> Void
    /// Always kilograms: the field converts from the units it shows.
    let onWeight: (Double) -> Void
    /// `nil` clears it.
    let onRIR: (Double?) -> Void
    let onDelete: () -> Void

    /// Outside these a value is a typo, not a set. Zero reps is refused too: a set that
    /// never happened is removed, not kept as a completed set of nothing.
    private static let minimumReps = 1
    private static let maximumReps = 999
    private static let maximumWeightKg = 1000.0

    var body: some View {
        HStack(spacing: 8) {
            Text(record.kind == .warmup ? "W" : "\(number)")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(width: 16, alignment: .trailing)

            NumberField(label: "reps", text: "\(record.reps)", allowsDecimal: false) { text in
                guard let reps = NumberEntry.whole(text),
                      (Self.minimumReps...Self.maximumReps).contains(reps)
                else { return false }
                onReps(reps)
                return true
            }

            if tracksWeight {
                NumberField(
                    label: units.abbreviation,
                    text: Mass.formatted(record.weightKg, in: units, includeUnit: false)
                ) { text in
                    guard let value = NumberEntry.decimal(text) else { return false }
                    let kg = Mass.canonical(value, from: units)
                    guard kg <= Self.maximumWeightKg else { return false }
                    onWeight(kg)
                    return true
                }
            }

            NumberField(
                label: "RIR",
                text: record.rir.map(HistoryFormat.decimal) ?? "",
                placeholder: "—"
            ) { text in
                // Empty is a real answer here: "not recorded".
                if text.trimmingCharacters(in: .whitespaces).isEmpty {
                    onRIR(nil)
                    return true
                }
                guard let value = NumberEntry.decimal(text),
                      SetRecord.rirRange.contains(value)
                else { return false }
                onRIR(value)
                return true
            }

            Spacer(minLength: 4)

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .frame(minWidth: 28, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove this set")
            .accessibilityLabel(record.kind == .warmup ? "Remove warm-up set" : "Remove set \(number)")
        }
        .padding(.vertical, 2)
    }
}

/// A small text field for one number, checked as it is typed.
///
/// Text rather than a formatted-value binding: a formatted field only commits when
/// editing ends, and whether that lands before or after a tap on Save is not
/// something to depend on. Every keystroke goes to `accept`, which applies the number
/// or refuses it; a refused entry shows in red and snaps back to the last good value
/// when the field is left.
struct NumberField: View {
    @Environment(\.colorScheme) private var scheme

    let label: String
    let placeholder: String
    let allowsDecimal: Bool
    let width: CGFloat
    /// Applies the text if it is a valid number, and says whether it was.
    let accept: (String) -> Bool

    /// The value as the model has it. Followed while the field is not being edited,
    /// so an import or a reset elsewhere shows up here too.
    private let source: String

    @State private var text: String
    @State private var lastAccepted: String
    @State private var isValid = true
    @FocusState private var isFocused: Bool

    init(
        label: String,
        text: String,
        placeholder: String = "",
        allowsDecimal: Bool = true,
        width: CGFloat = 56,
        accept: @escaping (String) -> Bool
    ) {
        self.label = label
        self.placeholder = placeholder
        self.allowsDecimal = allowsDecimal
        self.width = width
        self.accept = accept
        source = text
        _text = State(initialValue: text)
        _lastAccepted = State(initialValue: text)
    }

    var body: some View {
        VStack(spacing: 1) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(isValid ? Theme.inkPrimary.resolve(scheme) : Theme.statusCritical)
                .frame(width: width)
                .focused($isFocused)
                #if os(iOS)
                .keyboardType(allowsDecimal ? .decimalPad : .numberPad)
                #endif
                .onChange(of: text) { _, newValue in
                    isValid = accept(newValue)
                    if isValid { lastAccepted = newValue }
                }
                .onChange(of: isFocused) { _, focused in
                    if !focused, !isValid {
                        text = lastAccepted
                    }
                }
                .onChange(of: source) { _, value in
                    // While typing, the model echoes each keystroke back in its own
                    // formatting; overwriting then would eat a half-typed "80.".
                    guard !isFocused, value != text else { return }
                    text = value
                    lastAccepted = value
                }
            Text(label)
                .font(.system(size: 8))
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
    }
}

/// Wording shared by the history screens.
enum HistoryFormat {
    static func title(_ session: WorkoutSession) -> String {
        let trimmed = session.title.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "Workout" : trimmed
    }

    /// "5 exercises · 18 sets · 4320 kg". Working sets: warm-ups count for nothing,
    /// here as everywhere else.
    static func summary(_ session: WorkoutSession, units: UnitSystem) -> String {
        count(session.entries.count, "exercise") + " · "
            + count(session.completedSets.count, "set") + " · "
            + Mass.formatted(session.totalVolumeLoadKg, in: units)
    }

    /// Each set's number as shown. Warm-ups are marked W and not counted, so working
    /// sets number from 1 whether or not warm-ups came first — on the workout screen
    /// and in history alike.
    static func setNumbers(_ sets: [SetRecord]) -> [Int] {
        var working = 0
        return sets.map { set -> Int in
            if set.kind != .warmup {
                working += 1
            }
            return max(working, 1)
        }
    }

    static func count(_ value: Int, _ noun: String) -> String {
        "\(value) \(noun)\(value == 1 ? "" : "s")"
    }

    /// "8 × 60 kg", or "8 reps" for a lift without a weight.
    static func load(_ record: SetRecord, tracksWeight: Bool, units: UnitSystem) -> String {
        tracksWeight
            ? "\(record.reps) × " + Mass.formatted(record.weightKg, in: units)
            : count(record.reps, "rep")
    }

    /// Whole numbers without a decimal, halves with one: "7", "7.5".
    static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    /// "55 min", "1 h 5 min".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        guard minutes >= 60 else { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }
}
