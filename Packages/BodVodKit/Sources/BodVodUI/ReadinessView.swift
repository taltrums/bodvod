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
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                InfoButton(topic: .readiness)
            }
            Text(
                "If today feels different from what your log shows, say so and the "
                    + "plan adjusts. Skipping it is fine."
            )
            .font(Theme.caption)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)

            if let suggestion = model.todayHealthReadiness {
                HealthReadinessHint(suggestion: suggestion)
            }

            Button("Check in") {
                // Starts on Apple Health's suggestion, when there is one, to confirm
                // or change.
                feeling = model.todayHealthReadiness?.feeling ?? 3
                isRestDay = false
                isEditing = true
            }
            .buttonStyle(.secondary)
        }
    }

    // MARK: Filing

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                Text("How do you feel today?")
                    .font(Theme.headline)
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
                        VStack(spacing: 4) {
                            Image(systemName: candidate.symbolName)
                                .font(.system(size: 18))
                            Text(candidate.displayName)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(
                        feeling == value
                            ? Theme.accentInk.resolve(scheme)
                            : Theme.inkMuted.resolve(scheme)
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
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
                .buttonStyle(.primaryCompact)

                Button("Cancel") { isEditing = false }
                    .buttonStyle(.secondary)
            }
        }
    }

    // MARK: Already filed

    private func filed(_ report: ReadinessReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: report.symbolName)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.accentInk.resolve(scheme))
                Text("Today: \(report.displayName.lowercased())")
                    .font(Theme.headline)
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
                .buttonStyle(.secondary)

                Button("Clear") { Task { await model.clearReadiness() } }
                    .buttonStyle(.secondary)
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
                    "BodVod knows nothing about your medical history, and only reads Apple "
                        + "Health if you turn it on. Not medical advice."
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

                bullet("It reads health data only if you ask.", "Without Apple Health, "
                    + "recovery is estimated from the sets you log and the \"how do you feel\" "
                    + "check-in. With it turned on in Settings, sleep, HRV, resting heart rate "
                    + "and other workouts shade that estimate. They are read on the phone and "
                    + "never saved or sent.")
                bullet("It knows nothing about medical conditions.", "There is no data "
                    + "source that could tell it a movement is contraindicated for you. If "
                    + "something is off-limits, rule out the exercise or the muscle in "
                    + "Settings → Injuries and limits — it will then never be offered.")
                bullet("Its numbers are general estimates.", "Recovery half-lives and "
                    + "volume landmarks are general starting points. They describe "
                    + "people in general, not you specifically, which is why they are all "
                    + "adjustable.")

                Text(
                    "This is not medical advice, and training carries a risk of injury. "
                        + "Use your own judgement, and speak to a qualified professional "
                        + "where it matters."
                )
                .font(.caption2)
                .foregroundStyle(Theme.statusInk(Theme.statusWarning, scheme))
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
