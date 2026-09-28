import BodVodCore
import SwiftUI

/// Saved routines, ready to start.
///
/// Shown where a workout begins rather than in Settings: a template is a way to start
/// training, not a preference.
struct TemplatesSection: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel

    @State private var confirmingDeletion: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(
                title: "Your routines",
                subtitle: model.templates.isEmpty
                    ? nil
                    : "Loads come from your current history, not from when you saved it"
            )

            if model.templates.isEmpty {
                Text(
                    "None yet. Build a workout, then save it as a routine to reuse — it "
                        + "keeps the exercises and sets, and works out the weights fresh "
                        + "each time."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(model.templatesForDisplay) { template in
                    row(template)
                    Divider().overlay(Theme.gridline.resolve(scheme))
                }
            }
        }
        .card(padding: 12)
    }

    private func row(_ template: WorkoutTemplate) -> some View {
        let unavailable = model.unavailableCount(in: template)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(template.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    Text(exerciseSummary(template))
                        .font(.caption2)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)

                if model.activeSession == nil {
                    Button("Start") {
                        Task { await model.startWorkout(from: template) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(unavailable == template.items.count)
                }

                if confirmingDeletion == template.id {
                    Button("Delete") {
                        Task {
                            await model.deleteTemplate(id: template.id)
                            confirmingDeletion = nil
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.statusCritical)
                    Button("Keep") { confirmingDeletion = nil }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Button {
                        confirmingDeletion = template.id
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    }
                    .buttonStyle(.plain)
                    .help("Delete this routine")
                }
            }

            // A routine can rot — you sell a bench, you injure a shoulder. Saying so
            // beats silently handing back a shorter workout than the name implies.
            if unavailable == template.items.count {
                Text("None of these are available with your current equipment or exclusions.")
                    .font(.caption2)
                    .foregroundStyle(Theme.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            } else if unavailable > 0 {
                Text(
                    "\(unavailable) of \(template.items.count) unavailable right now — "
                        + "they will be skipped."
                )
                .font(.caption2)
                .foregroundStyle(Theme.statusWarning)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private func exerciseSummary(_ template: WorkoutTemplate) -> String {
        let names = template.exerciseIDs.compactMap { model.catalog.exercise(id: $0)?.name }
        let sets = template.items.reduce(0) { $0 + $1.sets }
        let head = names.prefix(3).joined(separator: ", ")
        let tail = names.count > 3 ? " +\(names.count - 3) more" : ""
        return "\(template.items.count) exercises · \(sets) sets — \(head)\(tail)"
    }
}

/// Saving a workout as a routine: the one in progress, or `session` from history.
struct SaveAsTemplateControl: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    /// A logged workout to save instead of the one in progress.
    var session: WorkoutSession?

    @State private var isNaming = false
    @State private var name = ""
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if saved {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.statusGood)
                    Text("Saved as a routine.")
                        .font(.caption2)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                }
            } else if isNaming {
                Text("Name this routine")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(
                    "It keeps the exercises and how many sets you did — not the weights. "
                        + "Those are worked out from your history each time you use it, so "
                        + "the routine gets harder as you do."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)

                TextField("Push day", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                HStack(spacing: 8) {
                    Button("Save") {
                        Task {
                            let ok: Bool
                            if let session {
                                ok = await model.saveAsTemplate(session, named: name)
                            } else {
                                ok = await model.saveActiveWorkoutAsTemplate(named: name)
                            }
                            saved = ok
                            isNaming = false
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)

                    Button("Cancel") { isNaming = false }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            } else {
                Button {
                    name = session?.title ?? model.activeSession?.title ?? ""
                    isNaming = true
                } label: {
                    Label("Save as a routine", systemImage: "bookmark")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }
}
