import BodVodCore
import SwiftUI

/// The one place you tell the app something it cannot work out for itself.
///
/// Sits above the plan because it changes the plan. One question, five answers, never
/// required — leaving it blank means "no information", which the model treats as
/// neutral rather than as bad news.
struct ReadinessRow: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel

    @State private var isEditing = false
    @State private var feeling = 3
    @State private var isRestDay = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let report = model.todayReadiness, !isEditing {
                filed(report)
            } else if isEditing {
                editor
            } else {
                prompt
            }
        }
        .card(padding: 12)
    }

    // MARK: Not asked yet

    private var prompt: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                Text("How do you feel today?")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                InfoButton(topic: .readiness)
            }
            Text(
                "The app can only see what you lifted. It has no idea whether you slept, "
                    + "or whether you are coming down with something — so if today is "
                    + "different, say so and the plan will account for it."
            )
            .font(.caption2)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)

            Button("Tell it") {
                feeling = 3
                isRestDay = false
                isEditing = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    // MARK: Filing

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                Text("How do you feel today?")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                InfoButton(topic: .readiness)
            }

            // Five discrete choices rather than a slider: "wrecked" and "rough" are
            // different answers, not different points on a continuum, and a labelled
            // button says what it means without needing a legend.
            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { value in
                    let candidate = ReadinessReport(day: model.asOf, feeling: value)
                    Button {
                        feeling = value
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: candidate.symbolName)
                                .font(.system(size: 13))
                            Text(candidate.displayName)
                                .font(.system(size: 9))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(
                        feeling == value
                            ? Theme.accent.resolve(scheme)
                            : Theme.inkMuted.resolve(scheme)
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(
                                feeling == value
                                    ? Theme.accent.resolve(scheme).opacity(0.12)
                                    : Theme.surfaceRaised.resolve(scheme)
                            )
                    )
                }
            }

            Toggle("Rest day — don't plan a workout", isOn: $isRestDay)
                .font(.caption)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))

            HStack(spacing: 8) {
                Button("Save") {
                    Task {
                        await model.recordReadiness(feeling: feeling, isRestDay: isRestDay)
                        isEditing = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Cancel") { isEditing = false }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    // MARK: Already filed

    private func filed(_ report: ReadinessReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: report.symbolName)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.accent.resolve(scheme))
                Text("Today: \(report.displayName.lowercased())")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                if report.isRestDay {
                    StatusChip(
                        text: "Rest day", tint: Theme.statusWarning, symbolName: "moon.zzz"
                    )
                }
                Spacer(minLength: 8)
            }

            // Say what the report actually did, rather than just acknowledging it.
            if report.isRestDay {
                Text("No workout planned. Recovery still updates as your last sessions decay.")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            } else if report.workingSetReduction > 0 {
                let count = report.workingSetReduction
                Text(
                    "Today's plan removes up to \(count) working set\(count == 1 ? "" : "s") "
                        + "per lift, keeping at least one. Fatigue is also treated as "
                        + "\(Int((report.fatigueMultiplier - 1) * 100))% higher than your "
                        + "log alone suggests."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            } else if report.fatigueMultiplier > 1 {
                Text(
                    "Fatigue is being treated as "
                        + "\(Int((report.fatigueMultiplier - 1) * 100))% higher than your "
                        + "log alone suggests, so today's plan leans on what is freshest."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            } else if report.fatigueMultiplier < 1 {
                Text(
                    "Fatigue is being treated as "
                        + "\(Int((1 - report.fatigueMultiplier) * 100))% lower than your log "
                        + "alone suggests."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button("Change") {
                    feeling = report.feeling
                    isRestDay = report.isRestDay
                    isEditing = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Clear") { Task { await model.clearReadiness() } }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }
}

/// What the app does not know about you.
///
/// Stated in the interface, not only in the licence. Someone reading `LICENSE` before
/// their first workout is not who this is for — it needs to sit where the loads are
/// being prescribed.
struct LimitationsNotice: View {
    @Environment(\.colorScheme) private var scheme
    var isCompact = false

    var body: some View {
        if isCompact {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                Text(
                    "BodVod knows nothing about your health, sleep, or medical history — "
                        + "only what you have logged. Not medical advice."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("What this app does not know")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))

                bullet("It reads no health data.", "No Apple Health, no sleep, no resting "
                    + "heart rate, no HRV. Recovery is inferred from the sets you log and "
                    + "the one \"how do you feel\" report — nothing is measured about your body.")
                bullet("It knows nothing about medical conditions.", "There is no data "
                    + "source that could tell it a movement is contraindicated for you. If "
                    + "something is off-limits, rule out the exercise or the muscle in "
                    + "Settings → Injuries and limits — it will then never be offered.")
                bullet("Its numbers are population estimates.", "Recovery half-lives and "
                    + "volume landmarks come from the strength literature. They describe "
                    + "people in general, not you specifically, which is why they are all "
                    + "adjustable.")

                Text(
                    "This is not medical advice, and training carries a risk of injury. "
                        + "Use your own judgement, and speak to a qualified professional "
                        + "where it matters."
                )
                .font(.caption2)
                .foregroundStyle(Theme.statusWarning)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            }
            .card(padding: 12)
        }
    }

    private func bullet(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            Text(body)
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
