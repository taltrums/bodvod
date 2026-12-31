import BodVodCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Logging a workout, set by set.
///
/// This is the screen that gets used with a barbell waiting and one hand free, so
/// the target sits in front of you and logging a set is a single tap. Editing reps,
/// load, or RIR is available but never required — friction here is what stops people
/// logging at all, and an unlogged set is worth nothing to the engine.
public struct ActiveWorkoutView: View {
    @Environment(\.colorScheme) private var scheme
    #if os(iOS)
    @Environment(WorkoutAudio.self) private var workoutAudio: WorkoutAudio?
    @Environment(VoiceLogger.self) private var voiceLogger: VoiceLogger?
    #endif
    @Bindable var model: AppModel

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
    /// The gear ticked as "I don't have" while picking a stand-in.
    @State private var missingPick: Set<Equipment> = []
    /// How many stand-ins are showing; "Show more" adds to it.
    @State private var swapLimit = 3
    /// "Straight on to the next exercise" — shown instead of a rest inside a superset.
    @State private var supersetCue: String?
    @State private var showsPastWorkout = false
    /// The workout just saved, for the finish screen.
    @State private var finished: WorkoutSession?
    /// Set while a save is in flight, so a second tap cannot save it twice.
    @State private var isSaving = false
    /// The one-time tip prompt. See ``TipPrompt``.
    @State private var showsTipPrompt = false
    /// The exercise whose note is being written, if any, and the text so far.
    @State private var notingExercise: Exercise?
    @State private var noteDraft = ""
    /// What the rest alert names as next, kept for when the rest is lengthened.
    @State private var restNext: String?

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gutter) {
                    DraftPersistenceNotice(model: model)
                    if model.garminUnits != nil {
                        GarminWorkoutControls(model: model)
                    } else if let session = model.activeSession {
                        // Record detection scans the saved history. Resolve it once per
                        // body update and share it with the header and exercise rows.
                        let activeRecords = model.activeRecords
                        let recordExerciseIDs = Set(activeRecords.map(\.exerciseID))
                        let orderedEntries = session.orderedEntries
                        header(session, activeRecords: activeRecords)
                        if model.garmin.watch != nil, !model.isLoggingPastWorkout,
                           session.completedSetCount == 0, !session.entries.isEmpty {
                            GarminWorkoutControls(model: model)
                        }
                        if let supersetCue {
                            supersetCueCard(supersetCue)
                        }
                        if let leftAt = model.leftAt {
                            stillGoingCard(session, leftAt: leftAt)
                        }
                        // A rest from before rests belonged to an exercise has no card to
                        // sit in, so it stays up here.
                        if let rest = model.activeRest, rest.entryID == nil {
                            restTimer(rest)
                        }
                        ForEach(Array(orderedEntries.enumerated()), id: \.element.id) { index, entry in
                            entryCard(
                                entry,
                                session: session,
                                following: index + 1 < orderedEntries.count
                                    ? orderedEntries[index + 1]
                                    : nil,
                                hasActiveRecord: recordExerciseIDs.contains(entry.exerciseID)
                            )
                            .id(entry.id)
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
                .disabled(isSaving)
            }
            #if DEBUG && targetEnvironment(simulator)
            .onChange(of: model.activeSession?.id, initial: true) { _, _ in
                guard ScreenshotLaunch.isEnabled, ScreenshotLaunch.screen == .workout,
                      let entry = model.activeSession?.orderedEntries.first else { return }
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo(entry.id, anchor: .top)
                }
            }
            #endif
        }
        .scrollDismissesKeyboard(.interactively)
        // The number pad has no return key, so a typed weight needs a way out.
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
                    )
                }
            }
        }
        #endif
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Workout")
        .onAppear(perform: syncExercisePickerWithSession)
        .onChange(of: model.garmin.completed, initial: true) { _, saved in
            if let saved {
                finished = saved
                model.garmin.completed = nil
            }
        }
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
        #if os(iOS)
        // A set logged with Siri gets the same rest as one logged here.
        .onChange(of: SpokenSetInbox.shared.latest) { _, logged in
            if let logged { afterVoiceLogging(logged) }
        }
        #endif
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
        .alert(
            notingExercise?.name ?? "Note",
            isPresented: Binding(
                get: { notingExercise != nil },
                set: { if !$0 { notingExercise = nil } }
            )
        ) {
            TextField("Seat height, grip, a cue that helps", text: $noteDraft)
            Button("Save") {
                if let id = notingExercise?.id {
                    model.setNote(noteDraft, for: id)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Shown on this exercise in every workout. Leave it empty to remove it.")
        }
    }

    private func offerTipIfDue() {
        guard TipPrompt.isDue(workoutCount: model.sessions.count) else { return }
        TipPrompt.markShown()
        showsTipPrompt = true
    }

    // MARK: Header

    private func header(
        _ session: WorkoutSession,
        activeRecords: [PersonalRecord]
    ) -> some View {
        let total = totalSets(session)
        return VStack(alignment: .leading, spacing: Theme.gutter) {
            VStack(alignment: .leading, spacing: 12) {
                if let minutes = model.pastWorkoutMinutes {
                    let when = session.startedAt.formatted(
                        .dateTime.weekday(.wide).day().month(.wide).hour().minute()
                    )
                    Text("\(when) · \(minutes) min")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(session.completedSetCount)")
                        .scaledFont(Theme.displaySize, weight: .bold, design: .rounded)
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        .contentTransition(.numericText())
                        .animation(.snappy, value: session.completedSetCount)
                    Text("of \(total) sets")
                        .scaledFont(18, weight: .semibold, design: .rounded)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    Spacer(minLength: 8)
                    Text(Mass.formatted(session.totalVolumeLoadKg, in: model.profile.units))
                        .font(Theme.body.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .accessibilityLabel(
                            "Volume so far "
                                + Mass.formatted(session.totalVolumeLoadKg, in: model.profile.units)
                        )
                }
                QuestProgressBar(
                    fraction: total > 0 ? Double(session.completedSetCount) / Double(total) : 0
                )
                // RIR is the column people ask about, so it gets its explanation up here
                // rather than an ⓘ on every set row.
                HStack(spacing: 2) {
                    Text("Log reps, weight, and RIR — reps you had left")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    InfoButton(topic: .rir)
                }
                #if os(iOS)
                if let workoutAudio, workoutAudio.isEnabled, !model.isLoggingPastWorkout,
                   let prompt = model.nextSetAudioPrompt() {
                    Button {
                        workoutAudio.speak(prompt)
                    } label: {
                        Label("Hear next set", systemImage: "speaker.wave.2")
                    }
                    .buttonStyle(.secondary)
                    .disabled(workoutAudio.outputName == nil)
                }
                // Always shown in a workout: the first tap asks for the microphone
                // and speech recognition, so there is nothing to turn on first.
                if let voiceLogger {
                    VoiceLogControl(
                        model: model,
                        voice: voiceLogger,
                        onLogged: afterVoiceLogging,
                        onUndo: undoVoiceLogging
                    )
                }
                #endif
            }
            .systemPanel(
                model.isLoggingPastWorkout
                    ? "Logging a past workout"
                    : model.isFreestyle ? "Your own quest" : "Quest in progress",
                symbolName: model.isLoggingPastWorkout ? "clock.arrow.circlepath" : "bolt.fill"
            )

            // Records are detected live, not at the end: a PR only feels like one
            // in the moment the set goes down.
            if !activeRecords.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        activeRecords.count == 1
                            ? "1 new record"
                            : "\(activeRecords.count) new records"
                    )
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    ForEach(activeRecords, id: \.slotID) { record in
                        RecordRow(
                            record: record,
                            exerciseName: model.exerciseName(for: record),
                            units: model.profile.units,
                            isNew: true
                        )
                    }
                }
                .systemPanel("Level up", symbolName: "arrow.up.circle.fill")
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }

            if let error = model.storeError {
                NoticeBanner(text: "Save failed: \(error)", symbolName: "exclamationmark.triangle")
            }
        }
        // A record lands with a tap you can feel, the moment the set goes down.
        .sensoryFeedback(.success, trigger: activeRecords.count) { old, new in
            new > old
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

    private func entryCard(
        _ entry: ExerciseEntry,
        session: WorkoutSession,
        following: ExerciseEntry?,
        hasActiveRecord: Bool
    ) -> some View {
        let exercise = model.catalog.exercise(id: entry.exerciseID)
        let canLogSets = exercise?.supportsRepLogging != false
        let supersetLabel = session.supersetLabel(for: entry.id)
        // Linking with the next exercise means something only when it is not already
        // in this superset.
        let canLinkNext = following.map {
            $0.supersetGroup == nil || $0.supersetGroup != entry.supersetGroup
        } ?? false
        let hasWorkLeft = entry.sets.contains { !$0.isCompleted && $0.kind != .warmup }
        let numbers = HistoryFormat.setNumbers(entry.sets)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text(exercise?.name ?? entry.exerciseID)
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 8)
                if let supersetLabel {
                    StatusChip(
                        text: "Superset \(supersetLabel)",
                        tint: Theme.inkSecondary.resolve(scheme),
                        symbolName: "link"
                    )
                }
                if hasActiveRecord {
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
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let note = model.profile.exerciseNotes[entry.exerciseID] {
                Label(note, systemImage: "note.text")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Your note: \(note)")
            }

            if let exercise {
                HStack(spacing: 16) {
                    Button {
                        selectedGuide = exercise
                    } label: {
                        Label("Form guide", systemImage: "book.pages")
                            .font(Theme.caption.weight(.semibold))
                    }
                    Button {
                        noteDraft = model.profile.exerciseNotes[exercise.id] ?? ""
                        notingExercise = exercise
                    } label: {
                        Label("Note", systemImage: "square.and.pencil")
                            .font(Theme.caption.weight(.semibold))
                    }
                    // Right where the exercise is, not in the menu: finding the bench
                    // taken is the commonest reason to swap. Offered again after every
                    // swap, so you can keep going until something fits.
                    if hasWorkLeft, !exercise.gear.isEmpty, swappingEntry != entry.id {
                        Button {
                            openSwap(entry, exercise: exercise, missingThis: true)
                        } label: {
                            Label("Don't have the equipment?", systemImage: "arrow.triangle.2.circlepath")
                                .font(Theme.caption.weight(.semibold))
                        }
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accentInk.resolve(scheme))
            }

            if let exercise {
                ExerciseAnatomyDisclosure(
                    exercise: exercise,
                    initiallyExpanded: session.orderedEntries.first(where: { !$0.isFinished })?.id == entry.id
                )
                .id(entry.exerciseID)
            }

            if swappingEntry == entry.id {
                swapPicker(entry)
            }

            if !canLogSets, hasWorkLeft {
                Text("This movement needs time or distance logging. Swap it to finish the remaining sets.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            // What you did last time, right above the sets, so you can see the numbers
            // you are trying to match or beat without leaving the workout.
            if let last = model.lastTime(of: entry.exerciseID) {
                let summary = last.setsSummary(
                    tracksWeight: exercise?.loadStyle.tracksWeight ?? true,
                    units: model.profile.units
                )
                let when = last.date.formatted(.dateTime.day().month(.abbreviated))
                Label("Last time, \(when): \(summary)", systemImage: "clock.arrow.circlepath")
                    .font(Theme.caption)
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            let visibleSets = entry.sets.enumerated().filter { canLogSets || $0.element.isCompleted }
            ForEach(visibleSets, id: \.element.id) { index, record in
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

            // The rest after a set sits under this exercise's sets, beside the next one
            // to do, rather than at the top of a screen that has scrolled away. The
            // rest lives in the model, so a workout brought back after iOS quit the
            // app picks up a rest still running.
            if let rest = model.activeRest, rest.entryID == entry.id {
                restTimer(rest)
            }

            // How to load the bar for the next set to do, so there is no maths
            // between sets.
            if canLogSets, let exercise,
               let next = entry.sets.first(where: { !$0.isCompleted }),
               let loading = PlateMath.loadingSummary(
                   for: next.weightKg, style: exercise.loadStyle,
                   equipment: model.profile.equipment, units: model.profile.units
               )
            {
                Label(loading, systemImage: "circle.circle")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .accessibilityLabel("Plates for the next set. \(loading)")
            }

            if canLogSets {
                Button {
                    model.addSet(toEntry: entry.id)
                } label: {
                    Label("Add a set", systemImage: "plus")
                }
                .buttonStyle(.secondaryFullWidth)
            }
        }
        .card()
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
                    openSwap(entry, exercise: model.catalog.exercise(id: entry.exerciseID), missingThis: false)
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
            Image(systemName: "ellipsis")
                .scaledFont(15, weight: .semibold)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(minWidth: 32, minHeight: 32)
                .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Options for this exercise")
    }

    /// Show the stand-ins for an exercise. From "Don't have the equipment?" its gear
    /// starts ticked as missing; gear already marked missing in this workout stays so.
    private func openSwap(_ entry: ExerciseEntry, exercise: Exercise?, missingThis: Bool) {
        var pick = model.missingGear
        if missingThis, let exercise { pick.formUnion(exercise.gear) }
        missingPick = pick
        swapLimit = 3
        swappingEntry = entry.id
    }

    /// Stand-ins for an exercise: the closest few, by the muscles they train, leaving
    /// out whatever gear is ticked as missing.
    private func swapPicker(_ entry: ExerciseEntry) -> some View {
        let options = model.alternatives(forEntry: entry.id, missing: missingPick, limit: swapLimit)
        let logged = entry.completedWorkingSets.count
        let gear = (model.catalog.exercise(id: entry.exerciseID)?.gear ?? [])
            .union(model.missingGear).union(missingPick)
            .sorted { $0.displayName < $1.displayName }

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(logged > 0 ? "Swap the rest for…" : "Swap for…")
                    .scaledFont(12, weight: .semibold)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer()
                Button("Cancel") { swappingEntry = nil }
                    .buttonStyle(.secondary)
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
            if !gear.isEmpty {
                gearToggles(gear)
            }
            if options.isEmpty {
                Text(
                    "Nothing else works the same muscles with the equipment you have. "
                        + "Add any exercise instead, below."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(options) { option in
                    Button {
                        model.swapExercise(entryID: entry.id, to: option, missing: missingPick)
                        swappingEntry = nil
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .scaledFont(11)
                                .foregroundStyle(Theme.accentInk.resolve(scheme))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.name)
                                    .scaledFont(12, weight: .medium)
                                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                                Text(
                                    option.primaryMuscles.map(\.displayName).joined(separator: ", ")
                                        + " · " + option.pattern.displayName
                                )
                                .scaledFont(9)
                                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            }
                            Spacer()
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                // A full page suggests there are more.
                if options.count == swapLimit {
                    Button("Show more") { swapLimit += 3 }
                        .scaledFont(12, weight: .semibold)
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accentInk.resolve(scheme))
                }
            }
        }
        .padding(10)
        .background(Theme.surfaceRaised.resolve(scheme))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
    }

    /// "I don't have:" and a chip per piece of gear, ticked when it is missing.
    /// Remembered for the rest of this workout once you swap.
    private func gearToggles(_ gear: [Equipment]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("I don't have:")
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(gear, id: \.self) { item in
                        let isMissing = missingPick.contains(item)
                        Button {
                            if isMissing {
                                missingPick.remove(item)
                            } else {
                                missingPick.insert(item)
                            }
                            swapLimit = 3
                        } label: {
                            HStack(spacing: 4) {
                                if isMissing {
                                    Image(systemName: "xmark")
                                        .scaledFont(9, weight: .bold)
                                }
                                Text(item.displayName)
                                    .scaledFont(12, weight: .medium)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(
                                isMissing
                                    ? Theme.accentInk.resolve(scheme)
                                    : Theme.inkSecondary.resolve(scheme)
                            )
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                (isMissing ? Theme.accent.resolve(scheme) : Theme.inkMuted.resolve(scheme))
                                    .opacity(0.14),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isMissing ? .isSelected : [])
                        .accessibilityHint("Double-tap to switch whether you have it")
                    }
                }
            }
        }
    }

    private func supersetCueCard(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "link")
                .scaledFont(12, weight: .semibold)
                .foregroundStyle(Theme.accentInk.resolve(scheme))
            Text(text)
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("OK") { supersetCue = nil }
                .buttonStyle(.secondary)
        }
        .card()
    }

    /// After a set is ticked off: a rest, a short one after a warm-up, or — inside a
    /// superset — straight on to the next exercise, resting after the round.
    private func afterLogging(_ record: SetRecord, in entry: ExerciseEntry, exercise: Exercise?) {
        // Writing down a workout that already happened: there is nothing to time.
        guard !model.isLoggingPastWorkout else { return }

        if record.kind == .warmup {
            supersetCue = nil
            startRest(
                after: entry.id, seconds: WarmUp.restSeconds,
                note: "A warm-up set: a short rest.", next: nextUp(after: entry)
            )
            return
        }

        if let next = model.activeSession?.nextInSuperset(after: entry.id) {
            supersetCue = "Superset: straight on to \(exerciseName(next)). Rest after the round."
            stopRest()
            #if os(iOS)
            if let prompt = model.nextSetAudioPrompt(after: entry.id) {
                workoutAudio?.speak(prompt)
            }
            #endif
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
            after: entry.id,
            seconds: seconds,
            note: seconds > prescribed
                ? "Longer than planned: that set was closer to failure than your target."
                : nil,
            next: nextUp(after: entry)
        )
    }

    #if os(iOS)
    /// A set said out loud gets the same rest as a tapped one.
    private func afterVoiceLogging(_ logged: VoiceLoggedSet) {
        guard let entry = model.activeSession?.entries.first(where: { $0.id == logged.entryID }),
              let record = entry.sets.first(where: { $0.id == logged.setID })
        else { return }
        afterLogging(record, in: entry, exercise: model.catalog.exercise(id: entry.exerciseID))
    }

    private func undoVoiceLogging(_ logged: VoiceLoggedSet) {
        model.undo(logged)
        if model.activeRest?.entryID == logged.entryID { stopRest() }
        supersetCue = nil
    }
    #endif

    /// The exercise the next set belongs to, for the rest alert: the first in a
    /// superset with sets to do, this one if it has more, or the next one that does.
    private func nextUp(after entry: ExerciseEntry) -> String? {
        model.activeSession?.nextPendingEntry(after: entry.id).map(exerciseName)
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
                        .font(Theme.headline)
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    Spacer()
                    Button("Done") {
                        isPickingExercise = false
                        pickerQuery = ""
                    }
                    .buttonStyle(.secondary)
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
                                    .scaledFont(11)
                                    .foregroundStyle(Theme.accentInk.resolve(scheme))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(exercise.name)
                                        .scaledFont(12, weight: .medium)
                                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                                    Text(
                                        exercise.primaryMuscles.map(\.displayName)
                                            .joined(separator: ", ")
                                    )
                                    .scaledFont(9)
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
            }
            .buttonStyle(.secondaryFullWidth)
        }
    }

    private func restTimer(_ rest: RestPeriod) -> some View {
        RestTimer(
            endsAt: rest.endsAt, total: TimeInterval(rest.seconds), note: rest.note,
            isInCard: rest.entryID != nil,
            onAdjust: { adjustRest(by: $0) },
            onDismiss: { stopRest() }
        )
    }

    private func startRest(after entryID: UUID, seconds: Int, note: String? = nil, next: String? = nil) {
        model.startRest(after: entryID, seconds: seconds, note: note)
        restNext = next
        // For when the phone is in a pocket by the time it is up.
        if let rest = model.activeRest {
            RestAlerts.schedule(at: rest.endsAt, next: next)
        }
    }

    /// Half a minute more or less. The alert moves with it; a rest shortened past now
    /// is simply over.
    private func adjustRest(by seconds: Int) {
        model.adjustRest(by: seconds)
        guard let rest = model.activeRest else { return }
        if rest.endsAt > Date() {
            RestAlerts.schedule(at: rest.endsAt, next: restNext)
        } else {
            RestAlerts.cancel()
        }
    }

    private func stopRest() {
        model.stopRest()
        restNext = nil
        RestAlerts.cancel()
    }

    // MARK: Coming back after a long break

    /// Asked when a workout comes back after more than six hours. Nothing happens
    /// until it is answered, and the question is saved with the workout.
    private func stillGoingCard(_ session: WorkoutSession, leftAt: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Still going?")
                .font(Theme.headline)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text(
                "You left this workout "
                    + leftAt.formatted(.relative(presentation: .named))
                    + ". Carry on, or save it as it was then."
            )
            .font(Theme.caption)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
            if let error = model.finishError {
                finishErrorText(error)
            }
            VStack(spacing: 8) {
                Button("Carry on") { model.carryOn() }
                    .buttonStyle(.primary)
                Button(model.finishError == nil ? "Save as it was" : "Try saving again") {
                    guard !isSaving else { return }
                    isSaving = true
                    Task {
                        let saved = await model.saveAsItStood()
                        isSaving = false
                        guard let saved else { return }
                        supersetCue = nil
                        stopRest()
                        finished = saved
                    }
                }
                .buttonStyle(.secondaryFullWidth)
                .disabled(isSaving || session.completedSets.isEmpty)
            }
            if session.completedSets.isEmpty {
                Text("Nothing was logged yet, so there is nothing to save.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
        }
        .card()
    }

    private func finishErrorText(_ error: String) -> some View {
        Label(error, systemImage: "exclamationmark.triangle")
            .font(Theme.caption)
            .foregroundStyle(Theme.statusInk(Theme.statusCritical, scheme))
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Finishing

    private func finishControls(_ session: WorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if isFinishing {
                HStack(spacing: 2) {
                    Text("How hard was that session?")
                        .font(Theme.headline)
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    InfoButton(topic: .sessionRPE)
                }
                Text(
                    "One number, 1 to 10. The recovery model checks itself against it — "
                        + "if it says you are fresh and you keep reporting 9s, it suggests "
                        + "adjusting to you."
                )
                .font(Theme.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 12) {
                    Slider(value: $reportedRPE, in: 1...10, step: 0.5)
                    Text(reportedRPE.formatted(.number.precision(.fractionLength(0...1))))
                        .scaledFont(24, weight: .bold, design: .rounded)
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        .frame(width: 48, alignment: .trailing)
                }
                .sensoryFeedback(.selection, trigger: reportedRPE)

                // Saving failed: the workout is still open and saved as in progress.
                if let error = model.finishError {
                    finishErrorText(error)
                }

                VStack(spacing: 8) {
                    Button(model.finishError == nil ? "Save workout" : "Try saving again") {
                        guard !isSaving else { return }
                        isSaving = true
                        Task {
                            let saved = await model.finishWorkout(sessionRPE: reportedRPE)
                            isSaving = false
                            // Still open after a failed save, so the panel stays to retry.
                            guard model.activeSession == nil else { return }
                            isFinishing = false
                            supersetCue = nil
                            stopRest()
                            finished = saved
                        }
                    }
                    .buttonStyle(.primary)
                    .disabled(isSaving)
                    Button("Back") { isFinishing = false }
                        .buttonStyle(.secondaryFullWidth)
                }
            } else {
                VStack(spacing: 8) {
                    Button {
                        isFinishing = true
                    } label: {
                        Label("Finish workout", systemImage: "flag.checkered")
                    }
                    .buttonStyle(.primary)
                    // Warm-ups alone are not a workout.
                    .disabled(session.completedSets.isEmpty)
                    if isConfirmingDiscard {
                        HStack(spacing: 8) {
                            Button("Discard \(session.completedSetCount) sets") {
                                model.cancelWorkout()
                                isConfirmingDiscard = false
                                supersetCue = nil
                                stopRest()
                            }
                            .buttonStyle(SecondaryButtonStyle(isFullWidth: true, tint: Theme.statusCritical))
                            Button("Keep") { isConfirmingDiscard = false }
                                .buttonStyle(.secondaryFullWidth)
                        }
                    } else {
                        Button("Discard") { isConfirmingDiscard = true }
                            .buttonStyle(.plain)
                            .font(Theme.caption.weight(.semibold))
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                }
                if isConfirmingDiscard {
                    // Only the workout in progress is on disk, and discarding removes
                    // it, so there is nothing to recover from: which is why this asks
                    // twice.
                    Text("This throws the workout away. It is not in your history, so it "
                        + "cannot be recovered.")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.statusInk(Theme.statusCritical, scheme))
                        .fixedSize(horizontal: false, vertical: true)
                } else if session.completedSets.isEmpty {
                    Text("Log at least one working set before finishing.")
                        .font(Theme.caption)
                        .frame(maxWidth: .infinity)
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
        .card()
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("No workout running")
                    .font(Theme.title)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text("Every set you log feeds straight back into recovery, volume, and "
                    + "your next prescription.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                Button {
                    model.startWorkout()
                } label: {
                    Label("Start today's workout", systemImage: "play.fill")
                }
                .buttonStyle(.primary)
                .disabled(model.plan.isEmpty)

                Button("Build my own") {
                    model.startFreestyleWorkout()
                    isPickingExercise = true
                }
                .buttonStyle(.secondaryFullWidth)
            }
            // A greyed-out button on its own is a puzzle; say what it is waiting for.
            if model.plan.isEmpty {
                Text(
                    model.profile.isRestDay(model.asOf)
                        ? "Today is a rest day in your plan, so there is nothing to start. "
                            + "You can still build your own."
                        : "Nothing is planned for today. The Today tab says why, and you "
                            + "can still build your own."
                )
                .font(Theme.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .systemPanel("Awaiting quest", symbolName: "scroll")
    }
}

/// The workout-in-progress file could not be read or written, with a retry.
struct DraftPersistenceNotice: View {
    let model: AppModel

    var body: some View {
        if let error = model.draftError {
            VStack(alignment: .leading, spacing: 6) {
                NoticeBanner(text: error, symbolName: "exclamationmark.triangle")
                if model.canRetryDraftPersistence {
                    Button("Retry workout draft") { Task { await model.retryDraftPersistence() } }
                        .buttonStyle(.secondary)
                }
            }
        }
    }
}

/// One set: the target, the fields, and a single tap to log it.
struct SetRow: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let number: Int
    let record: SetRecord
    let units: UnitSystem
    let tracksWeight: Bool
    let onChange: (Int?, Double?, Double?) -> Void
    let onToggle: () -> Void

    var body: some View {
        Group {
            if record.isCompleted {
                HStack {
                    setNumber
                    Text(completedSummary)
                        .font(Theme.body)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    Spacer(minLength: 0)
                    logButton
                }
            } else if dynamicTypeSize.isAccessibilitySize {
                expanded(columns: [GridItem(.flexible())])
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        setNumber
                        setFields
                        Spacer(minLength: 0)
                        logButton
                    }
                    expanded(columns: [GridItem(.adaptive(minimum: 132), spacing: 6)])
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var completedSummary: String {
        let load = HistoryFormat.load(record, tracksWeight: tracksWeight, units: units)
        guard let rir = record.rir else { return load }
        return load + " · " + HistoryFormat.decimal(rir) + " RIR"
    }

    private func expanded(columns: [GridItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                setNumber
                Spacer()
                logButton
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                setFields
            }
        }
    }

    private var setNumber: some View {
        Text(record.kind == .warmup ? "W" : "\(number)")
            .scaledFont(13, weight: .semibold, design: .rounded)
            .monospacedDigit()
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            .frame(minWidth: 16)
            .accessibilityLabel(record.kind == .warmup ? "Warm-up set" : "Set \(number)")
    }

    @ViewBuilder private var setFields: some View {
        stepper(
            label: "reps",
            value: "\(record.reps)",
            onDown: { onChange(max(0, record.reps - 1), nil, nil) },
            onUp: { onChange(min(record.reps, Self.maximumReps - 1) + 1, nil, nil) },
            // Typed too: a set of 20 is a lot of taps.
            onTyped: { text in
                guard let reps = NumberEntry.whole(text), reps <= Self.maximumReps else {
                    return false
                }
                onChange(reps, nil, nil)
                return true
            },
            typesWholeNumbers: true
        )

        if tracksWeight {
            let step = units == .metric ? 2.5 : Mass.kgPerPound * 5
            stepper(
                label: units.abbreviation,
                value: Mass.formatted(record.weightKg, in: units, includeUnit: false),
                onDown: { onChange(nil, max(0, record.weightKg - step), nil) },
                onUp: { onChange(nil, min(Self.maximumWeightKg, record.weightKg + step), nil) },
                // Typed as well as stepped: gyms differ in what their dumbbells
                // and plates go up by, and +/- only moves in one size of step.
                onTyped: { text in
                    guard let value = NumberEntry.decimal(text) else { return false }
                    let kg = Mass.canonical(value, from: units)
                    guard kg <= Self.maximumWeightKg else { return false }
                    onChange(nil, kg, nil)
                    return true
                }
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
    }

    private var logButton: some View {
        Button {
            onToggle()
        } label: {
            Image(systemName: record.isCompleted
                ? "checkmark.circle.fill" : "circle")
                .scaledFont(30, weight: .regular)
                .foregroundStyle(record.isCompleted
                    ? Theme.statusGood
                    : Theme.inkMuted.resolve(scheme))
                .symbolEffect(.bounce, value: record.isCompleted)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .medium), trigger: record.isCompleted) { _, isDone in
            isDone
        }
        .help(record.isCompleted ? "Undo this set" : "Log this set")
        .accessibilityLabel(record.isCompleted ? "Undo this set" : "Log this set")
    }

    /// The heaviest weight a set can be typed as, the same limit as editing history.
    private static let maximumWeightKg = 1000.0
    /// The most reps a set can be typed as.
    private static let maximumReps = 999

    private func stepper(
        label: String,
        value: String,
        onDown: @escaping () -> Void,
        onUp: @escaping () -> Void,
        onTyped: ((String) -> Bool)? = nil,
        typesWholeNumbers: Bool = false
    ) -> some View {
        HStack(spacing: 0) {
            Button { onDown() } label: {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .disabled(record.isCompleted)
            .accessibilityLabel("Fewer \(label)")

            VStack(spacing: 0) {
                if let onTyped, !record.isCompleted {
                    TypedValue(
                        value: value, label: label, wholeNumbers: typesWholeNumbers, accept: onTyped
                    )
                } else {
                    Text(value)
                        .scaledFont(15, weight: .bold, design: .rounded)
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Text(label)
                    .scaledFont(10, weight: .medium)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
            .frame(minWidth: 44, minHeight: 44)

            Button { onUp() } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .disabled(record.isCompleted)
            .accessibilityLabel("More \(label)")
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.surfaceRaised.resolve(scheme))
        )
    }
}

/// A set's number you can tap and type, styled like the stepped value it replaces.
///
/// The same rules as ``NumberField`` in history: a valid number is applied as it is
/// typed, an invalid one shows in red and goes back to the last good value when you
/// leave the field, and the model's value is followed only while you are not typing.
struct TypedValue: View {
    @Environment(\.colorScheme) private var scheme

    let label: String
    /// Whole numbers get the number pad without a decimal point.
    var wholeNumbers = false
    let accept: (String) -> Bool
    private let source: String

    @State private var text: String
    @State private var lastAccepted: String
    @State private var isValid = true
    @FocusState private var isFocused: Bool

    init(value: String, label: String, wholeNumbers: Bool = false, accept: @escaping (String) -> Bool) {
        self.label = label
        self.wholeNumbers = wholeNumbers
        self.accept = accept
        source = value
        _text = State(initialValue: value)
        _lastAccepted = State(initialValue: value)
    }

    var body: some View {
        TextField("0", text: $text)
            .multilineTextAlignment(.center)
            .scaledFont(15, weight: .bold, design: .rounded)
            .monospacedDigit()
            .foregroundStyle(isValid ? Theme.inkPrimary.resolve(scheme) : Theme.statusCritical)
            .frame(minWidth: 44, minHeight: 44)
            .focused($isFocused)
            #if os(iOS)
            .keyboardType(wholeNumbers ? .numberPad : .decimalPad)
            #endif
            .accessibilityLabel(wholeNumbers ? "Reps" : "Weight in \(label)")
            .onChange(of: text) { _, newValue in
                isValid = accept(newValue)
                if isValid { lastAccepted = newValue }
            }
            .onChange(of: isFocused) { _, focused in
                if focused {
                    // Selecting what is there would be nicer, but SwiftUI cannot yet;
                    // clearing it means typing "22.5" never ends up as "2022.5".
                    text = ""
                } else if !isValid || text.isEmpty {
                    text = lastAccepted
                    isValid = true
                }
            }
            .onChange(of: source) { _, value in
                guard !isFocused, value != text else { return }
                text = value
                lastAccepted = value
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
    /// The whole rest, for the bar. Zero hides it.
    var total: TimeInterval = 0
    /// Why this rest is longer than prescribed, when it is.
    var note: String?
    /// Set into an exercise's card rather than standing on its own.
    var isInCard = false
    /// Lengthen or shorten the rest by a number of seconds. Hidden when absent.
    var onAdjust: ((Int) -> Void)?
    let onDismiss: () -> Void

    /// How much one tap adds or takes off.
    static let adjustmentSeconds = 30

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, endsAt.timeIntervalSince(context.date))
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 12) {
                        countdown(remaining)
                        Spacer(minLength: 12)
                        controls(remaining)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        countdown(remaining)
                        controls(remaining)
                    }
                }
                if total > 0 {
                    QuestProgressBar(fraction: 1 - remaining / total)
                }
                if let note, remaining > 0 {
                    Text(note)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .modifier(RestFrame(isInCard: isInCard, isDone: remaining <= 0))
            // A tap when rest is up, for a phone lying face-up on the bench. Only on the
            // way to zero, not when a new rest starts.
            .sensoryFeedback(.success, trigger: remaining <= 0) { wasDone, isDone in
                !wasDone && isDone
            }
        }
    }

    private func countdown(_ remaining: TimeInterval) -> some View {
        Text(format(remaining))
            .scaledFont(isInCard ? 32 : 40, weight: .bold, design: .rounded)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(remaining > 0
                ? Theme.inkPrimary.resolve(scheme)
                : Theme.statusGood)
            .contentTransition(.numericText(countsDown: true))
    }

    private func controls(_ remaining: TimeInterval) -> some View {
        HStack(spacing: 8) {
            // Half a minute either way, for the set that needs a little longer
            // or the rack that is about to be taken.
            if let onAdjust, remaining > 0 {
                Button("−\(Self.adjustmentSeconds)s") { onAdjust(-Self.adjustmentSeconds) }
                    .buttonStyle(.secondary)
                    .accessibilityLabel("\(Self.adjustmentSeconds) seconds less rest")
                Button("+\(Self.adjustmentSeconds)s") { onAdjust(Self.adjustmentSeconds) }
                    .buttonStyle(.secondary)
                    .accessibilityLabel("\(Self.adjustmentSeconds) seconds more rest")
            }
            Button(remaining > 0 ? "Skip" : "Done") { onDismiss() }
                .buttonStyle(.secondary)
        }
    }

    private func format(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

/// The rest timer's frame: its own panel at the top of the screen, or a block set into
/// an exercise's card, darker than the card so its buttons stand out.
private struct RestFrame: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let isInCard: Bool
    let isDone: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isInCard {
            VStack(alignment: .leading, spacing: 8) {
                Label(
                    isDone ? "Rest complete" : "Rest",
                    systemImage: isDone ? "checkmark.circle.fill" : "timer"
                )
                .font(Theme.caption.weight(.semibold))
                .foregroundStyle(
                    isDone
                        ? Theme.statusInk(Theme.statusGood, scheme)
                        : Theme.inkSecondary.resolve(scheme)
                )
                content
            }
            .padding(12)
            .background(
                Theme.plane.resolve(scheme),
                in: RoundedRectangle(cornerRadius: Theme.systemRadius, style: .continuous)
            )
        } else {
            content.systemPanel(
                isDone ? "Rest complete" : "Rest",
                symbolName: isDone ? "checkmark.circle.fill" : "timer"
            )
        }
    }
}
