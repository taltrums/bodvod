import BodVodCore
import SwiftUI

/// This week at the top of Today: the date, the seven days with what was trained and
/// what is planned, and the way into the schedule. Today and the days after it open the
/// plan-a-day sheet; days gone by only show what you logged.
struct WeekStrip: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var model: AppModel
    /// Plan a day from today on.
    let onPlan: (CalendarDay) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(model.asOf, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(Theme.caption.weight(.medium))
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                Spacer(minLength: 8)
                scheduleLink
            }
            // Seven columns don't fit the largest text sizes. The schedule lists the days.
            if !typeSize.isAccessibilitySize {
                week
            }
        }
    }

    private var scheduleLink: some View {
        NavigationLink {
            SettingsDetailPage("Schedule") { ScheduleView(model: model) }
        } label: {
            HStack(spacing: 2) {
                Text(model.schedule.isEmpty ? "Plan your week" : "Schedule")
                    .font(Theme.caption.weight(.semibold))
                Image(systemName: "chevron.right")
                    .scaledFont(11, weight: .semibold)
            }
            .foregroundStyle(Theme.accentInk.resolve(scheme))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var week: some View {
        let today = model.today
        let counts = model.workoutCountsByDay
        let calendar = Calendar.current
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        let days = TrainingSchedule.days(ofWeekContaining: today, firstWeekday: calendar.firstWeekday)
        return HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                let status = model.status(of: day, counts: counts)
                WeekStripDay(
                    day: day,
                    letter: ScheduleView.symbol(letters, day.weekday),
                    status: status,
                    isToday: day == today,
                    plan: day >= today && !status.isTrained ? { onPlan(day) } : nil
                )
            }
        }
    }
}

/// One day of ``WeekStrip``: its letter, its date, and the calendar's mark for what
/// happened or is planned. Today has a ring.
private struct WeekStripDay: View {
    @Environment(\.colorScheme) private var scheme
    let day: CalendarDay
    let letter: String
    let status: DayStatus
    let isToday: Bool
    /// `nil` for a day gone by, or already trained, which there is nothing left to plan for.
    let plan: (() -> Void)?

    var body: some View {
        Group {
            if let plan {
                Button(action: plan) { content }
                    .buttonStyle(.plain)
                    .accessibilityHint("Plans this day")
            } else {
                content
                    .accessibilityElement(children: .ignore)
            }
        }
        .accessibilityLabel(
            day.formatted(.dateTime.weekday(.wide).day().month(.wide)) + (isToday ? ", today" : "")
        )
        .accessibilityValue(status.words ?? "")
    }

    private var content: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(spacing: 2) {
            Text(letter)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            Text(day.day, format: .number)
                .scaledFont(15, weight: isToday ? .bold : .regular)
                .monospacedDigit()
                .foregroundStyle(
                    isToday ? Theme.accentInk.resolve(scheme) : Theme.inkPrimary.resolve(scheme)
                )
            // Always there, so a day with nothing on it keeps the same height.
            Image(systemName: status.symbolName ?? "circle")
                .scaledFont(10, weight: .semibold)
                .foregroundStyle(status.tint(scheme))
                .opacity(status.symbolName == nil ? 0 : 1)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .overlay(shape.strokeBorder(isToday ? Theme.accent.resolve(scheme) : .clear, lineWidth: 1.5))
        .contentShape(shape)
    }
}
