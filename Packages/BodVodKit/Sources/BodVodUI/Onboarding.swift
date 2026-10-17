import BodVodCore
import BodVodSecurity
import SwiftUI

/// Whether the first-launch introduction has been seen, per device.
///
/// `UserDefaults`, like the app-lock setting: it is a fact about this install, not
/// about your training, and a restored backup on a new phone should still introduce
/// the app — including how that phone's recovery key works.
enum Onboarding {
    static let completedKey = "onboarding.v1.completed"
    /// The questions about you came later than the introduction, so an install that
    /// has already seen the introduction is asked them once on their own.
    static let questionsKey = "onboarding.questions.v1.completed"

    static var isComplete: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    static var questionsAsked: Bool {
        UserDefaults.standard.bool(forKey: questionsKey)
    }

    static func markComplete() {
        UserDefaults.standard.set(true, forKey: completedKey)
        UserDefaults.standard.set(true, forKey: questionsKey)
    }
}

/// The first-launch introduction: a few questions about you, what BodVod
/// does, how to feed it, and — the part that matters most — how backups and the
/// recovery key keep your history safe.
///
/// Recovery is explained up front rather than discovered in Settings, because the
/// moment someone needs it is after the phone is already gone.
struct OnboardingView: View {
    @Environment(\.colorScheme) private var scheme
    /// Offered on the last page so the lock can be turned on without a trip to Settings.
    let lock: AppLock?
    /// Where the answers to the questions go. Without one the questions are left out.
    var model: AppModel?
    /// Only the questions, for an install that saw the introduction before they existed.
    var questionsOnly = false
    let onFinish: () -> Void

    @State private var page = 0
    @State private var answers = OnboardingAnswers()
    /// The short "building your plan" screen shown after the answers are saved.
    @State private var isBuildingPlan = false
    @State private var recoveryKey: String?
    @State private var keyMessage: String?
    private let keys = BackupKeyManager()

    enum Page: Hashable {
        case welcome, aboutYou, training, recent, lifts, howItWorks, logging, backups, privacy
    }

    private var pages: [Page] {
        let questions: [Page] = model == nil ? [] : [.aboutYou, .training, .recent, .lifts]
        if questionsOnly { return questions }
        return [.welcome] + questions + [.howItWorks, .logging, .backups, .privacy]
    }

    private var pageCount: Int { pages.count }

    /// Age, gender and bodyweight are answered, or not asked on this run.
    private var hasRequiredAnswers: Bool {
        guard let model, pages.contains(.aboutYou) else { return true }
        return answers.hasRequiredAnswers(given: model.profile, on: model.asOf)
    }

    /// Skipping is held back until the required answers are in, so it can't jump past
    /// them.
    private var canSkip: Bool { hasRequiredAnswers }

    /// Next waits on the About you page until its answers are in.
    private var canGoOn: Bool {
        guard pages.indices.contains(page), pages[page] == .aboutYou else { return true }
        return hasRequiredAnswers
    }

    var body: some View {
        Group {
            if isBuildingPlan, let model {
                BuildingPlanView(minutes: model.profile.sessionMinutes, onDone: onFinish)
            } else {
                pagesView
            }
        }
        .background(Theme.plane.resolve(scheme).ignoresSafeArea())
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(width: 560, height: 680)
        #endif
    }

    private var pagesView: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if page < pageCount - 1, canSkip {
                    Button("Skip") { finish() }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 12)
            .frame(height: 36)

            ScrollView {
                pageContent
                    .frame(maxWidth: 560, alignment: .leading)
                    .padding(Theme.gutter)
                    .frame(maxWidth: .infinity)
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif

            controls
        }
    }

    // MARK: Pages

    @ViewBuilder private var pageContent: some View {
        switch pages.indices.contains(page) ? pages[page] : .welcome {
        case .welcome: welcome
        case .aboutYou: aboutYou
        case .training: training
        case .recent: recent
        case .lifts: lifts
        case .howItWorks: howItWorks
        case .logging: logging
        case .backups: backups
        case .privacy: privacy
        }
    }

    /// Saves whatever was answered, then closes. Skipping saves too: an answer given
    /// before skipping the rest was still meant.
    private func finish() {
        guard let model else { return onFinish() }
        model.adopt(answers)
        withAnimation(.easeOut(duration: 0.25)) { isBuildingPlan = true }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("figure.strengthtraining.traditional", "Welcome to BodVod")
            paragraph(
                "BodVod plans each workout from an estimate of what has recovered, "
                    + "based on what you log, and what this week still needs — and it "
                    + "shows its reasoning next to every number, so you can tell when it "
                    + "is wrong."
            )
            point("iphone", "Everything stays on this phone",
                  "No account, no cloud, no tracking. Nothing is uploaded.")
            point("heart.text.square", "It only knows what you log",
                  "Plus Apple Health, only if you turn it on later in Settings. Never your "
                    + "medical history. It is not medical advice, "
                    + "and training carries a risk of injury — use your judgement.")
        }
    }

    // MARK: Questions
    //
    // Age, gender and bodyweight are needed to go on; everything else is optional or
    // starts from what the profile already has.
    // What is shown is the profile as it stands until you change
    // it, and only what you change is saved: see `OnboardingAnswers`.

    private var units: UnitSystem {
        answers.units ?? model?.profile.units ?? .metric
    }

    private var aboutYou: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("person.crop.circle", "A little about you")
            paragraph(
                "BodVod uses these to choose exercises that suit you. They stay on this "
                    + "phone, and you can change them later in Settings."
            )

            VStack(alignment: .leading, spacing: 14) {
                questionRow("Age") {
                    numberField(
                        Binding(
                            get: {
                                answers.age
                                    ?? model.flatMap { $0.profile.age(on: $0.asOf) }
                                        .map { String($0) } ?? ""
                            },
                            set: { answers.age = $0 }
                        ),
                        decimal: false
                    )
                }
                if let age = answers.age, !OnboardingAnswers.isValidAge(age) {
                    hint("Enter an age from \(UserProfile.ageRange.lowerBound) to "
                        + "\(UserProfile.ageRange.upperBound).")
                }

                VStack(alignment: .leading, spacing: 8) {
                    questionLabel("Gender")
                    LazyVGrid(columns: columns(2), spacing: 8) {
                        ForEach(Gender.allCases, id: \.self) { gender in
                            choiceChip(
                                gender.displayName,
                                selected: (answers.gender ?? model?.profile.gender) == gender
                            ) {
                                answers.gender = gender
                            }
                        }
                    }
                }

                questionRow("Bodyweight") {
                    HStack(spacing: 8) {
                        numberField(
                            Binding(
                                get: {
                                    answers.bodyweight
                                        ?? model?.profile.bodyweightKg.map {
                                            Mass.formatted($0, in: units, includeUnit: false)
                                        } ?? ""
                                },
                                set: { answers.bodyweight = $0 }
                            ),
                            decimal: true
                        )
                        Picker("Units", selection: Binding(
                            get: { units },
                            set: { answers.units = $0 }
                        )) {
                            ForEach(UnitSystem.allCases, id: \.self) { system in
                                Text(system.abbreviation).tag(system)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 96)
                    }
                }
                if let weight = answers.bodyweight,
                   !OnboardingAnswers.isValidBodyweight(weight, units: units)
                {
                    hint("That doesn't look like a bodyweight. Check the number and the units.")
                }
            }
            .card(padding: 12)

            if !hasRequiredAnswers {
                hint("Add your age, gender and bodyweight to continue. \"Prefer not to say\" "
                    + "is fine for gender.")
            }
        }
    }

    private var training: some View {
        let goal = answers.goal ?? model?.profile.goal ?? .hypertrophy
        let experience = answers.experience ?? model?.profile.experience ?? .intermediate
        let days = answers.daysPerWeek ?? model?.profile.daysPerWeek ?? 4
        let minutes = answers.sessionMinutes ?? model?.profile.sessionMinutes ?? 60
        let gear = answers.equipment
            ?? model.flatMap { EquipmentPreset.matching($0.profile.equipment.available) }

        return VStack(alignment: .leading, spacing: 14) {
            hero("target", "What are you training for?")

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    questionLabel("Main goal")
                    LazyVGrid(columns: columns(2), spacing: 8) {
                        ForEach(TrainingGoal.allCases, id: \.self) { candidate in
                            choiceChip(candidate.displayName, selected: goal == candidate) {
                                answers.goal = candidate
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    questionLabel("Experience")
                    Picker("Experience", selection: Binding(
                        get: { experience },
                        set: { answers.experience = $0 }
                    )) {
                        ForEach(ExperienceLevel.allCases, id: \.self) { level in
                            Text(level.displayName).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    hint(experienceHint(experience))
                }

                questionRow("Days a week") {
                    Stepper(value: Binding(
                        get: { days },
                        set: { answers.daysPerWeek = min(max($0, 1), 7) }
                    ), in: 1...7) {
                        Text("\(days)")
                            .font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    }
                    .fixedSize()
                }

                questionRow("Workout length") {
                    Stepper(value: Binding(
                        get: { minutes },
                        set: { answers.sessionMinutes = $0 }
                    ), in: OnboardingAnswers.sessionMinutesRange, step: 5) {
                        Text("\(minutes) min")
                            .font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    }
                    .fixedSize()
                }

                VStack(alignment: .leading, spacing: 8) {
                    questionLabel("Where you train")
                    LazyVGrid(columns: columns(3), spacing: 8) {
                        ForEach(EquipmentPreset.allCases, id: \.self) { preset in
                            choiceChip(preset.displayName, selected: gear == preset) {
                                answers.equipment = preset
                            }
                        }
                    }
                    if let gear {
                        hint(gear.summary + ".")
                    } else {
                        hint("Your own equipment list, from Settings.")
                    }
                }
            }
            .card(padding: 12)

            hint("You can change any of these later in Settings → Profile.")
        }
    }

    private var recent: some View {
        let limit = 5
        let chosen = answers.recentParts

        return VStack(alignment: .leading, spacing: 14) {
            hero("calendar.badge.clock", "Trained in the last week?")
            paragraph(
                "If you remember, pick up to \(limit) body parts you worked recently. Your "
                    + "first plans will give them time to recover. Not sure? Tap Next."
            )

            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: columns(3), spacing: 8) {
                    ForEach(BodyPart.allCases, id: \.self) { part in
                        let selected = chosen.contains(part)
                        choiceChip(
                            part.displayName,
                            selected: selected,
                            enabled: selected || chosen.count < limit
                        ) {
                            if selected {
                                answers.recentParts.remove(part)
                            } else {
                                answers.recentParts.insert(part)
                            }
                        }
                    }
                }

                if !chosen.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        questionLabel("Roughly when?")
                        Picker("When", selection: $answers.recentWhen) {
                            ForEach(RecentTrainingWhen.allCases, id: \.self) { when in
                                Text(when.displayName).tag(when)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }
            }
            .card(padding: 12)
        }
    }

    private var lifts: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("dumbbell", "Lifts you already do")
            paragraph(
                "Pick any you do regularly. Your first plans will start from these "
                    + "rather than lifts that are new to you. None of these? Tap Next."
            )

            VStack(alignment: .leading, spacing: 14) {
                ForEach(FamiliarLifts.groups, id: \.title) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        questionLabel(group.title)
                        LazyVGrid(columns: columns(2), spacing: 8) {
                            ForEach(group.exerciseIDs, id: \.self) { id in
                                if let name = model?.catalog.exercise(id: id)?.name {
                                    let selected = answers.familiarExercises.contains(id)
                                    choiceChip(name, selected: selected) {
                                        if selected {
                                            answers.familiarExercises.remove(id)
                                        } else {
                                            answers.familiarExercises.insert(id)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .card(padding: 12)

            if !weighedLifts.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    questionLabel("Working weight, if you know it")
                    hint("What you lift for a normal set; for dumbbells, one dumbbell. Your "
                        + "first workouts start from it instead of a blank. Leave any you're "
                        + "not sure of empty.")
                    ForEach(weighedLifts, id: \.id) { exercise in
                        questionRow(exercise.name) {
                            numberField(
                                Binding(
                                    get: { answers.startingWeights[exercise.id] ?? "" },
                                    set: { answers.startingWeights[exercise.id] = $0 }
                                ),
                                decimal: true
                            )
                            Text(units.abbreviation)
                                .font(.caption)
                                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        }
                        if let text = answers.startingWeights[exercise.id],
                           !OnboardingAnswers.isValidStartingWeight(text, units: units)
                        {
                            hint("That doesn't look like a working weight.")
                        }
                    }
                }
                .card(padding: 12)
            }
        }
    }

    /// Picked lifts with a weight worth asking for, in the order they are offered.
    private var weighedLifts: [Exercise] {
        FamiliarLifts.groups.flatMap(\.exerciseIDs)
            .filter(answers.familiarExercises.contains)
            .compactMap { model?.catalog.exercise(id: $0) }
            .filter(FamiliarLifts.takesStartingWeight)
    }

    private func experienceHint(_ level: ExperienceLevel) -> String {
        switch level {
        case .beginner: "Less than about six months of regular training."
        case .intermediate: "About six months to two years."
        case .advanced: "More than two years of regular, progressive training."
        }
    }

    // MARK: Question pieces

    private func columns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    private func questionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
    }

    private func questionRow<Control: View>(
        _ label: String, @ViewBuilder control: () -> Control
    ) -> some View {
        HStack {
            questionLabel(label)
            Spacer()
            control()
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func numberField(_ text: Binding<String>, decimal: Bool) -> some View {
        TextField("—", text: text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.center)
            .font(.system(size: 15, weight: .semibold))
            .monospacedDigit()
            .frame(width: 72)
            #if os(iOS)
            .keyboardType(decimal ? .decimalPad : .numberPad)
            #endif
    }

    private func choiceChip(
        _ title: String,
        selected: Bool,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .tint(selected ? Theme.accent.resolve(scheme) : Theme.inkMuted.resolve(scheme))
        .disabled(!enabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("wand.and.stars", "How your plan is made")
            point("waveform.path.ecg", "Recovery",
                  "Every set tires the muscles it works, and that fatigue fades on a "
                    + "timer. Tired muscles are steered away from, not banned.")
            point("chart.bar", "Weekly volume",
                  "Each muscle needs a minimum number of sets a week, shared across the "
                    + "sessions you train. Whatever is still owed comes first.")
            point("battery.50percent", "How you feel",
                  "One optional question a day. Say you feel rough and you get fewer sets, "
                    + "each a rep further from failure; mark a rest day and there is no "
                    + "plan at all.")
            point("scope", "Focus",
                  "Pick Push, Legs, Chest and so on for a session, or leave it on Auto.")
            point("info.circle", "Tap ⓘ anywhere",
                  "Every number has an explanation: what it is, how it is worked out, and "
                    + "what you can do about it. Settings → How BodVod works lists them all.")
        }
    }

    private var logging: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("checklist", "Log what really happened")
            point("checkmark.circle", "Reps and reps in reserve",
                  "Tick off each set with the reps you actually did and your reps in "
                    + "reserve (RIR) — how many more you could have done. Reach the top of "
                    + "the rep range with reps to spare, and the weight goes up next time.")
            point("slider.horizontal.3", "How hard the session felt",
                  "When you finish, rate the whole workout from 1 to 10. BodVod checks its "
                    + "recovery model against that, and suggests retuning it to you.")
            point("arrow.uturn.backward", "Mistakes are fine",
                  "Records and recovery are worked out from your log, so correcting a set "
                    + "corrects everything that came from it.")
        }
    }

    private var backups: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("key", "Keep your history safe")
            paragraph(
                "Your history lives only on this phone. If the phone is lost or reset, a "
                    + "backup is the only way to get it back — so make one now and then."
            )

            VStack(alignment: .leading, spacing: 12) {
                step(1, "Make an encrypted backup",
                     "Settings → Your data → Encrypted backup. Save the .bodvod file "
                        + "somewhere you would still have without this phone: iCloud Drive, "
                        + "Files, or an email to yourself.")
                step(2, "Write down your recovery key",
                     "55 characters that open your backups on any device. Keep them on "
                        + "paper, somewhere safe — not only on this phone.")
                step(3, "Restoring on a new phone",
                     "Install BodVod, go to Settings → Your data → Import, pick the backup, "
                        + "and enter the recovery key. The new phone then keeps using the "
                        + "same key.")
            }
            .card(padding: 12)

            NoticeBanner(
                text: "Nobody can open an encrypted backup without its recovery key — "
                    + "including you. Lose both the phone and the key, and those backups "
                    + "are gone for good. A plain JSON export is always available too.",
                symbolName: "exclamationmark.triangle"
            )

            if let recoveryKey {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your recovery key")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    RecoveryKeyText(key: recoveryKey) { self.recoveryKey = nil }
                    Text("Write it down now. You can see it again any time in Settings → "
                        + "Your data → Show recovery key.")
                        .font(.caption2)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .card(padding: 12)
            } else {
                Button {
                    Task { await revealKey() }
                } label: {
                    Label("Show my recovery key now", systemImage: "key")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.bordered)
                Text("Or later, from Settings → Your data.")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }

            if let keyMessage {
                Text(keyMessage)
                    .font(.caption2)
                    .foregroundStyle(Theme.statusWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 14) {
            hero("lock", "Keep it private")
            point("lock.shield", "Always on",
                  "iOS encrypts your history whenever the phone is locked. There is "
                    + "nothing to set up.")
            if let lock {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(
                        "Lock BodVod with \(DeviceOwnerAuthentication.methodName)",
                        isOn: Binding(
                            get: { lock.policy.isEnabled },
                            set: { enabled in Task { await lock.setEnabled(enabled) } }
                        )
                    )
                    .font(.system(size: 13, weight: .medium))
                    .toggleStyle(.switch)

                    Text(
                        "Optional. Asks when you open BodVod and hides your log in the app "
                            + "switcher. Change it any time in Settings → Privacy."
                    )
                    .font(.caption2)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)

                    if let message = lock.message {
                        Text(message)
                            .font(.caption2)
                            .foregroundStyle(Theme.statusWarning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .card(padding: 12)
            }
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0..<pageCount, id: \.self) { index in
                    Circle()
                        .fill(index == page
                            ? Theme.accent.resolve(scheme)
                            : Theme.inkMuted.resolve(scheme).opacity(0.4))
                        .frame(width: 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(page + 1) of \(pageCount)")

            HStack(spacing: 10) {
                if page > 0 {
                    Button("Back") { page -= 1 }
                        .buttonStyle(.bordered)
                }
                Spacer()
                Button {
                    if page < pageCount - 1 {
                        page += 1
                    } else {
                        finish()
                    }
                } label: {
                    Text(page < pageCount - 1 ? "Next" : questionsOnly ? "Done" : "Start training")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.primaryCompact)
                .disabled(!canGoOn)
            }
        }
        .padding(Theme.gutter)
    }

    // MARK: Pieces

    private func hero(_ symbol: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Theme.accent.resolve(scheme))
            Text(title)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 4)
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.accent.resolve(scheme))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func step(_ number: Int, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.plane.resolve(scheme))
                .frame(width: 22, height: 22)
                .background(Theme.accent.resolve(scheme), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func revealKey() async {
        if let failure = await DeviceOwnerAuthentication.authenticate(
            reason: "Show your backup recovery key", allowWithoutPasscode: true
        ) {
            keyMessage = failure
            return
        }
        do {
            recoveryKey = try keys.recoveryKey()
            keyMessage = nil
        } catch {
            keyMessage = "Could not read the backup key: \(error)"
        }
    }
}

/// A short screen between the answers and the app, showing the plan being put
/// together from them.
///
/// The plan itself is ready almost at once. The steps are the ones the engine really
/// takes, paced so they can be read, and the whole screen lasts about two seconds.
private struct BuildingPlanView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let minutes: Int
    let onDone: () -> Void

    @State private var done = 0

    private var steps: [String] {
        [
            "Saving your answers",
            "Checking what has recovered",
            "Choosing exercises for your goal",
            "Fitting it into \(minutes) minutes",
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Spacer()
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Theme.accent.resolve(scheme))
                    .symbolEffect(.pulse, isActive: !reduceMotion && done < steps.count)
                Text(done < steps.count ? "Building your plan" : "Your plan is ready")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    .contentTransition(.opacity)
            }

            QuestProgressBar(fraction: Double(done) / Double(steps.count))
                .animation(.easeOut(duration: 0.3), value: done)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(spacing: 12) {
                        Group {
                            if index < done {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Theme.accent.resolve(scheme))
                            } else if index == done {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "circle")
                                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            }
                        }
                        .frame(width: 22)
                        Text(step)
                            .font(.system(size: 15))
                            .foregroundStyle(
                                index <= done
                                    ? Theme.inkPrimary.resolve(scheme)
                                    : Theme.inkMuted.resolve(scheme)
                            )
                    }
                }
            }
            Spacer()
            Spacer()
        }
        .frame(maxWidth: 560, alignment: .leading)
        .padding(Theme.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(done < steps.count ? "Building your plan" : "Your plan is ready")
        .sensoryFeedback(.success, trigger: done == steps.count)
        .task {
            let pause: Duration = reduceMotion ? .milliseconds(200) : .milliseconds(450)
            for index in steps.indices {
                try? await Task.sleep(for: pause)
                withAnimation(.easeOut(duration: 0.2)) { done = index + 1 }
            }
            try? await Task.sleep(for: .milliseconds(500))
            onDone()
        }
    }
}
