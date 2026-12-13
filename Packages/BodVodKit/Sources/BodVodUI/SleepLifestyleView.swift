import BodVodCore
import SwiftUI

/// Shared entry point on Today and Recovery. The date is always the actual
/// training day, independent of the look-ahead control on Recovery.
struct SleepLifestyleLink: View {
    @Environment(\.colorScheme) private var scheme
    let model: AppModel

    var body: some View {
        NavigationLink {
            SleepLifestyleView(model: model)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "moon.stars.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.accentInk.resolve(scheme))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sleep & lifestyle")
                        .font(Theme.headline)
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    Text(summary)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
            .contentShape(Rectangle())
            .card(padding: 14)
        }
        .buttonStyle(.plain)
    }

    private var summary: String {
        let day = LifestyleDay(day: model.asOf, profile: model.profile)
        let sleep = day.hours.map { HealthSnapshot.duration(hours: $0) + " asleep" }
        let logged = day.entry.map { !$0.habits.isEmpty || !$0.note.isEmpty } ?? false
        return [sleep ?? "Track sleep", logged ? "View today's log" : "Log today's habits"]
            .joined(separator: "  ·  ")
    }
}

struct SleepLifestyleView: View {
    enum Page: String, CaseIterable {
        case sleep = "Sleep"
        case log = "Daily log"
        case patterns = "Patterns"
    }

    @Environment(\.colorScheme) private var scheme
    let model: AppModel
    @State private var page: Page = .sleep
    @State private var selected: CalendarDay?
    @State private var editor: LifestyleEdit?
    @AppStorage(HealthPreferences.enabledKey) private var healthEnabled = false
    @AppStorage("sleep.goalMinutes") private var goalMinutes = 0
    @State private var refreshing = false
    @State private var connectionFailed = false

    private var today: CalendarDay { CalendarDay(model.asOf, calendar: .current) }
    private var date: CalendarDay { min(selected ?? today, today) }

    var body: some View {
        let history = LifestyleHistory(profile: model.profile, through: model.asOf)
        let day = LifestyleDay(day: date.start(in: .current), profile: model.profile)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                if let reason = model.storageUnavailableReason {
                    NoticeBanner(text: reason, symbolName: "exclamationmark.triangle")
                }
                if page != .patterns { dateControls }
                switch page {
                case .sleep:
                    sleep(day, history: history)
                case .log:
                    DailyLogView(model: model, day: day, edit: editHabits, select: select)
                case .patterns:
                    LifestylePatternsView(history: history) {
                        editHabits(today.adding(days: -1))
                    }
                }
            }
            .padding(Theme.gutter)
        }
        .id(page)
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Sleep & lifestyle", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 8)
            .background(Theme.plane.resolve(scheme))
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Sleep & lifestyle")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $editor) { edit in
            LifestyleEditor(model: model, edit: edit)
        }
    }

    private func select(_ day: CalendarDay) {
        selected = day == today ? nil : day
    }

    private func editHabits(_ day: CalendarDay) {
        editor = LifestyleEdit(section: .habits, day: day, model: model)
    }

    private var dateControls: some View {
        HStack(spacing: 4) {
            Button { select(date.adding(days: -1)) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Previous day")
            Spacer(minLength: 0)
            DatePicker(
                page == .sleep ? "Wake date" : "Log date",
                selection: Binding(
                    get: { date.start(in: .current) },
                    set: { select(CalendarDay($0, calendar: .current)) }
                ),
                in: ...model.asOf, displayedComponents: .date
            )
            .labelsHidden()
            .datePickerStyle(.compact)
            if date != today {
                Button("Today") { select(today) }
                    .font(Theme.caption)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 0)
            Button { select(date.adding(days: 1)) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next day")
            .disabled(date >= today)
        }
    }

    @ViewBuilder private func sleep(_ day: LifestyleDay, history: LifestyleHistory) -> some View {
        let previous = date.adding(days: -1)
        let log = model.lifestyleEntry(on: previous.start(in: .current))
        SleepDetailView(day: day, today: date == today) {
            editor = LifestyleEdit(section: .sleep, day: date, model: model)
        }
        if day.hours == nil { healthConnection }
        if history.days.contains(where: { $0.hours != nil }) {
            SleepTrendView(history: history, selected: date, select: select, goalMinutes: goalMinutes)
        }
        if day.overnightHRV != nil || day.restingHeartRate != nil || day.checkIn != nil {
            SleepRecoveryView(day: day)
        }
        if date == today {
            SleepGoalView(today: today, goalMinutes: $goalMinutes)
        }
        VStack(alignment: .leading, spacing: 10) {
            let logged = log.map { !$0.habits.isEmpty || !$0.note.isEmpty } ?? false
            SectionHeader(
                title: "Previous day’s habits",
                subtitle: previous.start(in: .current).formatted(.dateTime.weekday(.wide).month().day())
            )
            if let log, logged { HabitSummary(entry: log) }
            Button {
                editHabits(previous)
            } label: {
                Label(logged ? "Edit log" : "Log previous day", systemImage: "square.and.pencil")
            }
            .buttonStyle(.secondary)
        }
        .card()
        if day.hours != nil { healthConnection }
    }

    @ViewBuilder private var healthConnection: some View {
        if model.isAppleHealthAvailable {
            VStack(alignment: .leading, spacing: 10) {
                Label("Apple Health", systemImage: "heart.text.square")
                    .font(Theme.headline)
                if !healthEnabled {
                    Text("Connect to see sleep, stages and heart readings from Apple Watch or another device that shares with Apple Health. BodVod also reads steps and workouts for training. Readings stay in memory.")
                } else if date.days(until: today) >= SleepNight.historyDays {
                    Text("Apple Health history covers the last 30 wake dates. You can log older nights by hand.")
                } else if model.healthReading?.sleepNights.isEmpty != false {
                    Text("Check that BodVod can read Sleep in Health. Wear your watch to bed and sync its app with Apple Health. For Garmin, open Garmin Connect and sync first.")
                } else if let read = model.healthReading?.readAt {
                    Text("Last read \(read.formatted(date: .abbreviated, time: .shortened))")
                }
                if connectionFailed {
                    Text("Couldn’t open Apple Health. Try again or check Health access in Settings.")
                }
                Button {
                    Task {
                        refreshing = true
                        if healthEnabled && !model.asksForNewHealthAccess {
                            await model.refreshHealth()
                        } else {
                            await model.connectAppleHealth()
                        }
                        connectionFailed = !model.usesAppleHealth
                        refreshing = false
                    }
                } label: {
                    if refreshing { ProgressView() }
                    else { Text(healthEnabled ? "Read again" : "Use Apple Health") }
                }
                .buttonStyle(.secondary)
                .disabled(refreshing)
            }
            .font(Theme.caption)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .card()
        }
    }
}
