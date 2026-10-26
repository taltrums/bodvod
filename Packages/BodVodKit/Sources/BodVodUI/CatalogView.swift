import BodVodCore
import SwiftUI

/// The exercise library: 193 hand-tagged movements, searchable and filtered by
/// what you actually own.
public struct CatalogView: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var query = ""
    @State private var region: BodyRegion?
    @State private var onlyAvailable = true
    @State private var selectedGuide: Exercise?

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
        // ExerciseCatalog keeps the full list alphabetical, and search results
        // already carry their prefix-match ranking. Filtering preserves either order.
        return found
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
                            selectedGuide = exercise
                        } label: {
                            ExerciseRow(
                                exercise: exercise,
                                isExcluded: model.isExcluded(exerciseID: exercise.id)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens setup and form guidance")
                    }
                }
            }
            .padding(Theme.gutter)
        }
        .background(Theme.plane.resolve(scheme))
        .navigationTitle("Exercises")
        .searchable(text: $query, prompt: "Search names and aliases")
        .sheet(item: $selectedGuide) { exercise in
            ExerciseGuideSheet(exercise: exercise)
        }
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
                        .tint(region == nil ? Theme.accentInk.resolve(scheme)
                                          : Theme.inkMuted.resolve(scheme))
                    ForEach(BodyRegion.allCases, id: \.self) { candidate in
                        Button(candidate.displayName) { region = candidate }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(region == candidate ? Theme.accentInk.resolve(scheme)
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
    /// Ruled out in Settings or from its guide: still browsable, never suggested.
    var isExcluded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(exercise.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 8)
                if isExcluded {
                    StatusChip(
                        text: "Ruled out",
                        tint: Theme.inkMuted.resolve(scheme),
                        symbolName: "hand.raised"
                    )
                }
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

            HStack(spacing: 5) {
                Image(systemName: "book.pages")
                Text("Form guide")
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(Theme.accentInk.resolve(scheme))
            .padding(.top, 1)
        }
        .card(padding: 10)
        .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
    }
}
