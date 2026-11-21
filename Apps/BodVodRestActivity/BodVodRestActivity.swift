import ActivityKit
import BodVodLiveActivity
import SwiftUI
import WidgetKit

/// Draws the rest between sets on the Lock Screen and in the Dynamic Island. The app
/// starts and updates it; see `RestLiveActivity` in BodVodUI.
@main
struct BodVodRestActivityBundle: WidgetBundle {
    var body: some Widget {
        RestActivityWidget()
    }
}

/// Midnight's colours, fixed rather than following the theme: the Lock Screen and the
/// Dynamic Island are dark whatever the app looks like, and these are checked for
/// contrast on that dark surface.
private enum RestColors {
    static let surface = Color(red: 0x0E / 255, green: 0x11 / 255, blue: 0x16 / 255)
    static let ink = Color(red: 0xF3 / 255, green: 0xF6 / 255, blue: 0xFA / 255)
    static let inkSecondary = Color(red: 0xA6 / 255, green: 0xB0 / 255, blue: 0xBF / 255)
    static let accent = Color(red: 0x6D / 255, green: 0xA7 / 255, blue: 0xEC / 255)
    static let done = Color(red: 0x0C / 255, green: 0xA3 / 255, blue: 0x0C / 255)
}

struct RestActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            RestLockScreenView(state: context.state, isOver: context.isStale)
                // A tap opens the workout in BodVod.
                .widgetURL(RestActivityLink.url)
                .activityBackgroundTint(RestColors.surface)
                .activitySystemActionForegroundColor(RestColors.ink)
        } dynamicIsland: { context in
            let state = context.state
            let isOver = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    RestLabel(isOver: isOver)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RestCountdown(state: state, isOver: isOver)
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        RestBar(state: state, isOver: isOver)
                        if let next = state.next {
                            NextSet(text: next)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: isOver ? "checkmark" : "timer")
                    .foregroundStyle(isOver ? RestColors.done : RestColors.accent)
            } compactTrailing: {
                RestCountdown(state: state, isOver: isOver)
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .frame(maxWidth: 48)
            } minimal: {
                if isOver {
                    Image(systemName: "checkmark")
                        .foregroundStyle(RestColors.done)
                } else {
                    ProgressView(timerInterval: state.interval, countsDown: true) {
                        EmptyView()
                    } currentValueLabel: {
                        Image(systemName: "timer")
                    }
                    .progressViewStyle(.circular)
                    .tint(RestColors.accent)
                }
            }
            .widgetURL(RestActivityLink.url)
            .keylineTint(RestColors.accent)
        }
    }
}

private struct RestLockScreenView: View {
    let state: RestActivityAttributes.ContentState
    let isOver: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                RestLabel(isOver: isOver)
                Spacer()
                RestCountdown(state: state, isOver: isOver)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
            }
            RestBar(state: state, isOver: isOver)
            if let next = state.next {
                NextSet(text: next)
            }
        }
        .padding(16)
    }
}

private struct RestLabel: View {
    let isOver: Bool

    var body: some View {
        Label(isOver ? "Rest done" : "Rest", systemImage: isOver ? "checkmark" : "timer")
            .font(.system(.headline, design: .rounded))
            .foregroundStyle(isOver ? RestColors.done : RestColors.ink)
    }
}

/// Counts down by itself: the system moves it each second, with no app running.
private struct RestCountdown: View {
    let state: RestActivityAttributes.ContentState
    let isOver: Bool

    var body: some View {
        Group {
            if isOver {
                Text("0:00")
            } else {
                Text(timerInterval: state.interval, countsDown: true)
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .foregroundStyle(isOver ? RestColors.done : RestColors.ink)
    }
}

private struct RestBar: View {
    let state: RestActivityAttributes.ContentState
    let isOver: Bool

    var body: some View {
        Group {
            if isOver {
                ProgressView(value: 1)
            } else {
                ProgressView(timerInterval: state.interval, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            }
        }
        .progressViewStyle(.linear)
        .tint(isOver ? RestColors.done : RestColors.accent)
        .labelsHidden()
    }
}

private struct NextSet: View {
    let text: String

    var body: some View {
        Text("Next: \(text)")
            .font(.system(.subheadline, design: .rounded))
            .foregroundStyle(RestColors.inkSecondary)
            .lineLimit(1)
    }
}
