import BodVodCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// An original, illustrative front/back anatomy map. It encodes the model's
/// muscle groups, not a scan, injury location, or measurement of anyone's body.
struct AnatomyMap: View {
    @Environment(\.colorScheme) private var scheme
    let colors: [Muscle: Color]
    var selected: Muscle? = nil
    var figureHeight: CGFloat = 190

    var body: some View {
        HStack(spacing: 12) {
            figure(.front, label: "Front")
            figure(.back, label: "Back")
        }
        .frame(maxWidth: .infinity)
        // The adjacent legend, muscle grid and labels expose the actual information.
        .accessibilityHidden(true)
    }

    private func figure(_ side: AnatomySide, label: String) -> some View {
        VStack(spacing: 4) {
            ZStack {
                side.image
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                Canvas { context, size in
                    for region in side.regions {
                        let path = region.path(in: size)
                        if let color = colors[region.muscle] {
                            context.fill(path, with: .color(color.opacity(0.82)))
                        }
                    }
                }
                .blendMode(.color)
                Canvas { context, size in
                    guard let selected else { return }
                    for region in side.regions where region.muscle == selected {
                        context.stroke(
                            region.path(in: size),
                            with: .color(Theme.inkPrimary.resolve(scheme).opacity(0.92)),
                            style: StrokeStyle(lineWidth: 1.2, lineJoin: .round)
                        )
                    }
                }
            }
            .compositingGroup()
            .frame(width: figureHeight * 2 / 3, height: figureHeight)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
        .frame(maxWidth: .infinity)
    }
}

extension AppModel {
    /// The real active exercise list, including swaps and freestyle additions;
    /// otherwise the generated quest. No new stored state.
    var questExercises: [Exercise] {
        if let activeSession {
            return activeSession.entries.compactMap { catalog.exercise(id: $0.exerciseID) }
        }
        return plan.map(\.exercise)
    }

    var questMuscleFocus: Set<BodyRegion> {
        Set(questExercises.flatMap { $0.primaryMuscles.map(\.region) })
    }
}

/// Color-coded training goals. Primary muscles take precedence when an exercise
/// in the same plan uses one of them as a secondary muscle.
struct TrainingAnatomy: View {
    @Environment(\.colorScheme) private var scheme
    let exercises: [Exercise]
    var figureHeight: CGFloat = 135

    private var primary: Set<Muscle> { Set(exercises.flatMap(\.primaryMuscles)) }
    private var secondary: Set<Muscle> {
        Set(exercises.flatMap(\.secondaryMuscles)).subtracting(primary)
    }
    private var colors: [Muscle: Color] {
        var result = Dictionary(uniqueKeysWithValues: secondary.map { ($0, Theme.statusWarning) })
        for muscle in primary { result[muscle] = Theme.statusCritical }
        return result
    }

    var body: some View {
        if !colors.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Muscles targeted")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                AnatomyMap(colors: colors, figureHeight: figureHeight)
                HStack(spacing: 12) {
                    key("Primary", color: Theme.statusCritical)
                    if !secondary.isEmpty { key("Secondary", color: Theme.statusWarning) }
                }
                muscleNames("Primary", muscles: primary)
                if !secondary.isEmpty { muscleNames("Secondary", muscles: secondary) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Muscles targeted. Primary: "
                + primary.map(\.displayName).sorted().joined(separator: ", ")
                + (secondary.isEmpty ? "" : ". Secondary: "
                    + secondary.map(\.displayName).sorted().joined(separator: ", ")))
        }
    }

    private func muscleNames(_ label: String, muscles: Set<Muscle>) -> some View {
        Text(label + ": " + Muscle.displayOrdered.filter { muscles.contains($0) }
            .map(\.displayName).joined(separator: " · "))
            .font(.caption2)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func key(_ title: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.caption2)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
    }
}

/// Every exercise in the workout has the same map as its form guide, but
/// logging remains compact when the lifter doesn't need the visual.
struct ExerciseAnatomyDisclosure: View {
    @Environment(\.colorScheme) private var scheme
    let exercise: Exercise
    @State var expanded: Bool

    init(exercise: Exercise, initiallyExpanded: Bool = false) {
        self.exercise = exercise
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        if !exercise.primaryMuscles.isEmpty || !exercise.secondaryMuscles.isEmpty {
            DisclosureGroup(isExpanded: $expanded) {
                TrainingAnatomy(exercises: [exercise], figureHeight: 115)
                    .padding(.top, 8)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Muscle map", systemImage: "figure.stand")
                        .font(Theme.caption.weight(.semibold))
                        .foregroundStyle(Theme.accentInk.resolve(scheme))
                    if !expanded {
                        if !exercise.primaryMuscles.isEmpty {
                            Text("Primary: " + exercise.primaryMuscles.map(\.displayName).joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        }
                        if !exercise.secondaryMuscles.isEmpty {
                            Text("Secondary: " + exercise.secondaryMuscles.map(\.displayName).joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        }
                    }
                }
            }
        }
    }
}

private enum AnatomySide: Equatable, Sendable {
    case front, back

    @MainActor var image: Image { self == .front ? Self.frontImage : Self.backImage }

    @MainActor private static let frontImage = load("front")
    @MainActor private static let backImage = load("back")

    @MainActor private static func load(_ name: String) -> Image {
        guard let url = Bundle.module.url(
            forResource: name, withExtension: "png", subdirectory: "Anatomy"
        ) else { return Image(systemName: "figure.stand") }
        #if canImport(UIKit)
        if let image = UIImage(contentsOfFile: url.path) { return Image(uiImage: image) }
        #elseif canImport(AppKit)
        if let image = NSImage(contentsOf: url) { return Image(nsImage: image) }
        #endif
        return Image(systemName: "figure.stand")
    }

    /// Regions are hand-aligned with the two 1024 × 1536 illustrations. These are
    /// intentionally coarse and bilateral: the recovery engine has no left/right
    /// or sub-muscle spatial precision.
    var regions: [AnatomyRegion] { self == .front ? Self.frontRegions : Self.backRegions }

    private static func pair(_ muscle: Muscle, _ points: [CGPoint]) -> [AnatomyRegion] {
        [
            AnatomyRegion(muscle: muscle, points: points),
            AnatomyRegion(muscle: muscle, points: points.map { CGPoint(x: 1024 - $0.x, y: $0.y) }),
        ]
    }

    private static func points(_ coordinates: [(CGFloat, CGFloat)]) -> [CGPoint] {
        coordinates.map { CGPoint(x: $0.0, y: $0.1) }
    }

    private static func both(_ muscle: Muscle, _ coordinates: [(CGFloat, CGFloat)]) -> [AnatomyRegion] {
        pair(muscle, points(coordinates))
    }

    private static let frontRegions: [AnatomyRegion] = {
        var result: [AnatomyRegion] = []
        result += both(.neck, [(458,184),(475,220),(506,264),(487,269),(462,254),(450,226)])
        result += both(.traps, [(452,210),(460,255),(432,265),(375,261),(418,235)])
        result += both(.sideDelts, [(305,270),(341,260),(358,282),(320,333),(294,393),(281,357),(284,315)])
        result += both(.frontDelts, [(354,268),(397,271),(367,301),(343,347),(306,378),(319,332)])
        result += both(.upperChest, [(412,281),(458,269),(502,281),(507,333),(462,325),(387,334),(359,345)])
        result += both(.chest, [(365,344),(408,326),(500,336),(507,378),(474,404),(427,408),(389,389),(364,367)])
        result += both(.biceps, [(350,357),(362,385),(350,432),(322,482),(285,512),(269,490),(282,436),(308,391)])
        result += both(.forearms, [(269,492),(305,513),(278,566),(239,620),(175,689),(149,685),(188,627),(205,570),(235,520)])
        result += both(.abs, [(480,407),(508,405),(508,670),(476,677),(456,618),(447,544),(446,475),(453,437)])
        result += both(.obliques, [(385,397),(441,435),(446,503),(460,578),(474,643),(437,627),(392,589),(392,529),(404,477)])
        result += both(.abductors, [(400,609),(425,644),(408,688),(377,741),(360,729),(374,661)])
        result += both(.quads, [(402,676),(430,702),(451,791),(455,890),(435,979),(414,1001),(392,969),(364,918),(346,858),(357,775)])
        result += both(.adductors, [(445,706),(489,762),(496,811),(469,902),(451,956),(442,877),(449,821),(433,741)])
        result += both(.calves, [(371,1061),(397,1082),(428,1110),(439,1181),(421,1234),(401,1294),(384,1260),(356,1220),(343,1150)])
        return result
    }()

    private static let backRegions: [AnatomyRegion] = {
        var result: [AnatomyRegion] = []
        result += both(.neck, [(467,139),(505,130),(507,210),(482,204),(465,185)])
        result += both(.traps, [(474,193),(505,207),(507,304),(477,288),(448,269),(392,251),(442,224)])
        result += both(.rearDelts, [(365,261),(407,274),(421,296),(381,320),(337,334),(289,359),(284,328),(297,298),(324,275)])
        result += both(.upperBack, [(422,286),(462,313),(504,339),(508,438),(485,471),(461,414),(440,367),(398,340)])
        result += both(.lats, [(357,356),(398,382),(442,371),(478,419),(492,469),(463,529),(427,543),(397,489),(371,434)])
        result += both(.lowerBack, [(490,465),(507,451),(507,644),(470,607),(449,565),(469,517)])
        result += both(.triceps, [(353,337),(356,376),(339,423),(303,470),(269,494),(243,480),(260,413),(292,371)])
        result += both(.forearms, [(241,469),(282,495),(252,543),(205,594),(145,656),(116,659),(134,617),(166,564),(199,515)])
        result += both(.abductors, [(395,591),(453,602),(469,629),(423,656),(393,691),(375,674),(378,623)])
        result += both(.glutes, [(447,626),(485,647),(507,699),(504,750),(466,771),(418,772),(386,747),(384,698),(410,659)])
        result += both(.hamstrings, [(403,774),(450,774),(473,806),(474,867),(447,938),(431,995),(407,1009),(392,982),(365,932),(349,849),(365,796)])
        result += both(.calves, [(375,1046),(414,1041),(438,1096),(446,1158),(430,1204),(409,1224),(383,1241),(361,1206),(338,1162),(343,1103)])
        return result
    }()
}

private struct AnatomyRegion: Sendable {
    let muscle: Muscle
    let points: [CGPoint]

    func path(in size: CGSize) -> Path {
        let scaled = points.map { CGPoint(x: $0.x * size.width / 1024, y: $0.y * size.height / 1536) }
        guard let first = scaled.first, let last = scaled.last, scaled.count > 2 else { return Path() }
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
        var path = Path()
        path.move(to: mid(last, first))
        for index in scaled.indices {
            let next = scaled[(index + 1) % scaled.count]
            path.addQuadCurve(to: mid(scaled[index], next), control: scaled[index])
        }
        path.closeSubpath()
        return path
    }
}
