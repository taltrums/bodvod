import BodVodCore
import SwiftUI

// Settings for what the engine cannot learn from your log: your bodyweight, your
// equipment, and what is off-limits. Each change applies the moment it is made and is
// saved straight away, so its effect is already on Today when you look.

/// The title row of a Settings card.
struct SettingsGroupTitle: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    var info: InfoTopic?

    var body: some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            if let info {
                InfoButton(topic: info)
            }
        }
    }
}

/// A caption under a Settings control.
private struct SettingsNote: View {
    @Environment(\.colorScheme) private var scheme
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Your body

struct BodySettings: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel

    var body: some View {
        let units = model.profile.units
        let range = UserProfile.bodyweightRangeKg

        VStack(alignment: .leading, spacing: Theme.gutter) {
            VStack(alignment: .leading, spacing: 8) {
                SettingsGroupTitle(title: "Your body", info: .bodyweight)
                HStack {
                    Text("Bodyweight")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    Spacer()
                    NumberField(
                        label: units.abbreviation,
                        text: model.profile.bodyweightKg.map {
                            Mass.formatted($0, in: units, includeUnit: false)
                        } ?? "",
                        placeholder: "—",
                        width: 72
                    ) { text in
                        // Required, like in onboarding: an empty field snaps back to
                        // the last bodyweight when you leave it.
                        guard let value = NumberEntry.decimal(text) else { return false }
                        let kg = Mass.canonical(value, from: units)
                        guard range.contains(kg) else { return false }
                        return model.setBodyweight(kg)
                    }
                    // Typed in the units shown, so a change of units starts the field again.
                    .id(units)
                }
                SettingsNote(
                    "Needed to estimate your strength on pull-ups, dips, and other lifts "
                        + "where you move your own weight. Each workout keeps the bodyweight it "
                        + "started with."
                )

                let trend = model.profile.bodyweightTrend(days: 90, before: model.asOf)
                if trend.count >= 2 {
                    TrendLineChart(
                        points: trend.map {
                            TrendPoint(id: UUID(), date: $0.day, value: $0.kg)
                        },
                        seriesName: "Bodyweight",
                        units: units,
                        height: 100
                    )
                    .padding(.top, 4)
                    SettingsNote("Your weigh-ins from the last 90 days, one a day.")
                } else {
                    SettingsNote(
                        "Update it here when you weigh yourself and a trend builds up."
                    )
                }
            }
            .card(padding: 12)

            AboutYouSettings(model: model)
            FamiliarLiftSettings(model: model)
        }
    }
}

/// The lifts you said you already do, from onboarding, and a way to change them.
struct FamiliarLiftSettings: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: "Lifts you already do", info: .aboutYou)
            ForEach(FamiliarLifts.groups, id: \.title) { group in
                Text(group.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2),
                    spacing: 6
                ) {
                    ForEach(group.exerciseIDs, id: \.self) { id in
                        if let name = model.catalog.exercise(id: id)?.name {
                            let isOn = model.profile.familiarExerciseIDs.contains(id)
                            Button {
                                model.setFamiliar(id, !isOn)
                            } label: {
                                HStack(spacing: 4) {
                                    if isOn {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                    }
                                    Text(name)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(isOn ? Theme.accent.resolve(scheme)
                                : Theme.inkMuted.resolve(scheme))
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                }
            }
            SettingsNote(
                "Until you log them, plans lean toward these over lifts you have never done."
            )
        }
        .card(padding: 12)
    }
}

/// Age and gender. Both required, like in onboarding, and each only nudges the plan.
struct AboutYouSettings: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: "About you", info: .aboutYou)
            HStack {
                Text("Age")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                Spacer()
                NumberField(
                    label: "years",
                    text: model.profile.age(on: model.asOf).map { String($0) } ?? "",
                    placeholder: "—",
                    allowsDecimal: false,
                    width: 72
                ) { text in
                    // Required: an empty field snaps back to the last age when you
                    // leave it.
                    guard let age = NumberEntry.whole(text) else { return false }
                    return model.setAge(age)
                }
            }
            HStack {
                Text("Gender")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                Spacer()
                Picker("Gender", selection: Binding(
                    get: { model.profile.gender },
                    set: { model.setGender($0) }
                )) {
                    // Only for a profile from before gender was asked; once one is
                    // chosen it can be changed but not cleared.
                    if model.profile.gender == nil {
                        Text("Not set").tag(Gender?.none)
                    }
                    ForEach(Gender.allCases, id: \.self) { gender in
                        Text(gender.displayName).tag(Gender?.some(gender))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            SettingsNote(
                "\"Prefer not to say\" is fine for gender. From 50 the plan leans a little toward lifts that are easier on "
                    + "your joints; under 18 and from 65 it keeps to lifts at your level. "
                    + "Tap ⓘ for the rest."
            )
        }
        .card(padding: 12)
    }
}

// MARK: - Equipment

struct EquipmentSettings: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var showsEverything = false

    private var gear: EquipmentProfile { model.profile.equipment }
    private var units: UnitSystem { model.profile.units }

    /// The picker's value for a set that matches no preset.
    private static let custom = "custom"

    var body: some View {
        let preset = EquipmentPreset.matching(gear.available)
        let available = model.catalog.exercises(permittedBy: model.profile).count

        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: "Equipment", info: .equipment)

            HStack {
                Text("Setup")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                Spacer()
                Picker("Setup", selection: Binding(
                    get: { preset?.rawValue ?? Self.custom },
                    set: { choice in
                        if let chosen = EquipmentPreset(rawValue: choice) {
                            model.setAvailableEquipment(chosen.equipment)
                        } else {
                            showsEverything = true
                        }
                    }
                )) {
                    ForEach(EquipmentPreset.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option.rawValue)
                    }
                    Text("Custom").tag(Self.custom)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
            }
            SettingsNote(preset?.summary ?? "Exactly what is switched on below.")
            SettingsNote(
                "\(available) of \(model.catalog.count) exercises are open to you with this "
                    + "equipment, your exclusions, and your experience."
            )

            DisclosureGroup(isExpanded: $showsEverything) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(EquipmentCategory.allCases, id: \.self) { category in
                        categoryToggles(category)
                    }
                }
                .padding(.top, 6)
            } label: {
                Text("Choose exactly what you have")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            }
            .tint(Theme.accent.resolve(scheme))

            loading
        }
        .card(padding: 12)
    }

    private func categoryToggles(_ category: EquipmentCategory) -> some View {
        // "No equipment" is not something you own; it is always there.
        let items = Equipment.allCases.filter { $0.category == category && $0 != .none }

        return VStack(alignment: .leading, spacing: 4) {
            Text(category.displayName)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            ForEach(items, id: \.self) { item in
                Toggle(item.displayName, isOn: Binding(
                    get: { gear.available.contains(item) },
                    set: { owned in
                        var available = gear.available
                        if owned {
                            available.insert(item)
                        } else {
                            available.remove(item)
                        }
                        model.setAvailableEquipment(available)
                    }
                ))
                .font(.caption)
                .toggleStyle(.switch)
                .controlSize(.mini)
            }
        }
    }

    // MARK: Loading

    /// How the gear you have loads, shown only for gear you have.
    @ViewBuilder private var loading: some View {
        let hasBar = gear.available.contains(.barbell)
        let hasDumbbells = gear.available.contains(.dumbbell)

        if hasBar || hasDumbbells {
            Divider().overlay(Theme.gridline.resolve(scheme))
            Text("How it loads")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }

        if hasBar {
            choiceRow(
                "Barbell",
                options: units == .metric ? [10, 15, 20] : pounds([15, 35, 45]),
                selected: gear.barbellKg
            ) { kg in
                var updated = gear
                updated.barbellKg = kg
                model.setEquipment(updated)
            }
            platesRow
        }

        if hasDumbbells {
            if gear.fixedDumbbellsKg.isEmpty {
                choiceRow(
                    "Dumbbells go up in",
                    options: units == .metric ? [1, 2, 2.5, 5] : pounds([2.5, 5]),
                    selected: gear.dumbbellIncrementKg
                ) { kg in
                    var updated = gear
                    updated.dumbbellIncrementKg = kg
                    model.setEquipment(updated)
                }
                HStack {
                    Text("Heaviest pair")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    Spacer()
                    Stepper(
                        Mass.formatted(gear.dumbbellMaxKg, in: units),
                        onIncrement: { stepHeaviestDumbbell(by: 1) },
                        onDecrement: { stepHeaviestDumbbell(by: -1) }
                    )
                    .font(.caption)
                    .monospacedDigit()
                    .fixedSize()
                }
            } else {
                SettingsNote("Dumbbells: a fixed set of \(gear.fixedDumbbellsKg.count) pairs.")
            }
        }

        if hasBar || hasDumbbells {
            SettingsNote(
                "The plan only prescribes weights these can make, and says so when the next "
                    + "step up is too big or there is nothing heavier."
            )
        }
    }

    @ViewBuilder private var platesRow: some View {
        let metric = EquipmentProfile.standardMetricPlates
        let imperial = EquipmentProfile.standardImperialPlates
        let current = gear.plates == metric ? "kg" : gear.plates == imperial ? "lb" : Self.custom

        HStack {
            Text("Plates")
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            Spacer()
            Picker("Plates", selection: Binding(
                get: { current },
                set: { choice in
                    var updated = gear
                    switch choice {
                    case "kg": updated.plates = metric
                    case "lb": updated.plates = imperial
                    default: return
                    }
                    model.setEquipment(updated)
                }
            )) {
                Text("Kilogram plates").tag("kg")
                Text("Pound plates").tag("lb")
                if current == Self.custom {
                    Text("Your own set").tag(Self.custom)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
        }
    }

    /// A row choosing one weight from a short list, in the units shown. The current
    /// value is always offered, so a setting from elsewhere is never shown as blank.
    private func choiceRow(
        _ label: String,
        options standard: [Double],
        selected: Double,
        onSelect: @escaping (Double) -> Void
    ) -> some View {
        var options = standard
        if !options.contains(where: { abs($0 - selected) < 0.001 }) {
            options.append(selected)
        }
        options.sort()
        let current = options.first { abs($0 - selected) < 0.001 } ?? selected

        return HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            Spacer()
            Picker(label, selection: Binding(
                get: { current },
                set: { onSelect($0) }
            )) {
                ForEach(options, id: \.self) { option in
                    Text(Mass.formatted(option, in: units)).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
        }
    }

    private func pounds(_ values: [Double]) -> [Double] {
        values.map { Mass.kg(fromPounds: $0) }
    }

    /// Steps in round numbers of the units shown — 2.5 kg, or 5 lb — rather than
    /// converting a kilogram step and showing 115.2 lb.
    private func stepHeaviestDumbbell(by direction: Double) {
        let step = units == .metric ? 2.5 : 5
        let shown = Mass.display(gear.dumbbellMaxKg, in: units)
        let next = (shown / step).rounded() * step + direction * step
        let kg = min(max(Mass.canonical(next, from: units), 5), 100)
        var updated = gear
        updated.dumbbellMaxKg = kg
        model.setEquipment(updated)
    }
}

// MARK: - Injuries and limits

struct ExclusionSettings: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var query = ""

    var body: some View {
        let profile = model.profile
        let ruledOut = profile.excludedExercises(in: model.catalog)

        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: "Injuries and limits", info: .exclusions)
            SettingsNote(
                "Anything ruled out is never offered — not by the plan, not when you build "
                    + "your own workout, and not by a routine."
            )

            Text("Muscles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            MuscleChips(
                isOn: { profile.excludedMuscles.contains($0) },
                isEnabled: { _ in true },
                onSymbol: "hand.raised.fill",
                tint: Theme.statusCritical
            ) { muscle in
                model.setMuscle(muscle, excluded: !model.profile.excludedMuscles.contains(muscle))
            }
            SettingsNote(
                "Ruling out a muscle removes every exercise that works it, even as a helper "
                    + "— Front Delts takes every press with it."
            )

            Text("Exercises")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .padding(.top, 4)
            if ruledOut.isEmpty {
                SettingsNote(
                    "None. Use “Never suggest this” on an exercise in today's plan or in its "
                        + "form guide, or search for one here."
                )
            } else {
                ForEach(ruledOut, id: \.id) { exercise in
                    HStack {
                        Text(exercise.name)
                            .font(.caption)
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        Spacer(minLength: 8)
                        Button("Allow again") {
                            model.setExercise(exercise.id, excluded: false)
                        }
                        .buttonStyle(.secondary)
                    }
                }
            }

            TextField("Search for an exercise to rule out", text: $query)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
            if !query.isEmpty {
                searchResults(profile)
            }
        }
        .card(padding: 12)
    }

    @ViewBuilder private func searchResults(_ profile: UserProfile) -> some View {
        let matches = model.catalog.search(query)
            .filter { !profile.excludedExerciseIDs.contains($0.id) }
        if matches.isEmpty {
            SettingsNote("Nothing matches that isn't already ruled out.")
        } else {
            ForEach(Array(matches.prefix(6)), id: \.id) { exercise in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(exercise.name)
                            .font(.caption)
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        Text(exercise.primaryMuscles.map(\.displayName).joined(separator: ", "))
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    }
                    Spacer(minLength: 8)
                    Button("Rule out") {
                        model.setExercise(exercise.id, excluded: true)
                        query = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.statusCritical)
                }
            }
        }
    }
}

// MARK: - Priority muscles

struct PrioritySettings: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel

    var body: some View {
        let profile = model.profile

        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: "Priority muscles", info: .priorityMuscles)
            SettingsNote(
                "Muscles you want more of. Past its weekly minimum, each keeps getting "
                    + "work up to MAV when it has recovered, taking some time from the other "
                    + "muscles. One or two is a good place to start."
            )
            MuscleChips(
                isOn: { profile.priorityMuscles.contains($0) },
                isEnabled: { !profile.excludedMuscles.contains($0) },
                onSymbol: "star.fill",
                tint: Theme.accent.resolve(scheme)
            ) { muscle in
                model.setMuscle(
                    muscle, prioritised: !model.profile.priorityMuscles.contains(muscle)
                )
            }
            if !profile.excludedMuscles.isEmpty {
                SettingsNote("Muscles you have ruled out can't be priorities.")
            }
        }
        .card(padding: 12)
    }
}

/// Every muscle as a chip, one row per body region.
struct MuscleChips: View {
    @Environment(\.colorScheme) private var scheme

    let isOn: (Muscle) -> Bool
    let isEnabled: (Muscle) -> Bool
    /// Shown on a chip that is on, so the state never rests on colour alone.
    let onSymbol: String
    let tint: Color
    let toggle: (Muscle) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(BodyRegion.allCases, id: \.self) { region in
                regionRow(region)
            }
        }
    }

    @ViewBuilder private func regionRow(_ region: BodyRegion) -> some View {
        let muscles = Muscle.inRegion(region)
        if !muscles.isEmpty {
            HStack(spacing: 8) {
                Text(region.displayName)
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .frame(width: 60, alignment: .leading)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(muscles, id: \.self) { muscle in
                            chip(muscle)
                        }
                    }
                }
            }
        }
    }

    private func chip(_ muscle: Muscle) -> some View {
        let selected = isOn(muscle)

        return Button {
            toggle(muscle)
        } label: {
            HStack(spacing: 3) {
                if selected {
                    Image(systemName: onSymbol)
                        .font(.system(size: 9, weight: .semibold))
                }
                Text(muscle.displayName)
                    .font(.caption2)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(selected ? tint : Theme.inkMuted.resolve(scheme))
        .disabled(!isEnabled(muscle))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - During a workout

struct WorkoutSettings: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @AppStorage(RestAlertCenter.enabledKey) private var restAlerts = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: "During a workout", info: .warmUps)

            Toggle(
                "Warm-up sets for heavy lifts",
                isOn: Binding(
                    get: { model.profile.warmUpSets },
                    set: { model.setWarmUpSets($0) }
                )
            )
            .font(.caption)
            .toggleStyle(.switch)
            .controlSize(.mini)
            SettingsNote(
                "A few lighter sets before the first heavy lift for each muscle. They never "
                    + "count toward volume or records."
            )

            Toggle("Rest alerts when the phone is locked", isOn: $restAlerts)
                .font(.caption)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .onChange(of: restAlerts) { _, isOn in
                    if !isOn { RestAlerts.cancel() }
                }
            SettingsNote(
                "A notification when rest is up, if BodVod isn't on screen. It asks for "
                    + "permission the first time; if alerts never arrive, allow notifications "
                    + "for BodVod in the Settings app."
            )
        }
        .card(padding: 12)
    }
}

// MARK: - Reminders

/// Workout reminders: off by default, on the days and at the time you choose.
struct ReminderSettings: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var schedule = WorkoutReminders.schedule
    /// Set when reminders are on but the phone isn't allowing notifications.
    @State private var isBlocked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsGroupTitle(title: "Workout reminders")

            Toggle("Remind me to train", isOn: Binding(
                get: { schedule.isOn },
                set: { isOn in
                    var updated = schedule
                    updated.isOn = isOn
                    // First time on: start from the days you said you train.
                    if isOn,
                       UserDefaults.standard.data(forKey: WorkoutReminders.storageKey) == nil
                    {
                        updated.weekdays = WorkoutReminderSchedule.suggestedWeekdays(
                            daysPerWeek: model.profile.daysPerWeek
                        )
                    }
                    save(updated)
                }
            ))
            .font(.caption)
            .toggleStyle(.switch)
            .controlSize(.mini)

            if schedule.isOn {
                HStack(spacing: 6) {
                    ForEach(WorkoutReminderSchedule.weekOrder, id: \.self) { day in
                        let isOn = schedule.weekdays.contains(day)
                        Button {
                            var updated = schedule
                            if isOn {
                                updated.weekdays.remove(day)
                            } else {
                                updated.weekdays.insert(day)
                            }
                            save(updated)
                        } label: {
                            Text(WorkoutReminderSchedule.initial(of: day))
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background(
                                    Circle().fill(isOn
                                        ? Theme.accent.resolve(scheme)
                                        : Theme.surfaceRaised.resolve(scheme))
                                )
                                .foregroundStyle(isOn
                                    ? Color.white
                                    : Theme.inkSecondary.resolve(scheme))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(WorkoutReminderSchedule.name(of: day))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }

                DatePicker("Time", selection: Binding(
                    get: {
                        Calendar.current.date(
                            bySettingHour: schedule.hour, minute: schedule.minute,
                            second: 0, of: Date()
                        ) ?? Date()
                    },
                    set: { date in
                        var updated = schedule
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                        updated.hour = parts.hour ?? updated.hour
                        updated.minute = parts.minute ?? updated.minute
                        save(updated)
                    }
                ), displayedComponents: .hourAndMinute)
                .font(.caption)
            }

            if isBlocked {
                SettingsNote(
                    "Notifications are off for BodVod. Allow them in the Settings app for "
                        + "reminders to arrive."
                )
            }
            SettingsNote(
                "A notification on the days you pick. It's scheduled on this phone and "
                    + "nothing is sent anywhere."
            )
        }
        .card(padding: 12)
    }

    private func save(_ updated: WorkoutReminderSchedule) {
        schedule = updated
        Task {
            let allowed = await WorkoutReminders.apply(updated)
            isBlocked = updated.isOn && !allowed
        }
    }
}

