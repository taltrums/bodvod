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
///
/// The first four are free. The rest unlock with coins from training, and once
/// unlocked stay unlocked, even if the log later earns fewer coins.
public enum TrainingCharacter: String, CaseIterable, Identifiable, Sendable {
    case kai
    case mira
    case ember
    case pebble
    case vanguard
    case volt
    case ronin
    case shade

    /// Where the choice is kept. Raw values are stored, so **never rename a case's
    /// raw value**; an unknown one falls back to Kai.
    public static let storageKey = "trainingCharacter"
    /// Whether Today shows the character. On unless turned off.
    public static let shownKey = "trainingCharacter.shown"
    /// The characters unlocked with coins, as raw values separated by commas.
    public static let unlockedKey = "trainingCharacter.unlocked"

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
        case .vanguard: "Vanguard"
        case .volt: "Volt"
        case .ronin: "Ronin"
        case .shade: "Shade"
        }
    }

    var blurb: String {
        switch self {
        case .kai: "Broadens through the shoulders."
        case .mira: "Gets stronger and steadier."
        case .ember: "A small flame that burns taller."
        case .pebble: "A stone that grows crystals."
        case .vanguard: "A caped hero whose cape grows fuller."
        case .volt: "Picks up speed trails and sparks."
        case .ronin: "A fighter whose aura flares up."
        case .shade: "Shadows rise around it as it grows."
        }
    }

    /// Coins to unlock it. 0 for the free ones.
    var cost: Int {
        switch self {
        case .kai, .mira, .ember, .pebble: 0
        // About 12 coins a week from training 4 planned days and walking 7,000
        // steps a day, so each one on its own takes 6 months to a year of steady
        // training: Vanguard about 6 months, Shade about a year. Training alone
        // takes longer.
        case .vanguard: 300
        case .volt: 400
        case .ronin: 500
        case .shade: 600
        }
    }

    /// The characters unlocked so far, from what is stored under `unlockedKey`.
    static func unlocked(from stored: String) -> Set<TrainingCharacter> {
        Set(stored.split(separator: ",").compactMap { TrainingCharacter(rawValue: String($0)) })
    }

    static func storing(_ unlocked: Set<TrainingCharacter>) -> String {
        unlocked.map(\.rawValue).sorted().joined(separator: ",")
    }

    /// Coins left to spend: what the log has earned, less what unlocking characters
    /// and themes cost. Never below zero, since deleting workouts can earn back less
    /// than was spent.
    static func balance(earned: Int, unlocked: Set<TrainingCharacter>, themes: Set<AppTheme>) -> Int {
        let spent = unlocked.reduce(0) { $0 + $1.cost } + themes.reduce(0) { $0 + $1.cost }
        return max(0, earned - spent)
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
    /// A flex, partway in or held. At rest when nil.
    var flex: CharacterFlex?
    /// The plan's primary muscle groups; never an estimate of the user's physique.
    var focus: Set<BodyRegion> = []

    var body: some View {
        let t = min(max(level, 0), 1)
        let glow = Theme.system.resolve(scheme)
        let fill = Theme.accentBright.resolve(scheme)
        let trim = Theme.surfaceRaised.resolve(scheme)
        let character = character
        let flex = flex
        let focus = focus
        return Canvas { context, size in
            context.scaleBy(x: size.width / FigurePainter.width, y: size.height / FigurePainter.height)
            let painter = FigurePainter(context: context, flex: flex, focus: focus)
            switch character {
            case .kai:
                painter.human(t, isMira: false, body: fill, trim: trim, glow: glow)
            case .mira:
                painter.human(t, isMira: true, body: fill, trim: trim, glow: glow)
            case .ember:
                painter.ember(t)
            case .pebble:
                painter.pebble(t)
            case .vanguard:
                painter.vanguard(t)
            case .volt:
                painter.volt(t)
            case .ronin:
                painter.ronin(t)
            case .shade:
                painter.shade(t)
            }
        }
        .aspectRatio(FigurePainter.width / FigurePainter.height, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// How far into a flex the character is.
struct CharacterFlex: Equatable, Sendable {
    let pose: FlexPose
    /// 0 at rest, 1 fully into the pose.
    var amount: Double
    /// How hard the flexed muscles squeeze, 0...1, while the pose holds.
    var squeeze: Double

    /// Fully posed and squeezing, for a still picture.
    static func held(_ pose: FlexPose) -> CharacterFlex {
        CharacterFlex(pose: pose, amount: 1, squeeze: 1)
    }
}

/// Draws in a 100 × 140 box, feet at the bottom.
private struct FigurePainter {
    static let width: CGFloat = 100
    static let height: CGFloat = 140

    let context: GraphicsContext
    var flex: CharacterFlex?
    var focus: Set<BodyRegion> = []

    /// How far into the pose, 0 when not flexing.
    private var posed: Double { flex.map { Self.ease($0.amount) } ?? 0 }

    /// How strongly `pose` is flexing right now, 0 unless it is the pose. A
    /// whole-body flex squeezes every part.
    private func squeeze(_ pose: FlexPose) -> Double {
        guard let flex, flex.pose == pose || flex.pose == .wholeBody else { return 0 }
        return Self.ease(flex.amount) * flex.squeeze
    }

    private static func ease(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        return x * x * (3 - 2 * x)
    }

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

    /// A sculpted plate highlights the planned group, while subtle surface
    /// lighting defines the shape when it is not part of today's quest.
    private func plate(
        _ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double,
        region: BodyRegion, accent: Color
    ) {
        guard rx > 0, ry > 0 else { return }
        let active = focus.contains(region)
        let tint = active ? accent : .white
        let rect = CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)
        context.fill(
            Path(ellipseIn: rect),
            with: .radialGradient(
                Gradient(colors: [tint.opacity(active ? 0.90 : 0.24),
                                  tint.opacity(active ? 0.42 : 0.03)]),
                center: CGPoint(x: cx - rx * 0.25, y: cy - ry * 0.30),
                startRadius: 0,
                endRadius: max(rx, ry)
            )
        )
    }

    private func muscleLine(
        from: CGPoint, to: CGPoint, width: Double, region: BodyRegion, accent: Color
    ) {
        capsule(from.x, from.y, to.x, to.y, width: width,
                (focus.contains(region) ? accent.opacity(0.90) : .white.opacity(0.18)))
    }

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    private static func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x, y: y)
    }

    // MARK: Kai and Mira

    /// The sizes of a standing figure at one level. Broad fills out more through the
    /// shoulders and arms; lean stays slimmer and gets steadier.
    struct Build {
        var shoulder: Double
        var waist: Double
        var hip: Double
        var upperArm: Double
        var forearm: Double
        var thigh: Double
        var shin: Double
        var neck: Double
        var deltoidX: Double
        var deltoidY: Double

        init(_ t: Double, lean: Bool) {
            let lerp = FigurePainter.lerp
            shoulder = lean ? lerp(11, 15, t) : lerp(12.5, 21, t)
            waist = lean ? lerp(8.5, 9.5, t) : lerp(10, 11.5, t)
            hip = lean ? lerp(12, 13.5, t) : lerp(10.5, 12, t)
            upperArm = lean ? lerp(5, 7, t) : lerp(5.5, 10.5, t)
            forearm = lean ? lerp(4.5, 6, t) : lerp(5, 8, t)
            thigh = lean ? lerp(8, 10, t) : lerp(8, 12, t)
            shin = lean ? lerp(6, 7.5, t) : lerp(6, 8.5, t)
            neck = lean ? lerp(5, 6, t) : lerp(5.5, 9, t)
            deltoidX = lean ? lerp(4, 5, t) : lerp(4.5, 8, t)
            deltoidY = lean ? lerp(4, 5, t) : lerp(4.5, 7, t)
        }
    }

    /// A standing figure. Shoulders, arms and legs fill out as `t` rises, and the
    /// aura behind it brightens. `behind` draws over the aura and under the body;
    /// `front` draws over the body and under the eyes.
    func human(
        _ t: Double,
        isMira: Bool,
        build: Build? = nil,
        body: Color,
        trim: Color,
        glow: Color,
        eyes: Color = .white,
        drawsAura: Bool = true,
        behind: (Build) -> Void = { _ in },
        front: (Build) -> Void = { _ in }
    ) {
        let lerp = Self.lerp
        let p = Self.point
        var build = build ?? Build(t, lean: isMira)
        // The flexed muscles fill out while they squeeze.
        build.shoulder += 3 * squeeze(.back)
        build.upperArm += 3 * squeeze(.arms)
        build.forearm += 1 * squeeze(.arms)
        build.deltoidX += 2.5 * squeeze(.shoulders)
        build.deltoidY += 2 * squeeze(.shoulders)
        build.thigh += 3 * squeeze(.legs)
        build.shin += 1 * squeeze(.legs)
        if drawsAura {
            aura(50, 72, radius: lerp(40, 62, t), glow, opacity: lerp(0.15, 0.55, t))
        }
        highlight(build, glow)
        behind(build)

        let shoulder = build.shoulder
        let waist = build.waist
        let hip = build.hip

        for side in [-1.0, 1.0] {
            let hipX = 50 + side * (hip - 4.5)
            let kneeX = 50 + side * (hip - 3.5)
            let ankleX = 50 + side * (hip - 3)
            capsule(hipX, 80, kneeX, 104, width: build.thigh, body)
            capsule(kneeX, 104, ankleX, 126, width: build.shin, body)
            plate(hipX, 96, build.thigh * 0.36, 7.7, region: .legs, accent: Theme.statusWarning)
            plate(kneeX, 113, build.shin * 0.34, 6.1, region: .legs, accent: Theme.statusWarning)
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

        for side in [-1.0, 1.0] {
            plate(50 + side * shoulder * 0.42, 45,
                  shoulder * 0.40, 4.6, region: .chest, accent: Theme.statusCritical)
            plate(50 + side * (waist - 1.6), 57,
                  max(1.6, (shoulder - waist) * 0.28), 7,
                  region: .back, accent: Theme.statusCritical)
            for row in 0..<3 {
                plate(50 + side * waist * 0.26, 54.0 + Double(row) * 5,
                      waist * 0.22, 2.0, region: .core, accent: Theme.statusWarning)
            }
        }

        capsule(50, 28, 50, 37, width: build.neck, body)
        plate(50, 32, build.neck * 0.30, 2.6, region: .other, accent: Theme.statusWarning)
        if isMira {
            ellipse(50, 19, 10.5, 11, body)
            capsule(58, 14, 63, 34, width: 6, body)
        }
        ellipse(50, 21, lerp(9, 9.3, t), 10, body)

        if squeeze(.chest) > 0 {
            for side in [-1.0, 1.0] {
                let size = squeeze(.chest)
                ellipse(50 + side * 5.5, 46, 5 + 2 * size, 3.5 + 1.5 * size, glow, opacity: 0.35 * size)
            }
        }

        for side in [-1.0, 1.0] {
            let shoulderX = 50 + side * (shoulder - 1.5)
            let (elbow, hand) = arm(side: side, build: build, t)
            ellipse(shoulderX, 40, build.deltoidX, build.deltoidY, body)
            capsule(shoulderX, 41, elbow.x, elbow.y, width: build.upperArm, body)
            capsule(elbow.x, elbow.y, hand.x, hand.y, width: build.forearm, body)
            plate(shoulderX, 40, build.deltoidX * 0.73, build.deltoidY * 0.67,
                  region: .shoulders, accent: Theme.statusCritical)
            let upperStart = p(lerp(shoulderX, elbow.x, 0.30), lerp(41, elbow.y, 0.30))
            let upperEnd = p(lerp(shoulderX, elbow.x, 0.82), lerp(41, elbow.y, 0.82))
            muscleLine(from: upperStart, to: upperEnd, width: build.upperArm * 0.38,
                       region: .arms, accent: Theme.statusCritical)
            let lowerStart = p(lerp(elbow.x, hand.x, 0.18), lerp(elbow.y, hand.y, 0.18))
            let lowerEnd = p(lerp(elbow.x, hand.x, 0.74), lerp(elbow.y, hand.y, 0.74))
            muscleLine(from: lowerStart, to: lowerEnd, width: build.forearm * 0.33,
                       region: .arms, accent: Theme.statusCritical)
            let fist = Self.beyond(hand, from: elbow, by: 3)
            ellipse(fist.x, fist.y, lerp(3, 3.4, t), lerp(3.4, 3.8, t), body)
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
            for side in [-1.0, 1.0] {
                plate(50 + side * shoulder * 0.40, 49, shoulder * 0.33, 2.8,
                      region: .chest, accent: Theme.statusCritical)
            }
        }

        if squeeze(.core) > 0 {
            for row in 0..<3 {
                for side in [-1.0, 1.0] {
                    let y = 52 + Double(row) * 5
                    ellipse(50 + side * 2.6, y, 2, 1.8, glow, opacity: 0.5 * squeeze(.core))
                }
            }
        }

        front(build)

        // The eyes glow a little brighter as it grows.
        for side in [-1.0, 1.0] {
            ellipse(50 + side * 3.6, 21, 1.5, lerp(1.2, 1.6, t), eyes, opacity: lerp(0.6, 1, t))
        }
    }

    /// Where the elbow and the hand are: at rest by the sides, moving into the
    /// flex's pose as it comes in.
    private func arm(side: Double, build: Build, _ t: Double) -> (elbow: CGPoint, hand: CGPoint) {
        let lerp = Self.lerp
        let s = build.shoulder
        let restElbow = (x: 50 + side * (s + lerp(2.5, 4, t)), y: 58.0)
        let restHand = (x: 50 + side * (s + lerp(2, 3, t)), y: 75.0)
        guard let flex else {
            return (Self.point(restElbow.x, restElbow.y), Self.point(restHand.x, restHand.y))
        }
        let elbow: (x: Double, y: Double)
        let hand: (x: Double, y: Double)
        switch flex.pose {
        case .arms, .wholeBody:
            // Both arms up, fists by the head.
            elbow = (50 + side * (s + 12), 36)
            hand = (50 + side * (s + 10), 20)
        case .chest:
            // Hands together in front, squeezing the chest.
            elbow = (50 + side * (s + 3), 60)
            hand = (50 + side * 6, 66)
        case .back, .legs:
            // Fists on the hips, elbows wide.
            elbow = (50 + side * (s + 11), 55)
            hand = (50 + side * (build.waist + 3), 66)
        case .shoulders:
            // Arms up and out.
            elbow = (50 + side * (s + 9), 25)
            hand = (50 + side * (s + 15), 9)
        case .core:
            // Hands behind the head.
            elbow = (50 + side * (s + 9), 17)
            hand = (50 + side * 7, 12)
        }
        let a = posed
        return (
            Self.point(lerp(restElbow.x, elbow.x, a), lerp(restElbow.y, elbow.y, a)),
            Self.point(lerp(restHand.x, hand.x, a), lerp(restHand.y, hand.y, a))
        )
    }

    /// A point `distance` on from `end`, carrying on the line from `start`.
    private static func beyond(_ end: CGPoint, from start: CGPoint, by distance: Double) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = max(0.001, (dx * dx + dy * dy).squareRoot())
        return CGPoint(x: end.x + dx / length * distance, y: end.y + dy / length * distance)
    }

    /// A soft glow behind the part that is flexing.
    private func highlight(_ build: Build, _ glow: Color) {
        guard let flex else { return }
        let size = squeeze(flex.pose)
        guard size > 0 else { return }
        let opacity = 0.5 * size
        switch flex.pose {
        case .arms:
            for side in [-1.0, 1.0] {
                aura(50 + side * (build.shoulder + 11), 30, radius: 16, glow, opacity: opacity)
            }
        case .chest:
            aura(50, 47, radius: 20, glow, opacity: opacity)
        case .back:
            aura(50, 52, radius: 30, glow, opacity: opacity)
        case .shoulders:
            for side in [-1.0, 1.0] {
                aura(50 + side * build.shoulder, 38, radius: 14, glow, opacity: opacity)
            }
        case .legs:
            aura(50, 102, radius: 26, glow, opacity: opacity)
        case .core:
            aura(50, 58, radius: 18, glow, opacity: opacity)
        case .wholeBody:
            // Softer, as there is more of it.
            for side in [-1.0, 1.0] {
                aura(50 + side * (build.shoulder + 11), 30, radius: 16, glow, opacity: opacity * 0.7)
            }
            aura(50, 52, radius: 24, glow, opacity: opacity * 0.6)
            aura(50, 102, radius: 26, glow, opacity: opacity * 0.6)
        }
    }

    // MARK: Vanguard

    private static let vanguardSuit = Color(red: 0.11, green: 0.42, blue: 0.48)
    private static let vanguardTrim = Color(red: 0.06, green: 0.27, blue: 0.31)
    private static let vanguardCape = Color(red: 0.95, green: 0.58, blue: 0.16)
    private static let vanguardStar = Color(red: 1.0, green: 0.94, blue: 0.78)

    /// A caped hero. The cape grows longer and wider and the star on the chest
    /// grows with it.
    func vanguard(_ t: Double) {
        let lerp = Self.lerp
        let p = Self.point
        human(
            t, isMira: false,
            body: Self.vanguardSuit, trim: Self.vanguardTrim, glow: Self.vanguardCape,
            behind: { build in
                let reach = lerp(22, 34, t)
                let bottom = lerp(112, 124, t)
                shape(Self.vanguardCape) { path in
                    path.move(to: p(50 - build.shoulder + 2, 38))
                    path.addLine(to: p(50 + build.shoulder - 2, 38))
                    path.addQuadCurve(to: p(50 + reach, bottom), control: p(50 + reach - 2, 80))
                    path.addQuadCurve(to: p(50, bottom - 4), control: p(50 + reach / 2, bottom + 4))
                    path.addQuadCurve(to: p(50 - reach, bottom), control: p(50 - reach / 2, bottom + 4))
                    path.addQuadCurve(to: p(50 - build.shoulder + 2, 38), control: p(50 - reach + 2, 80))
                }
            },
            front: { _ in
                star(at: 50, 50, radius: lerp(4, 6.5, t), Self.vanguardStar)
            }
        )
    }

    private func star(at cx: Double, _ cy: Double, radius: Double, _ color: Color) {
        shape(color) { path in
            for index in 0..<10 {
                let angle = -Double.pi / 2 + Double(index) * Double.pi / 5
                let r = index.isMultiple(of: 2) ? radius : radius * 0.45
                let point = Self.point(cx + cos(angle) * r, cy + sin(angle) * r)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }

    // MARK: Volt

    private static let voltSuit = Color(red: 0.36, green: 0.33, blue: 0.88)
    private static let voltTrim = Color(red: 0.19, green: 0.17, blue: 0.52)
    private static let voltSpark = Color(red: 0.47, green: 0.94, blue: 1.0)

    /// A lean runner. Speed trails behind it grow longer, and sparks come in
    /// around its hands near the top.
    func volt(_ t: Double) {
        let lerp = Self.lerp
        let p = Self.point
        human(
            t, isMira: false, build: Build(t, lean: true),
            body: Self.voltSuit, trim: Self.voltTrim, glow: Self.voltSpark,
            behind: { _ in
                for index in 0..<4 {
                    let y = 48 + Double(index) * 16
                    let length = lerp(6, 24, t) * (index.isMultiple(of: 2) ? 1 : 0.7)
                    capsule(
                        22 - length, y, 22, y, width: lerp(1.5, 2.5, t),
                        Self.voltSpark.opacity(lerp(0.3, 0.8, t))
                    )
                }
            },
            front: { build in
                bolt(at: 50, 50, size: lerp(5, 8, t), Self.voltSpark)
                guard t > 0.5 else { return }
                let shown = (t - 0.5) * 2 * (1 - posed)
                for side in [-1.0, 1.0] {
                    let x = 50 + side * (build.shoulder + 3)
                    var path = Path()
                    path.move(to: p(x - side * 3, 72))
                    path.addLine(to: p(x + side * 4, 76))
                    path.addLine(to: p(x - side * 1, 80))
                    path.addLine(to: p(x + side * 5, 85))
                    context.stroke(
                        path, with: .color(Self.voltSpark.opacity(shown)),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        )
    }

    private func bolt(at cx: Double, _ cy: Double, size: Double, _ color: Color) {
        let p = Self.point
        shape(color) { path in
            path.move(to: p(cx + size * 0.3, cy - size))
            path.addLine(to: p(cx - size * 0.55, cy + size * 0.1))
            path.addLine(to: p(cx - size * 0.05, cy + size * 0.1))
            path.addLine(to: p(cx - size * 0.3, cy + size))
            path.addLine(to: p(cx + size * 0.55, cy - size * 0.15))
            path.addLine(to: p(cx + size * 0.05, cy - size * 0.15))
        }
    }

    // MARK: Ronin

    private static let roninGi = Color(red: 0.70, green: 0.20, blue: 0.22)
    private static let roninBelt = Color(red: 0.13, green: 0.11, blue: 0.13)
    private static let roninHair = Color(red: 0.86, green: 0.88, blue: 0.94)
    private static let roninBand = Color(red: 0.98, green: 0.78, blue: 0.30)
    private static let roninAura = Color(red: 0.62, green: 0.84, blue: 1.0)

    /// A martial artist with spiky silver hair and a headband. Its aura is spiky rather
    /// than round, and flares taller and brighter as it grows.
    func ronin(_ t: Double) {
        let lerp = Self.lerp
        let p = Self.point
        human(
            t, isMira: false,
            body: Self.roninGi, trim: Self.roninBelt, glow: Self.roninAura,
            drawsAura: false,
            behind: { _ in
                aura(50, 74, radius: lerp(36, 54, t), Self.roninAura, opacity: lerp(0.12, 0.4, t))
                let spikes = 14
                shape(Self.roninAura, opacity: lerp(0.12, 0.35, t)) { path in
                    for index in 0...(spikes * 2) {
                        let angle = Double(index) * Double.pi / Double(spikes)
                        // Taller flames at the top than at the sides.
                        let lift = 0.6 + 0.4 * max(0, -sin(angle))
                        let r = index.isMultiple(of: 2)
                            ? lerp(30, 40, t)
                            : lerp(34, 54, t) * lift + lerp(30, 40, t) * (1 - lift)
                        let point = p(50 + cos(angle) * r * 0.8, 76 + sin(angle) * r * 1.2)
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
            },
            front: { _ in
                shape(Self.roninHair) { path in
                    let tips = 6
                    path.move(to: p(40, 20))
                    for index in 0...(tips * 2) {
                        let angle = Double.pi + Double(index) * Double.pi / Double(tips * 2)
                        let r = index.isMultiple(of: 2) ? 10.0 : lerp(15, 19, t)
                        path.addLine(to: p(50 + cos(angle) * r, 20 + sin(angle) * r))
                    }
                    path.addLine(to: p(60, 20))
                }
                capsule(41, 17, 59, 17, width: 3, Self.roninBand)
                capsule(58, 17, 66, lerp(24, 20, t), width: 2, Self.roninBand)
                capsule(58, 17, 64, lerp(28, 25, t), width: 2, Self.roninBand)
            }
        )
    }

    // MARK: Shade

    private static let shadeBody = Color(red: 0.30, green: 0.30, blue: 0.38)
    private static let shadeTrim = Color(red: 0.11, green: 0.11, blue: 0.15)
    private static let shadeFace = Color(red: 0.06, green: 0.06, blue: 0.09)
    private static let shadeScarf = Color(red: 0.42, green: 0.28, blue: 0.72)
    private static let shadeGlow = Color(red: 0.62, green: 0.42, blue: 1.0)
    private static let shadeEyes = Color(red: 0.80, green: 0.66, blue: 1.0)

    /// A hooded fighter in a long scarf. Wisps of shadow rise from the ground
    /// around it, more and taller as it grows.
    func shade(_ t: Double) {
        let lerp = Self.lerp
        let p = Self.point
        human(
            t, isMira: false,
            body: Self.shadeBody, trim: Self.shadeTrim, glow: Self.shadeGlow,
            eyes: Self.shadeEyes,
            behind: { _ in
                let wisps = [(-30.0, 0.0), (30, 0.15), (-20, 0.35), (22, 0.5), (-36, 0.7), (36, 0.85)]
                for (offset, starts) in wisps {
                    let shown = min(1, max(0, (t - starts) * 4))
                    guard shown > 0 else { continue }
                    let top = lerp(126, lerp(96, 66, t), shown)
                    var path = Path()
                    path.move(to: p(50 + offset, 130))
                    path.addCurve(
                        to: p(50 + offset * 0.9, top),
                        control1: p(50 + offset - 6, 118),
                        control2: p(50 + offset + 6, (130 + top) / 2)
                    )
                    context.stroke(
                        path, with: .color(Self.shadeGlow.opacity(0.55 * shown)),
                        style: StrokeStyle(lineWidth: 4, lineCap: .round)
                    )
                }
            },
            front: { _ in
                // The hood over the head, with the face in shadow.
                shape(Self.shadeBody) { path in
                    path.move(to: p(38, 30))
                    path.addQuadCurve(to: p(50, 7), control: p(37, 9))
                    path.addQuadCurve(to: p(62, 30), control: p(63, 9))
                }
                ellipse(50, 22, 7.5, 7.5, Self.shadeFace)
                capsule(42, 31, 58, 31, width: 5, Self.shadeScarf)
                capsule(56, 32, lerp(68, 80, t), lerp(38, 33, t), width: 4, Self.shadeScarf)
            }
        )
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
        let chest = p(50, 111)
        plate(chest.x, chest.y, 11 * scale, 5 * scale, region: .chest, accent: Theme.statusCritical)
        let coreMark = p(50, 119)
        plate(coreMark.x, coreMark.y, 7 * scale, 3 * scale, region: .core, accent: Theme.statusWarning)
        let backMark = p(50, 88)
        plate(backMark.x, backMark.y, 10 * scale, 4 * scale, region: .back, accent: Theme.statusCritical)
        let neckMark = p(50, 83)
        plate(neckMark.x, neckMark.y, 3 * scale, 4 * scale, region: .other, accent: Theme.statusWarning)

        for side in [-1.0, 1.0] {
            let shoulder = p(50 + side * 26, 104)
            // A flex of any kind raises both arms.
            let hand = p(
                50 + side * lerp(lerp(33, 38, t), 32, posed),
                lerp(lerp(110, 96, t), 76, posed)
            )
            let width = lerp(5, 8, t) * scale * (1 + 0.4 * (flex.map { $0.squeeze * posed } ?? 0))
            capsule(shoulder.x, shoulder.y, hand.x, hand.y, width: width, Self.emberFlame)
            plate(shoulder.x, shoulder.y, 3.6 * scale, 3.6 * scale,
                  region: .shoulders, accent: Theme.statusCritical)
            muscleLine(from: shoulder, to: hand, width: width * 0.35,
                       region: .arms, accent: Theme.statusCritical)
            let foot = p(50 + side * 12, 127)
            ellipse(foot.x, foot.y, 7 * scale, 3.5 * scale, Self.emberFlame)
            plate(foot.x, foot.y, 4 * scale, 2 * scale, region: .legs, accent: Theme.statusWarning)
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
        let chest = p(50, 104)
        plate(chest.x, chest.y, 13 * scale, 5 * scale, region: .chest, accent: Theme.statusCritical)
        let coreMark = p(50, 115)
        plate(coreMark.x, coreMark.y, 8 * scale, 4 * scale, region: .core, accent: Theme.statusWarning)
        let backMark = p(50, 77)
        plate(backMark.x, backMark.y, 12 * scale, 4 * scale, region: .back, accent: Theme.statusCritical)
        let neckMark = p(50, 84)
        plate(neckMark.x, neckMark.y, 3 * scale, 3 * scale, region: .other, accent: Theme.statusWarning)

        for side in [-1.0, 1.0] {
            let reach = lerp(34, 40, t)
            let shoulder = p(50 + side * 27, 96)
            // A flex of any kind raises both fists.
            let wrist = p(50 + side * lerp(reach, 36, posed), lerp(114, 76, posed))
            let bulk = 1 + 0.35 * (flex.map { $0.squeeze * posed } ?? 0)
            capsule(
                shoulder.x, shoulder.y, wrist.x, wrist.y,
                width: lerp(8, 12, t) * scale * bulk, Self.pebbleStone
            )
            let rest = p(50 + side * reach, 117)
            let raised = Self.beyond(wrist, from: shoulder, by: 3 * scale)
            let fist = CGPoint(x: lerp(rest.x, raised.x, posed), y: lerp(rest.y, raised.y, posed))
            ellipse(fist.x, fist.y, lerp(5, 8, t) * scale * bulk, lerp(5, 7, t) * scale * bulk, Self.pebbleStone)
            plate(shoulder.x, shoulder.y, 4 * scale, 4 * scale,
                  region: .shoulders, accent: Theme.statusCritical)
            muscleLine(from: shoulder, to: wrist, width: 3 * scale,
                       region: .arms, accent: Theme.statusCritical)
            let foot = p(50 + side * 13, 128)
            ellipse(foot.x, foot.y, 9 * scale, 4 * scale, Self.pebbleStone)
            plate(foot.x, foot.y, 5 * scale, 2.5 * scale, region: .legs, accent: Theme.statusWarning)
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
    @AppStorage(TrainingCharacter.unlockedKey) private var storedUnlocked = ""
    @AppStorage(AppTheme.unlockedKey) private var storedThemes = ""
    let form: TrainingForm
    let coins: CoinTally
    /// Steps so far today from Apple Health; `nil` hides the line.
    var stepsToday: Double? = nil
    var focus: Set<BodyRegion> = []

    private var focusText: String {
        BodyRegion.allCases.filter { focus.contains($0) }.map(\.displayName).joined(separator: " · ")
    }

    /// When the figure started moving from last week's level to today's, so the
    /// week's change shows each time Today opens.
    @State private var morphStart: Date?
    @State private var isSettled = false
    @State private var isBreathing = false
    @State private var showsDetails = false

    private var character: TrainingCharacter { TrainingCharacter(stored: stored) }

    private var balance: Int {
        TrainingCharacter.balance(
            earned: coins.earned,
            unlocked: TrainingCharacter.unlocked(from: storedUnlocked),
            themes: AppTheme.unlocked(from: storedThemes)
        )
    }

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
                        Spacer(minLength: 4)
                        CoinBadge(amount: balance)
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
                    if !focus.isEmpty {
                        Text("Quest focus: " + focusText)
                            .font(Theme.caption.weight(.medium))
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let walking = walkingText {
                        Label(walking, systemImage: "figure.walk")
                            .font(Theme.caption)
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
        .accessibilityLabel(characterAccessibilityLabel)
        .accessibilityHint("Shows how your character changes")
        .onAppear(perform: playWeek)
        .task(id: morphStart) {
            guard morphStart != nil else { return }
            try? await Task.sleep(for: .seconds(Self.morphDelay + Self.morphDuration))
            isSettled = true
        }
        .sheet(isPresented: $showsDetails) {
            TrainingCharacterDetails(form: form, coins: coins, focus: focus)
        }
    }

    private var characterAccessibilityLabel: String {
        let intro: String = "\(character.name), rank \(form.rank.letter). \(trendText). \(caption). "
        let focusClause: String = focus.isEmpty ? "" : "Quest focus: \(focusText). "
        let walkClause: String = walkingText.map { "\($0). " } ?? ""
        let coinClause: String = CoinBadge.spoken(balance)
        return intro + focusClause + walkClause + coinClause
    }

    private static let morphDelay = 0.3
    private static let morphDuration = 1.4

    /// `TimelineView` drives the morph, the way the workout summary counts up: the
    /// figure is drawn in a `Canvas`, which SwiftUI cannot interpolate on its own.
    private var figure: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: isSettled)) { context in
            CharacterFigure(character: character, level: level(at: context.date), focus: focus)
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

    /// How far through the current rank, for the bar. Full at a secret rank.
    private var rankProgress: Double {
        guard !form.rank.isSecret else { return 1 }
        let span = 1 / Double(TrainingRank.byLevel.count)
        return min(1, (form.level - form.rank.threshold) / span)
    }

    /// Today's steps and how far to the next coin from walking, while Apple Health
    /// has steps for today.
    private var walkingText: String? {
        guard let stepsToday, stepsToday.isFinite, stepsToday >= 1 else { return nil }
        return "\(Int(stepsToday).formatted()) steps today · "
            + "\(coins.stepsToNextCoin.formatted()) to the next coin"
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
    let coins: CoinTally
    var focus: Set<BodyRegion> = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gutter) {
                    if form.rank.isSecret {
                        SecretRankNote(rank: form.rank)
                    }
                    CharacterShareButton(form: form, coins: coins)
                    TrainingCharacterExplainer()
                    TrainingCharacterPicker(level: form.level, coins: coins, focus: focus)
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

/// Shown once a secret rank is reached, since the explainer doesn't name them.
struct SecretRankNote: View {
    @Environment(\.colorScheme) private var scheme
    let rank: TrainingRank

    private var held: String {
        switch rank {
        case .sPlusPlusPlus: "a year"
        case .sPlusPlus: "6 months"
        default: "3 months"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles")
                .font(.title3)
                .foregroundStyle(Theme.accentInk.resolve(scheme))
            VStack(alignment: .leading, spacing: 4) {
                Text("Secret rank \(rank.letter)")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text("You've kept rank S for \(held). It stays while you keep training on your planned days.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .combine)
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
                    + "on every planned day takes about four months to reach S. Keep S long "
                    + "enough and there's more to find."
            )
            Text(
                "Coins unlock more characters and themes. You get 1 for each day you log a workout, "
                    + "1 more when a workout beats one of your records, and 2 more for each "
                    + "week you train on all your planned days. With Apple Health on, every "
                    + "10,000 steps adds 1 more. They can't be bought."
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

/// The characters at the current level, your coins, and whether Today shows one.
/// A locked character shows its price; tapping it offers to unlock it.
struct TrainingCharacterPicker: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage(TrainingCharacter.storageKey) private var stored = TrainingCharacter.kai.rawValue
    @AppStorage(TrainingCharacter.shownKey) private var isShown = true
    @AppStorage(TrainingCharacter.unlockedKey) private var storedUnlocked = ""
    @AppStorage(AppTheme.unlockedKey) private var storedThemes = ""
    let level: Double
    let coins: CoinTally
    var focus: Set<BodyRegion> = []

    /// The locked character tapped, while its unlock question shows.
    @State private var offered: TrainingCharacter?
    /// Bumped on each unlock, for the success haptic.
    @State private var unlocks = 0

    private var selected: TrainingCharacter { TrainingCharacter(stored: stored) }
    private var unlocked: Set<TrainingCharacter> { TrainingCharacter.unlocked(from: storedUnlocked) }
    private var balance: Int {
        TrainingCharacter.balance(
            earned: coins.earned, unlocked: unlocked, themes: AppTheme.unlocked(from: storedThemes)
        )
    }

    private func isLocked(_ character: TrainingCharacter) -> Bool {
        character.cost > 0 && !unlocked.contains(character)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Character")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 8)
                CoinBadge(amount: balance)
            }
            if coins.steps > 0 {
                Label(
                    "\(coins.stepsToNextCoin.formatted()) steps to your next coin from walking",
                    systemImage: "figure.walk"
                )
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                ForEach(TrainingCharacter.allCases) { character in
                    Button {
                        if isLocked(character) {
                            offered = character
                        } else {
                            stored = character.rawValue
                        }
                    } label: {
                        swatch(character)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(accessibilityLabel(character))
                    .accessibilityAddTraits(character == selected ? .isSelected : [])
                }
            }
            .sensoryFeedback(.selection, trigger: stored)
            .sensoryFeedback(.success, trigger: unlocks)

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
        .alert(
            alertTitle,
            isPresented: Binding(
                get: { offered != nil },
                set: { if !$0 { offered = nil } }
            ),
            presenting: offered
        ) { character in
            if balance >= character.cost {
                Button("Unlock") { unlock(character) }
                Button("Not now", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { character in
            Text(alertMessage(character))
        }
    }

    private var alertTitle: String {
        guard let offered else { return "" }
        return balance >= offered.cost ? "Unlock \(offered.name)?" : "Not enough coins yet"
    }

    private func alertMessage(_ character: TrainingCharacter) -> String {
        if balance >= character.cost {
            return "This uses \(character.cost) of your \(balance) coins. "
                + "\(character.name) stays unlocked."
        }
        return "\(character.name) needs \(character.cost) coins and you have \(balance). "
            + "You get 1 for each day you log a workout, 1 more when a workout beats a "
            + "record, 2 more for each week you train on all your planned days, and 1 "
            + "for every 10,000 steps with Apple Health on."
    }

    private func unlock(_ character: TrainingCharacter) {
        guard balance >= character.cost else { return }
        var now = unlocked
        now.insert(character)
        storedUnlocked = TrainingCharacter.storing(now)
        stored = character.rawValue
        unlocks += 1
    }

    private func accessibilityLabel(_ character: TrainingCharacter) -> String {
        let base = "\(character.name). \(character.blurb)"
        return isLocked(character) ? "\(base) Locked, \(character.cost) coins." : base
    }

    private func swatch(_ character: TrainingCharacter) -> some View {
        let isSelected = character == selected
        let locked = isLocked(character)
        return VStack(alignment: .leading, spacing: 6) {
            CharacterFigure(character: character, level: level, focus: focus)
                .saturation(locked ? 0 : 1)
                .opacity(locked ? 0.35 : 1)
                .frame(height: 104)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Theme.plane.resolve(scheme))
                .overlay(alignment: .topTrailing) {
                    if locked {
                        Image(systemName: "lock.fill")
                            .scaledFont(12)
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                            .padding(8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isSelected ? Theme.accent.resolve(scheme) : .clear, lineWidth: 2
                        )
                )
            HStack(spacing: 4) {
                Text(character.name)
                    .scaledFont(14, weight: .semibold)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .scaledFont(14)
                        .foregroundStyle(Theme.accentInk.resolve(scheme))
                } else if locked {
                    CoinBadge(amount: character.cost, compact: true)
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

/// A coin and a number of coins.
struct CoinBadge: View {
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 14
    let amount: Int
    /// Smaller, for prices under a character.
    var compact = false

    static func spoken(_ amount: Int) -> String {
        amount == 1 ? "1 coin" : "\(amount) coins"
    }

    var body: some View {
        HStack(spacing: 4) {
            CoinMark()
                .frame(width: compact ? size * 0.85 : size, height: compact ? size * 0.85 : size)
            Text("\(amount)")
                .font(compact ? .caption.weight(.semibold) : Theme.body.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(amount))
    }
}

/// A plain gold coin, drawn rather than a symbol so it reads as a coin, not money.
struct CoinMark: View {
    private static let gold = Color(red: 0.97, green: 0.76, blue: 0.24)
    private static let rim = Color(red: 0.78, green: 0.55, blue: 0.10)

    var body: some View {
        ZStack {
            Circle().fill(Self.gold)
            Circle().strokeBorder(Self.rim, lineWidth: 1.5)
            Circle().inset(by: 3.5).strokeBorder(Self.rim.opacity(0.6), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// The Settings page: the explainer and the picker.
struct TrainingCharacterSettings: View {
    let model: AppModel

    var body: some View {
        let form = model.trainingForm
        VStack(alignment: .leading, spacing: Theme.gutter) {
            TrainingCharacterPicker(level: form.level, coins: model.coins, focus: model.questMuscleFocus)
            CharacterShareButton(form: form, coins: model.coins)
            TrainingCharacterExplainer()
        }
    }
}

// MARK: - Flex

/// The flex after a workout, over time: a pause, the move into the pose, then a
/// few squeezes, ending on a held squeeze.
enum FlexAnimation {
    static let delay = 0.5
    static let rise = 0.6
    /// Ends at the top of a squeeze, so the last frame is the held flex.
    static let squeezes = 2.5
    static let squeezeLength = 0.7

    static var duration: Double { delay + rise + squeezes * squeezeLength }

    static func flex(_ pose: FlexPose, after elapsed: Double) -> CharacterFlex {
        let amount = min(max((elapsed - delay) / rise, 0), 1)
        let holding = min(elapsed - delay - rise, squeezes * squeezeLength)
        let squeeze = holding > 0 ? 0.5 - 0.5 * cos(2 * Double.pi * holding / squeezeLength) : 0
        return CharacterFlex(pose: pose, amount: amount, squeeze: squeeze)
    }
}

/// The character flexing what a workout trained, on the screen after saving it.
/// Tapping it plays the flex again.
struct CharacterFlexCard: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(TrainingCharacter.storageKey) private var stored = TrainingCharacter.kai.rawValue
    let pose: FlexPose
    let level: Double

    @State private var start: Date?
    @State private var isSettled = false
    /// Bumped as the pose lands, for a light haptic.
    @State private var landings = 0

    private var character: TrainingCharacter { TrainingCharacter(stored: stored) }

    var body: some View {
        Button(action: play) {
            HStack(alignment: .center, spacing: 16) {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: isSettled)) { context in
                    CharacterFigure(character: character, level: level, flex: flex(at: context.date))
                }
                .frame(width: 96, height: 134)
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(pose.title) day")
                        .font(Theme.title)
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    Text("\(character.name) flexes the part you trained most.")
                        .font(Theme.body)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                    if !reduceMotion {
                        Label("Tap to play again", systemImage: "arrow.counterclockwise")
                            .font(.caption)
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(reduceMotion)
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(character.name) flexes. \(pose.title) day.")
        .sensoryFeedback(.impact(weight: .light), trigger: landings)
        .onAppear {
            if start == nil { play() }
        }
        .task(id: start) {
            guard start != nil else { return }
            try? await Task.sleep(for: .seconds(FlexAnimation.delay + FlexAnimation.rise))
            guard !Task.isCancelled else { return }
            landings += 1
            try? await Task.sleep(for: .seconds(FlexAnimation.squeezes * FlexAnimation.squeezeLength))
            guard !Task.isCancelled else { return }
            isSettled = true
        }
    }

    private func flex(at date: Date) -> CharacterFlex {
        guard !isSettled else { return .held(pose) }
        guard let start else { return CharacterFlex(pose: pose, amount: 0, squeeze: 0) }
        return FlexAnimation.flex(pose, after: date.timeIntervalSince(start))
    }

    private func play() {
        guard !reduceMotion else {
            isSettled = true
            return
        }
        isSettled = false
        start = .now
    }
}

/// The character as it goes on a shared card or over a video.
struct ShareCharacter: Equatable {
    let character: TrainingCharacter
    let level: Double
    let pose: FlexPose
}
