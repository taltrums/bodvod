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

    /// Coins left to spend: what the log has earned, less what unlocking cost. Never
    /// below zero, since deleting workouts can earn back less than was spent.
    static func balance(earned: Int, unlocked: Set<TrainingCharacter>) -> Int {
        max(0, earned - unlocked.reduce(0) { $0 + $1.cost })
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

    /// The sizes of a standing figure at one level. Broad fills out more through the
    /// shoulders and arms; lean stays slimmer and gets steadier.
    struct Build {
        let shoulder: Double
        let waist: Double
        let hip: Double
        let upperArm: Double
        let forearm: Double
        let thigh: Double
        let shin: Double
        let neck: Double
        let deltoidX: Double
        let deltoidY: Double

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
        let build = build ?? Build(t, lean: isMira)
        if drawsAura {
            aura(50, 72, radius: lerp(40, 62, t), glow, opacity: lerp(0.15, 0.55, t))
        }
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

        capsule(50, 28, 50, 37, width: build.neck, body)
        if isMira {
            ellipse(50, 19, 10.5, 11, body)
            capsule(58, 14, 63, 34, width: 6, body)
        }
        ellipse(50, 21, lerp(9, 9.3, t), 10, body)

        for side in [-1.0, 1.0] {
            let shoulderX = 50 + side * (shoulder - 1.5)
            let elbowX = 50 + side * (shoulder + lerp(2.5, 4, t))
            let handX = 50 + side * (shoulder + lerp(2, 3, t))
            ellipse(shoulderX, 40, build.deltoidX, build.deltoidY, body)
            capsule(shoulderX, 41, elbowX, 58, width: build.upperArm, body)
            capsule(elbowX, 58, handX, 75, width: build.forearm, body)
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

        front(build)

        // The eyes glow a little brighter as it grows.
        for side in [-1.0, 1.0] {
            ellipse(50 + side * 3.6, 21, 1.5, lerp(1.2, 1.6, t), eyes, opacity: lerp(0.6, 1, t))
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
                let shown = (t - 0.5) * 2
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
    @AppStorage(TrainingCharacter.unlockedKey) private var storedUnlocked = ""
    let form: TrainingForm
    let coins: CoinTally

    /// When the figure started moving from last week's level to today's, so the
    /// week's change shows each time Today opens.
    @State private var morphStart: Date?
    @State private var isSettled = false
    @State private var isBreathing = false
    @State private var showsDetails = false

    private var character: TrainingCharacter { TrainingCharacter(stored: stored) }

    private var balance: Int {
        TrainingCharacter.balance(
            earned: coins.earned, unlocked: TrainingCharacter.unlocked(from: storedUnlocked)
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
        .accessibilityLabel(
            "\(character.name), rank \(form.rank.letter). \(trendText). \(caption). "
                + CoinBadge.spoken(balance)
        )
        .accessibilityHint("Shows how your character changes")
        .onAppear(perform: playWeek)
        .task(id: morphStart) {
            guard morphStart != nil else { return }
            try? await Task.sleep(for: .seconds(Self.morphDelay + Self.morphDuration))
            isSettled = true
        }
        .sheet(isPresented: $showsDetails) {
            TrainingCharacterDetails(form: form, coins: coins)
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

    /// How far through the current rank, for the bar. Full at a secret rank.
    private var rankProgress: Double {
        guard !form.rank.isSecret else { return 1 }
        let span = 1 / Double(TrainingRank.byLevel.count)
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
    let coins: CoinTally

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gutter) {
                    if form.rank.isSecret {
                        SecretRankNote(rank: form.rank)
                    }
                    TrainingCharacterExplainer()
                    TrainingCharacterPicker(level: form.level, coins: coins)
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
                "Coins unlock more characters. You get 1 for each day you log a workout, "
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
    let level: Double
    let coins: CoinTally

    /// The locked character tapped, while its unlock question shows.
    @State private var offered: TrainingCharacter?
    /// Bumped on each unlock, for the success haptic.
    @State private var unlocks = 0

    private var selected: TrainingCharacter { TrainingCharacter(stored: stored) }
    private var unlocked: Set<TrainingCharacter> { TrainingCharacter.unlocked(from: storedUnlocked) }
    private var balance: Int { TrainingCharacter.balance(earned: coins.earned, unlocked: unlocked) }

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
            CharacterFigure(character: character, level: level)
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
            TrainingCharacterPicker(level: form.level, coins: model.coins)
            TrainingCharacterExplainer()
        }
    }
}
