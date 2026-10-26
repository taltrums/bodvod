import BodVodCore
import SwiftUI

// The character on Today. It grows slowly with steady training and eases off slowly
// when training stops, following `TrainingFormModel`. Every character is drawn here
// in code, from a handful of shapes whose sizes follow the level, so it changes
// smoothly through every step in between rather than swapping pictures.
//
// The names and designs are our own. The wording around it says it reflects the log,
// never that it shows your body.

/// The characters you can pick in Settings. Not tied to the gender answer.
public enum TrainingCharacter: String, CaseIterable, Identifiable, Sendable {
    case kai
    case mira
    case ember
    case pebble

    /// Where the choice is kept. Raw values are stored, so **never rename a case's
    /// raw value**; an unknown one falls back to Kai.
    public static let storageKey = "trainingCharacter"
    /// Whether Today shows the character. On unless turned off.
    public static let shownKey = "trainingCharacter.shown"

    public var id: String { rawValue }

    init(stored: String) {
        self = TrainingCharacter(rawValue: stored) ?? .kai
    }

    var name: String {
        switch self {
        case .kai: "Kai"
        case .mira: "Mira"
        case .ember: "Ember"
        case .pebble: "Pebble"
        }
    }

    var blurb: String {
        switch self {
        case .kai: "Broadens through the shoulders."
        case .mira: "Gets stronger and steadier."
        case .ember: "A small flame that burns taller."
        case .pebble: "A stone that grows crystals."
        }
    }
}

extension AppModel {
    /// How far along the character is, from the workouts logged so far.
    var trainingForm: TrainingForm {
        TrainingFormModel.form(sessions: sessions, daysPerWeek: profile.daysPerWeek, asOf: asOf)
    }
}

// MARK: - Drawing

/// One character at one level, 0...1.
struct CharacterFigure: View {
    @Environment(\.colorScheme) private var scheme
    let character: TrainingCharacter
    let level: Double

    var body: some View {
        let t = min(max(level, 0), 1)
        let glow = Theme.system.resolve(scheme)
        let fill = Theme.accentBright.resolve(scheme)
        let trim = Theme.surfaceRaised.resolve(scheme)
        let character = character
        return Canvas { context, size in
            context.scaleBy(x: size.width / FigurePainter.width, y: size.height / FigurePainter.height)
            let painter = FigurePainter(context: context)
            switch character {
            case .kai:
                painter.human(t, isMira: false, body: fill, trim: trim, glow: glow)
            case .mira:
                painter.human(t, isMira: true, body: fill, trim: trim, glow: glow)
            case .ember:
                painter.ember(t)
            case .pebble:
                painter.pebble(t)
            }
        }
        .aspectRatio(FigurePainter.width / FigurePainter.height, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Draws in a 100 × 140 box, feet at the bottom.
private struct FigurePainter {
    static let width: CGFloat = 100
    static let height: CGFloat = 140

    let context: GraphicsContext

    // MARK: Shapes

    private func capsule(
        _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, width: Double, _ color: Color
    ) {
        var path = Path()
        path.move(to: CGPoint(x: x1, y: y1))
        path.addLine(to: CGPoint(x: x2, y: y2))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    private func ellipse(
        _ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ color: Color,
        opacity: Double = 1
    ) {
        let rect = CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)
        context.fill(Path(ellipseIn: rect), with: .color(color.opacity(opacity)))
    }

    private func shape(_ color: Color, opacity: Double = 1, _ build: (inout Path) -> Void) {
        var path = Path()
        build(&path)
        path.closeSubpath()
        context.fill(path, with: .color(color.opacity(opacity)))
    }

    private func aura(_ cx: Double, _ cy: Double, radius: Double, _ color: Color, opacity: Double) {
        let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
        context.fill(
            Path(ellipseIn: rect),
            with: .radialGradient(
                Gradient(colors: [color.opacity(opacity), color.opacity(0)]),
                center: CGPoint(x: cx, y: cy),
                startRadius: 0,
                endRadius: radius
            )
        )
    }

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    private static func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x, y: y)
    }

    // MARK: Kai and Mira

    /// A standing figure. Shoulders, arms and legs fill out as `t` rises, and the
    /// aura behind it brightens.
    func human(_ t: Double, isMira: Bool, body: Color, trim: Color, glow: Color) {
        let lerp = Self.lerp
        let p = Self.point
        aura(50, 72, radius: lerp(40, 62, t), glow, opacity: lerp(0.15, 0.55, t))

        let shoulder = isMira ? lerp(11, 15, t) : lerp(12.5, 21, t)
        let waist = isMira ? lerp(8.5, 9.5, t) : lerp(10, 11.5, t)
        let hip = isMira ? lerp(12, 13.5, t) : lerp(10.5, 12, t)
        let upperArm = isMira ? lerp(5, 7, t) : lerp(5.5, 10.5, t)
        let forearm = isMira ? lerp(4.5, 6, t) : lerp(5, 8, t)
        let thigh = isMira ? lerp(8, 10, t) : lerp(8, 12, t)
        let shin = isMira ? lerp(6, 7.5, t) : lerp(6, 8.5, t)
        let neck = isMira ? lerp(5, 6, t) : lerp(5.5, 9, t)
        let deltoidX = isMira ? lerp(4, 5, t) : lerp(4.5, 8, t)
        let deltoidY = isMira ? lerp(4, 5, t) : lerp(4.5, 7, t)

        for side in [-1.0, 1.0] {
            let hipX = 50 + side * (hip - 4.5)
            let kneeX = 50 + side * (hip - 3.5)
            let ankleX = 50 + side * (hip - 3)
            capsule(hipX, 80, kneeX, 104, width: thigh, body)
            capsule(kneeX, 104, ankleX, 126, width: shin, body)
            ellipse(ankleX + side * 1.5, 129, 5, 2.6, body)
        }

        shape(body) { path in
            path.move(to: p(50 - shoulder, 38))
            path.addQuadCurve(to: p(50 - waist, 66), control: p(50 - shoulder - 1, 52))
            path.addLine(to: p(50 - hip, 82))
            path.addLine(to: p(50 + hip, 82))
            path.addLine(to: p(50 + waist, 66))
            path.addQuadCurve(to: p(50 + shoulder, 38), control: p(50 + shoulder + 1, 52))
            path.addQuadCurve(to: p(50 - shoulder, 38), control: p(50, lerp(34, 32, t)))
        }

        capsule(50, 28, 50, 37, width: neck, body)
        if isMira {
            ellipse(50, 19, 10.5, 11, body)
            capsule(58, 14, 63, 34, width: 6, body)
        }
        ellipse(50, 21, lerp(9, 9.3, t), 10, body)

        for side in [-1.0, 1.0] {
            let shoulderX = 50 + side * (shoulder - 1.5)
            let elbowX = 50 + side * (shoulder + lerp(2.5, 4, t))
            let handX = 50 + side * (shoulder + lerp(2, 3, t))
            ellipse(shoulderX, 40, deltoidX, deltoidY, body)
            capsule(shoulderX, 41, elbowX, 58, width: upperArm, body)
            capsule(elbowX, 58, handX, 75, width: forearm, body)
            ellipse(handX, 78, lerp(3, 3.4, t), lerp(3.4, 3.8, t), body)
        }

        shape(trim) { path in
            path.move(to: p(50 - hip - 0.5, 76))
            path.addLine(to: p(50 + hip + 0.5, 76))
            path.addLine(to: p(50 + hip + 1.5, 90))
            path.addLine(to: p(52, 90))
            path.addLine(to: p(50, 85))
            path.addLine(to: p(48, 90))
            path.addLine(to: p(50 - hip - 1.5, 90))
        }
        if isMira {
            shape(trim) { path in
                path.move(to: p(50 - shoulder + 1.5, 45))
                path.addLine(to: p(50 + shoulder - 1.5, 45))
                path.addLine(to: p(50 + waist + 1.5, 55))
                path.addLine(to: p(50 - waist - 1.5, 55))
            }
        }

        // The eyes glow a little brighter as it grows.
        for side in [-1.0, 1.0] {
            ellipse(50 + side * 3.6, 21, 1.5, lerp(1.2, 1.6, t), .white, opacity: lerp(0.6, 1, t))
        }
    }

    // MARK: Ember

    private static let emberFlame = Color(red: 1.0, green: 0.48, blue: 0.18)
    private static let emberCore = Color(red: 1.0, green: 0.82, blue: 0.48)
    private static let emberEye = Color(red: 0.23, green: 0.09, blue: 0.02)

    /// A small flame sprite. It grows, its flames burn taller, and two more flames
    /// come in at the sides.
    func ember(_ t: Double) {
        let lerp = Self.lerp
        let scale = lerp(0.62, 1, t)
        func p(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: 50 + (x - 50) * scale, y: 128 + (y - 128) * scale)
        }
        aura(50, 82, radius: lerp(34, 60, t), Self.emberFlame, opacity: lerp(0.25, 0.6, t))

        let body = p(50, 104)
        ellipse(body.x, body.y, 30 * scale, 24 * scale, Self.emberFlame)

        for index in 0..<5 {
            let spread = Double(index - 2) / 2
            let shown = (index == 0 || index == 4) ? min(1, 2 * t) : 1
            let height = lerp(30, 46, t) * (1 - 0.35 * abs(spread)) * (0.4 + 0.6 * shown)
            let x = 50 + spread * 20
            shape(Self.emberFlame, opacity: 0.4 + 0.6 * shown) { path in
                path.move(to: p(x - 9, 96))
                path.addQuadCurve(to: p(x + spread * 6, 96 - height), control: p(x - 8, 96 - height * 0.5))
                path.addQuadCurve(to: p(x + 9, 96), control: p(x + 8, 96 - height * 0.4))
            }
        }

        let core = p(50, 108)
        ellipse(core.x, core.y, 17 * scale, 14 * scale, Self.emberCore, opacity: 0.9)

        for side in [-1.0, 1.0] {
            let shoulder = p(50 + side * 26, 104)
            let hand = p(50 + side * lerp(33, 38, t), lerp(110, 96, t))
            capsule(shoulder.x, shoulder.y, hand.x, hand.y, width: lerp(5, 8, t) * scale, Self.emberFlame)
            let foot = p(50 + side * 12, 127)
            ellipse(foot.x, foot.y, 7 * scale, 3.5 * scale, Self.emberFlame)
            let eye = p(50 + side * 7, 102)
            ellipse(eye.x, eye.y, 2.6 * scale, lerp(3.4, 3.8, t) * scale, Self.emberEye)
        }
    }

    // MARK: Pebble

    private static let pebbleStone = Color(red: 0.49, green: 0.54, blue: 0.60)
    private static let pebbleBelly = Color(red: 0.36, green: 0.41, blue: 0.46)
    private static let pebbleCrystal = Color(red: 0.56, green: 0.89, blue: 0.85)
    private static let pebbleEye = Color(red: 0.75, green: 0.96, blue: 0.94)

    /// A round stone creature. It grows, its fists get bigger, and crystals come
    /// up along its back one by one.
    func pebble(_ t: Double) {
        let lerp = Self.lerp
        let scale = lerp(0.62, 1, t)
        func p(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: 50 + (x - 50) * scale, y: 128 + (y - 128) * scale)
        }
        aura(50, 88, radius: lerp(34, 60, t), Self.pebbleCrystal, opacity: lerp(0.2, 0.5, t))

        let order = [2.0, 1, 0, 1, 2]
        for index in 0..<5 {
            let spread = Double(index - 2) / 2
            let shown = min(1, t * 5 - order[index] * 1.2)
            guard shown > 0 else { continue }
            let height = lerp(10, 22, shown) * (1 - 0.3 * abs(spread))
            let base = 74 + abs(spread) * 6
            shape(Self.pebbleCrystal, opacity: 0.5 + 0.5 * shown) { path in
                path.move(to: p(50 + spread * 18 - 5, base))
                path.addLine(to: p(50 + spread * 22, base - height))
                path.addLine(to: p(50 + spread * 18 + 5, base))
            }
        }

        let body = p(50, 100)
        ellipse(body.x, body.y, lerp(30, 32, t) * scale, 28 * scale, Self.pebbleStone)
        let belly = p(50, 108)
        ellipse(belly.x, belly.y, 16 * scale, 12 * scale, Self.pebbleBelly, opacity: 0.8)

        for side in [-1.0, 1.0] {
            let reach = lerp(34, 40, t)
            let shoulder = p(50 + side * 27, 96)
            let wrist = p(50 + side * reach, 114)
            capsule(shoulder.x, shoulder.y, wrist.x, wrist.y, width: lerp(8, 12, t) * scale, Self.pebbleStone)
            let fist = p(50 + side * reach, 117)
            ellipse(fist.x, fist.y, lerp(5, 8, t) * scale, lerp(5, 7, t) * scale, Self.pebbleStone)
            let foot = p(50 + side * 13, 128)
            ellipse(foot.x, foot.y, 9 * scale, 4 * scale, Self.pebbleStone)
            let eye = p(50 + side * 9, 94)
            ellipse(eye.x, eye.y, 2.8 * scale, 2.2 * scale, Self.pebbleEye)
        }
    }
}

// MARK: - Today

/// The character card on Today: the figure, its rank, and which way it is heading.
/// Tapping it explains how it works and lets you pick another character.
struct TrainingCharacterCard: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(TrainingCharacter.storageKey) private var stored = TrainingCharacter.kai.rawValue
    let form: TrainingForm

    /// When the figure started moving from last week's level to today's, so the
    /// week's change shows each time Today opens.
    @State private var morphStart: Date?
    @State private var isSettled = false
    @State private var isBreathing = false
    @State private var showsDetails = false

    private var character: TrainingCharacter { TrainingCharacter(stored: stored) }

    var body: some View {
        Button {
            showsDetails = true
        } label: {
            HStack(alignment: .center, spacing: 16) {
                figure
                    .frame(width: 84, height: 118)
                    .scaleEffect(isBreathing ? 1.015 : 1, anchor: .bottom)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(character.name)
                            .font(Theme.title)
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        Text("Rank \(form.rank.letter)")
                            .font(Theme.body.weight(.semibold))
                            .foregroundStyle(Theme.accentInk.resolve(scheme))
                            .contentTransition(.numericText())
                    }
                    Label(trendText, systemImage: trendSymbol)
                        .font(Theme.body)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    QuestProgressBar(fraction: rankProgress)
                        .padding(.top, 2)
                    Text(caption)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(character.name), rank \(form.rank.letter). \(trendText). \(caption)")
        .accessibilityHint("Shows how your character changes")
        .onAppear(perform: playWeek)
        .task(id: morphStart) {
            guard morphStart != nil else { return }
            try? await Task.sleep(for: .seconds(Self.morphDelay + Self.morphDuration))
            isSettled = true
        }
        .sheet(isPresented: $showsDetails) {
            TrainingCharacterDetails(form: form)
        }
    }

    private static let morphDelay = 0.3
    private static let morphDuration = 1.4

    /// `TimelineView` drives the morph, the way the workout summary counts up: the
    /// figure is drawn in a `Canvas`, which SwiftUI cannot interpolate on its own.
    private var figure: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: isSettled)) { context in
            CharacterFigure(character: character, level: level(at: context.date))
        }
    }

    private func level(at date: Date) -> Double {
        guard let morphStart, !isSettled else { return form.level }
        let elapsed = date.timeIntervalSince(morphStart) - Self.morphDelay
        let progress = min(max(elapsed / Self.morphDuration, 0), 1)
        // Ease in and out.
        let eased = progress * progress * (3 - 2 * progress)
        return form.levelAWeekAgo + (form.level - form.levelAWeekAgo) * eased
    }

    private func playWeek() {
        guard !reduceMotion else {
            isSettled = true
            return
        }
        if form.levelAWeekAgo != form.level {
            isSettled = false
            morphStart = .now
        } else {
            isSettled = true
        }
        withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
            isBreathing = true
        }
    }

    private var trendText: String { form.trendText }

    private var trendSymbol: String {
        switch form.trend {
        case .growing: "arrow.up.right"
        case .steady: "arrow.right"
        case .easingOff: "arrow.down.right"
        }
    }

    /// How far through the current rank, for the bar.
    private var rankProgress: Double {
        let span = 1 / Double(TrainingRank.allCases.count)
        return min(1, (form.level - form.rank.threshold) / span)
    }

    private var caption: String {
        form.recentTarget == 0
            ? "Log a workout and your character starts to grow."
            : "\(form.recentWorkoutsText) of \(form.recentTarget) planned workouts in the last 4 weeks"
    }
}

extension TrainingForm {
    var trendText: String {
        switch trend {
        case .growing: "Growing this week"
        case .steady: level == 0 ? "Ready to start" : "Steady this week"
        case .easingOff: "Easing off this week"
        }
    }

    /// Workouts in the window, with short ones counted in part, rounded for reading.
    var recentWorkoutsText: String {
        let rounded = (recentWorkouts * 2).rounded() / 2
        return rounded == rounded.rounded()
            ? "\(Int(rounded))"
            : rounded.formatted(.number.precision(.fractionLength(1)))
    }
}

/// What the character is, how it changes, and the picker.
struct TrainingCharacterDetails: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    let form: TrainingForm

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gutter) {
                    TrainingCharacterExplainer()
                    TrainingCharacterPicker(level: form.level)
                }
                .padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            .navigationTitle("Your character")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// How the character changes, in plain words.
struct TrainingCharacterExplainer: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How it changes")
                .font(Theme.headline)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text(
                "Your character follows the workouts you log. Each day it looks at the last "
                    + "4 weeks and compares them with the days a week in your plan. It grows a "
                    + "little at a time when you train on your planned days, and eases off "
                    + "more slowly when you don't, so a week off barely shows."
            )
            Text(
                "A short workout counts in part. Ranks go from E to S, and steady training "
                    + "on every planned day takes about four months to reach S."
            )
            Text(
                "It reflects your log, not your body. It can't see your muscles or your "
                    + "health, and it isn't a measure of either."
            )
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
        }
        .font(Theme.body)
        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }
}

/// The four characters at the current level, and whether Today shows one.
struct TrainingCharacterPicker: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage(TrainingCharacter.storageKey) private var stored = TrainingCharacter.kai.rawValue
    @AppStorage(TrainingCharacter.shownKey) private var isShown = true
    let level: Double

    private var selected: TrainingCharacter { TrainingCharacter(stored: stored) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Character")
                .font(Theme.headline)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                ForEach(TrainingCharacter.allCases) { character in
                    Button {
                        stored = character.rawValue
                    } label: {
                        swatch(character)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(character.name). \(character.blurb)")
                    .accessibilityAddTraits(character == selected ? .isSelected : [])
                }
            }
            .sensoryFeedback(.selection, trigger: stored)

            Toggle("Show on Today", isOn: $isShown)
                .font(Theme.body)
                .toggleStyle(.switch)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text("Switching character keeps your rank. Everything stays on this phone.")
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private func swatch(_ character: TrainingCharacter) -> some View {
        let isSelected = character == selected
        return VStack(alignment: .leading, spacing: 6) {
            CharacterFigure(character: character, level: level)
                .frame(height: 104)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Theme.plane.resolve(scheme))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isSelected ? Theme.accent.resolve(scheme) : .clear, lineWidth: 2
                        )
                )
            HStack(spacing: 4) {
                Text(character.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.accentInk.resolve(scheme))
                }
            }
            Text(character.blurb)
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The Settings page: the explainer and the picker.
struct TrainingCharacterSettings: View {
    let model: AppModel

    var body: some View {
        let form = model.trainingForm
        VStack(alignment: .leading, spacing: Theme.gutter) {
            TrainingCharacterPicker(level: form.level)
            TrainingCharacterExplainer()
        }
    }
}
