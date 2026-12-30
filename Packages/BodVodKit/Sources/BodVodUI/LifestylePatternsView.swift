import BodVodCore
import SwiftUI

private extension LifestyleMetric {
    var label: String {
        switch self {
        case .sleep: "Sleep duration"
        case .hrv: "Sleeping HRV"
        case .restingHeartRate: "Resting heart rate"
        case .readiness: "Check-in"
        }
    }

    var description: String {
        switch self {
        case .sleep: "Sleep ending the following day, from your watch or manual log."
        case .hrv: "Average HRV (SDNN) during recorded sleep. Requires both sleep and HRV from Apple Health."
        case .restingHeartRate: "Average resting heart rate recorded in Apple Health the following day."
        case .readiness: "Your next-day check-in on Today, from 1 (wrecked) to 5 (great)."
        }
    }

    func format(_ value: Double) -> String {
        switch self {
        case .sleep: HealthSnapshot.duration(hours: value)
        case .hrv: "\(value.rounded().formatted()) ms"
        case .restingHeartRate: "\(value.formatted(.number.precision(.fractionLength(1)))) bpm"
        case .readiness: "\(value.formatted(.number.precision(.fractionLength(1)))) / 5"
        }
    }
}

struct LifestylePatternsView: View {
    @Environment(\.colorScheme) private var scheme
    let history: LifestyleHistory
    let logYesterday: () -> Void
    @State private var metric: LifestyleMetric = .sleep

    var body: some View {
        let comparisons = history.comparisons(for: metric)
        let minimum = HabitComparison.minimumPerGroup
        VStack(alignment: .leading, spacing: 10) {
            Text("Last 30 days").font(Theme.title)
            Picker("Compare habits with", selection: $metric) {
                ForEach(LifestyleMetric.allCases, id: \.self) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            Text(metric.description)
            Text("We compare Yes days with No days once each group has \(minimum) readings. Other factors can also explain a difference.")
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
        .font(Theme.caption)
        .card()
        if comparisons.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Label("Start with yesterday", systemImage: "square.and.pencil")
                    .font(Theme.headline)
                Text("Choose a habit you want to understand and log whether it happened. Check back as you collect more days.")
                    .font(Theme.body)
                Button("Log yesterday", action: logYesterday).buttonStyle(.primary)
            }
            .card()
        } else {
            ForEach(comparisons) { group in
                VStack(alignment: .leading, spacing: 12) {
                    Label(group.habit.displayName, systemImage: group.habit.symbol)
                        .font(Theme.headline)
                    if let averages = group.averages {
                        if metric == .sleep {
                            Text(sleepDifference(yes: averages.yes, no: averages.no))
                                .font(Theme.title)
                        }
                        LabeledContent("Yes (\(group.yesCount))", value: metric.format(averages.yes))
                        LabeledContent("No (\(group.noCount))", value: metric.format(averages.no))
                    } else {
                        HStack(spacing: 20) {
                            progress("Yes", count: group.yesCount)
                            progress("No", count: group.noCount)
                        }
                    }
                }
                .font(Theme.body)
                .card()
            }
        }
    }

    private func sleepDifference(yes: Double, no: Double) -> String {
        let minutes = Int((yes * 60).rounded() - (no * 60).rounded())
        if minutes == 0 { return "Same average sleep" }
        let duration = HealthSnapshot.duration(hours: Double(abs(minutes)) / 60)
        return "\(duration) \(minutes > 0 ? "more" : "less") sleep on average"
    }

    private func progress(_ label: String, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(label) · \(count) matched").font(Theme.caption)
            let minimum = HabitComparison.minimumPerGroup
            ProgressView(value: Double(min(count, minimum)), total: Double(minimum))
        }
        .accessibilityElement(children: .combine)
    }
}
