import BodVodCore
import SwiftUI

/// Optional walking quest: same Health reads and coins as the rest of BodVod,
/// an original retro athletics world instead of a new tracking service.
struct WalkingTrailCard: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage("walkingTrail.dailyGoal") private var goal = WalkingTrail.defaultGoal
    @AppStorage(TrainingCharacter.storageKey) private var stored = TrainingCharacter.kai.rawValue
    @State private var showsTrail = false
    @Bindable var model: AppModel

    private var trail: WalkingTrail? {
        guard let reading = model.walkingTrailReading else { return nil }
        return WalkingTrail(total: Double(reading.totalSteps), today: Double(reading.todaySteps),
                            goal: goal, readAt: reading.readAt, asOf: Date())
    }

    var body: some View {
        Button { showsTrail = true } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("WALK QUEST").font(Theme.caption.weight(.bold))
                            .foregroundStyle(Theme.system.resolve(scheme))
                        Text(trail?.world.title ?? "Iron District").font(Theme.title)
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
                AthleticWorldScene(world: trail?.world ?? .ironDistrict,
                                   progress: trail?.worldProgress ?? 0,
                                   character: TrainingCharacter(stored: stored))
                    .frame(height: 138)
                if let trail {
                    HStack {
                        Text("\(trail.todaySteps.formatted()) / \(trail.goal.formatted()) steps today")
                            .font(Theme.headline).monospacedDigit()
                        Spacer(minLength: 4)
                        if trail.dailyCleared {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(Theme.statusInk(Theme.statusGood, scheme))
                        }
                    }
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    QuestProgressBar(fraction: trail.dailyProgress)
                } else {
                    Text("Connect Apple Health or sync to start your journey.")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .card()
        .accessibilityHint("Open the walking adventure")
        .sheet(isPresented: $showsTrail) { WalkingTrailDetail(model: model) }
    }
}

private struct WalkingTrailDetail: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("walkingTrail.dailyGoal") private var goal = WalkingTrail.defaultGoal
    @AppStorage(TrainingCharacter.storageKey) private var stored = TrainingCharacter.kai.rawValue
    @State private var refreshing = false
    @Bindable var model: AppModel

    private var trail: WalkingTrail? {
        guard let r = model.walkingTrailReading else { return nil }
        return WalkingTrail(total: Double(r.totalSteps), today: Double(r.todaySteps),
                            goal: goal, readAt: r.readAt, asOf: Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("WORLD \(trail.map { $0.world.rawValue + 1 } ?? 1) / 5")
                            .font(Theme.caption.weight(.bold))
                            .foregroundStyle(Theme.system.resolve(scheme))
                        Text(trail?.world.title ?? "Iron District")
                            .font(Theme.title).foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        Text(trail?.world.subtitle ?? "The strength yard")
                            .font(Theme.body).foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        AthleticWorldScene(world: trail?.world ?? .ironDistrict,
                                           progress: trail?.worldProgress ?? 0,
                                           character: TrainingCharacter(stored: stored))
                            .frame(height: 214)
                        if let trail {
                            Text("\(trail.stepsInWorld.formatted()) / \(WalkingTrail.stepsPerWorld.formatted()) world steps · Lap \(trail.lap)")
                                .font(Theme.caption).monospacedDigit()
                                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                            QuestProgressBar(fraction: trail.worldProgress)
                            Text("Next checkpoint in \(trail.stepsToCheckpoint.formatted()) steps")
                                .font(Theme.headline).foregroundStyle(Theme.inkPrimary.resolve(scheme))
                            Text("\(trail.checkpoints.formatted()) checkpoints cleared · \(trail.totalSteps.formatted()) journey steps")
                                .font(Theme.caption).foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        } else {
                            Text("Your route is waiting for a fresh step reading. No fitness data is assumed.")
                                .font(Theme.body).foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        }
                    }
                    .card()
                    VStack(alignment: .leading, spacing: 10) {
                        Text("DAILY WALK MISSION").font(Theme.headline)
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        if let trail {
                            Text(trail.dailyCleared ? "Mission cleared!" : "\(trail.todaySteps.formatted()) steps today")
                                .font(Theme.title).foregroundStyle(Theme.system.resolve(scheme))
                            QuestProgressBar(fraction: trail.dailyProgress)
                            Text("Last synced \(trail.readAt.formatted(.dateTime.hour().minute()))")
                                .font(Theme.caption).foregroundStyle(Theme.inkMuted.resolve(scheme))
                        }
                        Picker("Daily step goal", selection: $goal) {
                            ForEach(WalkingTrail.goalOptions, id: \.self) { option in
                                Text("\(option.formatted()) steps").tag(option)
                            }
                        }
                        .pickerStyle(.menu)
                        Text("Make the goal yours. Rest when you need it; there is no lost progress or penalty for taking time off.")
                            .font(Theme.caption).foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    }
                    .card()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ATHLETIC WORLD TOUR").font(Theme.headline)
                            .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        ForEach(WalkingTrail.World.allCases, id: \.rawValue) { world in
                            HStack(spacing: 10) {
                                Image(systemName: world == trail?.world ? "figure.run.circle.fill"
                                      : (world.rawValue < (trail?.world.rawValue ?? 0) ? "checkmark.circle.fill" : "circle"))
                                    .foregroundStyle(Theme.system.resolve(scheme)).font(.title2)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(world.title).font(Theme.headline)
                                    Text(world.subtitle).font(Theme.caption)
                                }
                                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                                Spacer(minLength: 4)
                                Text("\(((world.rawValue + 1) * WalkingTrail.stepsPerWorld).formatted())")
                                    .font(Theme.caption).monospacedDigit()
                                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            }
                        }
                        Text("Each world spans 25,000 cumulative steps; after five worlds a new lap begins. One coin per 10,000 steps is unchanged. No extra tracking or storage.")
                            .font(Theme.caption).foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    }
                    .card()
                    if model.isAppleHealthAvailable {
                        Button {
                            Task {
                                if model.usesAppleHealth { await refresh() }
                                else { await model.connectAppleHealth() }
                            }
                        } label: {
                            Label(model.usesAppleHealth ? "Sync steps" : "Connect Apple Health",
                                  systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.primary)
                        .disabled(refreshing)
                    } else {
                        Text("Apple Health steps are available on compatible iPhones.")
                            .font(Theme.caption).foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    }
                }.padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            .navigationTitle("Hero trail")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            // Refresh only while this screen is visible and active; no background
            // tracking or fake ticker. The landscape moves only on new Health data.
            .task(id: phase) {
                guard phase == .active, model.usesAppleHealth else { return }
                while !Task.isCancelled {
                    await refresh()
                    do { try await Task.sleep(for: .seconds(60)) } catch { break }
                }
            }
        }
    }

    private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        await model.refreshWalkingTrail()
        refreshing = false
    }
}

/// A tiny original 16-bit-inspired fitness world. The course scrolls with step
/// progress, not a timer; its athlete is a cosmetic version of the selected hero.
private struct AthleticWorldScene: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let world: WalkingTrail.World
    let progress: Double
    let character: TrainingCharacter

    var body: some View {
        TrailPixels(world: world, progress: progress, character: character)
            .id(world.rawValue)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.65), value: progress)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .accessibilityHidden(true)
    }
}

private struct TrailPixels: View, Animatable {
    let world: WalkingTrail.World
    // Animation only interpolates this scalar; it must not touch main-actor state.
    nonisolated var progress: Double
    let character: TrainingCharacter
    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            // 192 x 96 virtual pixels. Render rectangular pixels without using
            // franchise assets, fonts, pipes, blocks, or mascots.
            let sx = size.width / 192
            let sy = size.height / 96
            let palettes: [[UInt32]] = [
                [0x131B35, 0x35436B, 0xFC9365, 0x554D69, 0xDC6951],
                [0x112D45, 0x207A83, 0x92E8B8, 0x285F65, 0xCE6E50],
                [0x171A3C, 0x46396F, 0xF2A5C2, 0x3B406B, 0x8885EB],
                [0x202047, 0x62394D, 0xFFB459, 0x574967, 0xDB6C45],
                [0x182D4E, 0x466E91, 0xFCE19A, 0x395773, 0x8CB7D4]
            ]
            let p = palettes[world.rawValue]
            let sky = Color(hex: p[0]), far = Color(hex: p[1]), glow = Color(hex: p[2])
            let near = Color(hex: p[3]), track = Color(hex: p[4])
            let shadow = Color(hex: 0x101623), white = Color(hex: 0xF6E8D3)
            func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: Color) {
                context.fill(Path(CGRect(x: round(CGFloat(x) * sx), y: round(CGFloat(y) * sy),
                                         width: ceil(CGFloat(w) * sx), height: ceil(CGFloat(h) * sy))),
                             with: .color(color))
            }

            rect(0, 0, 192, 96, sky)
            rect(0, 28, 192, 44, far.opacity(0.36))
            rect(0, 48, 192, 26, far.opacity(0.44))
            // Stepped sunset/moon and speed-line clouds.
            rect(142, 8, 23, 23, glow.opacity(0.10))
            rect(146, 9, 15, 21, glow)
            rect(143, 12, 21, 15, glow)
            for i in 0..<6 {
                let x = Double(i * 39) - (progress * 18).truncatingRemainder(dividingBy: 39)
                rect(x, Double(12 + i % 3 * 7), 20, 2, white.opacity(0.20))
                rect(x + 7, Double(15 + i % 3 * 7), 12, 1, white.opacity(0.14))
            }
            // World-specific silhouette: racks, stands, rooftops, dojo roofs,
            // and mountain terraces. Layered motion creates parallax.
            for i in -1..<10 {
                let x = Double(i * 27) - (progress * 79).truncatingRemainder(dividingBy: 27)
                let columnPhase: Int = (i + 1) * 5
                let worldPhase: Int = world.rawValue * 3
                let heightPixels: Int = 10 + (columnPhase + worldPhase) % 19
                let h = Double(heightPixels)
                switch world {
                case .ironDistrict:
                    rect(x, 67 - h, 18, h, far)
                    rect(x + 2, 65 - h, 3, h, near)
                    rect(x + 13, 65 - h, 3, h, near)
                    rect(x, 64 - h, 18, 2, glow.opacity(0.55))
                case .sprintCity:
                    rect(x, 61 - h / 2, 24, h / 2 + 7, far)
                    for j in 0..<3 {
                        rect(x + Double(j * 3), 56 - h / 2 + Double(j * 3),
                             Double(24 - j * 3), 2, near)
                    }
                    rect(x + 4, 29, 2, 35, near)
                    rect(x + 1, 27, 8, 2, glow.opacity(0.7))
                case .rooftopCircuit:
                    rect(x, 65 - h, 21, h, far)
                    rect(x + 3, 69 - h, 3, 4, glow.opacity(0.55))
                    rect(x + 12, 69 - h, 3, 4, glow.opacity(0.55))
                    rect(x + 8, 61 - h, 2, 5, near)
                case .thunderDojo:
                    rect(x + 4, 56, 18, 11, far)
                    rect(x, 53, 26, 3, near)
                    rect(x + 3, 50, 20, 3, near)
                    rect(x + 7, 47, 12, 3, glow.opacity(0.8))
                    rect(x + 11, 57, 4, 10, glow.opacity(0.45))
                case .summitArena:
                    rect(x, 63 - h, 26, h + 4, far)
                    rect(x + 5, 59 - h, 16, 4, far)
                    rect(x + 9, 55 - h, 8, 4, white.opacity(0.7))
                }
            }

            rect(0, 67, 192, 5, near)
            rect(0, 72, 192, 24, track)
            rect(0, 72, 192, 2, glow)
            rect(0, 83, 192, 2, white.opacity(0.8))
            rect(0, 95, 192, 1, shadow)
            // Track dashes, gym equipment and gates move past the fixed hero as
            // cumulative steps increase. Five genuine checkpoints per world.
            let scroll = progress * 520
            for i in -1..<18 {
                let x = Double(i * 19) - scroll.truncatingRemainder(dividingBy: 19)
                rect(x, 90, 10, 1, white.opacity(0.7))
            }
            for i in -1..<7 {
                let x = Double(i * 40) - scroll.truncatingRemainder(dividingBy: 40)
                rect(x + 9, 62, 5, 7, shadow)
                rect(x + 24, 62, 5, 7, shadow)
                rect(x + 11, 65, 16, 2, white.opacity(0.75))
                rect(x + 8, 63, 2, 5, glow)
                rect(x + 28, 63, 2, 5, glow)
            }
            // Travel marker passes visible milestone arches as the real total
            // passes 5k intervals. The first arch is the next milestone.
            for marker in 1...5 {
                let x = 62 + Double(marker) * 104 - scroll
                if x > -16 && x < 192 {
                    rect(x - 2, 47, 4, 25, shadow)
                    rect(x + 12, 47, 4, 25, shadow)
                    rect(x - 2, 44, 18, 4, glow)
                    rect(x + 1, 48, 12, 2, white.opacity(0.8))
                    rect(x + 5, 51, 4, 4, glow)
                }
            }
            // Pixel-athlete styles map to the eight original characters. Ember
            // and Pebble remain their own flame/crystal silhouettes.
            let heroColors: [UInt32] = [0x4AB8EA, 0xE97DC8, 0xF79B4B, 0x6CB5D3,
                                       0xE2B94F, 0x65E3E4, 0xE47858, 0xA38BF1]
            let index = TrainingCharacter.allCases.firstIndex(of: character) ?? 0
            let hero = Color(hex: heroColors[index])
            let hx = 59.0, hy = 70.0
            rect(hx - 8, hy, 20, 2, shadow.opacity(0.85))
            let stride = Int(progress * 240) % 2 == 0
            switch character {
            case .ember:
                rect(hx - 5, hy - 10, 15, 9, hero)
                rect(hx - 2, hy - 16, 10, 9, hero)
                rect(hx + 2, hy - 21, 4, 9, glow)
                rect(hx - 1, hy - 9, 7, 7, glow)
                rect(hx + 5, hy - 8, 2, 2, shadow)
            case .pebble:
                rect(hx - 6, hy - 11, 17, 10, hero)
                rect(hx - 4, hy - 17, 13, 8, near)
                rect(hx + 1, hy - 23, 5, 8, glow)
                rect(hx - 2, hy - 13, 2, 2, white)
                rect(hx + 6, hy - 13, 2, 2, white)
                rect(hx - 5, hy - 2, 5, 2, shadow)
                rect(hx + 5, hy - 2, 5, 2, shadow)
            default:
                // Athletic runner: original capeless or caped silhouette with
                // readable limbs, highlights, and contrasting track shoes.
                if character == .vanguard || character == .shade {
                    rect(hx - 8, hy - 21, 8, 15, hero.opacity(0.65))
                    rect(hx - 11, hy - 17, 6, 8, hero.opacity(0.50))
                }
                rect(hx - 3, hy - 30, 12, 10, shadow)
                rect(hx, hy - 27, 10, 9, hero)
                rect(hx + 7, hy - 24, 3, 2, white)
                rect(hx - 4, hy - 19, 14, 11, hero)
                rect(hx - 2, hy - 18, 4, 9, white.opacity(0.45))
                rect(hx - 8, hy - 17, 5, 4, hero)
                rect(hx + 8, hy - 15, 5, 4, hero)
                rect(hx + (stride ? -5 : 3), hy - 8, 5, 6, hero)
                rect(hx + (stride ? 3 : -5), hy - 7, 5, 6, near)
                rect(hx + (stride ? -7 : 1), hy - 2, 7, 2, white)
                rect(hx + (stride ? 4 : -5), hy - 1, 7, 2, white.opacity(0.75))
            }
        }
    }
}
