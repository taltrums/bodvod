import BodVodCore
import SwiftUI

/// The exercise library: 177 hand-tagged movements, searchable and filtered by
/// what you actually own.
public struct CatalogView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var query = ""
    @State private var region: BodyRegion?
    @State private var onlyAvailable = true
    @State private var selected: Exercise?

    public init(model: AppModel) {
        self.model = model
    }

    private var results: [Exercise] {
        var found = query.isEmpty ? model.catalog.exercises : model.catalog.search(query)
        if onlyAvailable {
            found = found.filter { $0.isAvailable(with: model.profile.equipment.available) }
        }
        if let region {
            found = found.filter { $0.regions.contains(region) }
        }
        return found.sorted { $0.name < $1.name }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gutter) {
                SectionHeader(
                    title: "\(results.count) of \(model.catalog.count) exercises",
                    subtitle: "Equipment is a requirement set, so a bench press needs a "
                        + "bar *and* a bench"
                )
                controls
                LazyVStack(spacing: 6) {
                    ForEach(results, id: \.id) { exercise in
                        Button {
                            selected = selected?.id == exercise.id ? nil : exercise
                        } label: {
                            ExerciseRow(
                                exercise: exercise,
                                isExpanded: selected?.id == exercise.id,
                                units: model.profile.units
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Exercises")
        .searchable(text: $query, prompt: "Search names and aliases")
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Only what I can do with my equipment", isOn: $onlyAvailable)
                .font(.caption)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button("All") { region = nil }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(region == nil ? Theme.inkPrimary.resolve(scheme)
                                            : Theme.inkMuted.resolve(scheme))
                    ForEach(BodyRegion.allCases, id: \.self) { candidate in
                        Button(candidate.displayName) { region = candidate }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(region == candidate ? Theme.inkPrimary.resolve(scheme)
                                                      : Theme.inkMuted.resolve(scheme))
                    }
                }
            }
        }
    }
}

struct ExerciseRow: View {
    @Environment(\.colorScheme) private var scheme
    let exercise: Exercise
    let isExpanded: Bool
    let units: UnitSystem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(exercise.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 8)
                Text(exercise.pattern.displayName)
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }

            Text(
                exercise.primaryMuscles.map(\.displayName).joined(separator: ", ")
                    + (exercise.secondaryMuscles.isEmpty
                        ? ""
                        : " · " + exercise.secondaryMuscles.map(\.displayName).joined(separator: ", "))
            )
            .font(.caption2)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)

            if isExpanded {
                Divider().overlay(Theme.gridline.resolve(scheme))
                VStack(alignment: .leading, spacing: 4) {
                    detail("Equipment", exercise.equipment.map(\.displayName).sorted()
                        .joined(separator: ", "))
                    detail("Rep range", exercise.suitableRepRange.description)
                    detail("Rest", "\(exercise.defaultRestSeconds)s")
                    detail("Skill", exercise.skill.rawValue.capitalized)
                    detail(
                        "Systemic cost",
                        exercise.systemicCost.formatted(.number.precision(.fractionLength(2)))
                    )
                    detail(
                        "Stim-to-fatigue",
                        exercise.stimulusToFatigue.formatted(.number.precision(.fractionLength(2)))
                    )
                    if !exercise.jointStress.isEmpty {
                        detail(
                            "Joint stress",
                            exercise.jointStress
                                .sorted { $0.value > $1.value }
                                .map { "\($0.key.displayName) "
                                    + "\($0.value.formatted(.number.precision(.fractionLength(2))))" }
                                .joined(separator: ", ")
                        )
                    }
                    if !exercise.cues.isEmpty {
                        detail("Setup", exercise.cues.setup)
                        detail("Execution", exercise.cues.execution)
                        detail("Mistake", exercise.cues.mistake)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface.resolve(scheme))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Theme.gridline.resolve(scheme), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func detail(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(width: 88, alignment: .leading)
            Text(value)
                .font(.caption2)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
