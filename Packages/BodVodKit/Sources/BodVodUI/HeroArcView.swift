import BodVodCore
import SwiftUI

/// Today is still the workout launcher. The arc is an optional layer over its
/// existing log, check-in, schedule and hero, not a second workout planner.
struct HeroArcCard: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel
    @State private var showsCampaign = false
    @State private var showsCheckIn = false

    private var arc: HeroArc {
        HeroArc.build(sessions: model.sessions, profile: model.profile, asOf: model.asOf)
    }

    var body: some View {
        let story = arc
        if let chapter = story.currentChapter, let day = story.todayQuest {
            VStack(alignment: .leading, spacing: 12) {
                Button { showsCampaign = true } label: {
                    HStack(alignment: .center, spacing: 12) {
                        ArcSigil(chapter: chapter)
                            .frame(width: 60, height: 60)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("HERO ARC  /  CHAPTER \(chapter.index + 1)")
                                .font(Theme.caption.weight(.semibold))
                                .foregroundStyle(Theme.system.resolve(scheme))
                            Text(chapter.title)
                                .font(Theme.title)
                                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                            Text("Day \(day.date.day) · \(story.xp) arc XP")
                                .font(Theme.caption)
                                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                                .monospacedDigit()
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the monthly arc map")

                Text("DAILY MISSIONS")
                    .font(Theme.caption.weight(.semibold))
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))

                Button { showsCheckIn = true } label: {
                    mission("Assess your aura", subtitle: "Tell BodVod how you feel",
                            xp: 20, done: day.checkedIn, symbol: "waveform.path")
                }
                .buttonStyle(.plain)
                if day.recovery && !day.trained {
                    Button { showsCheckIn = true } label: {
                        mission("Restore your energy", subtitle: "Mark today as a rest day in check-in",
                                xp: 80, done: day.cleared, symbol: "moon.zzz.fill")
                    }
                    .buttonStyle(.plain)
                } else {
                    mission("Complete your training", subtitle: "Finish a workout, at your own pace",
                            xp: 80, done: day.cleared, symbol: "bolt.fill")
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(chapter.boss, systemImage: "shield.lefthalf.filled")
                            .font(Theme.headline)
                        Spacer()
                        Text(chapter.bossDefeated ? "CLEARED" : "\(min(chapter.clearedDays, chapter.target))/\(chapter.target)")
                            .font(Theme.caption.weight(.bold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    QuestProgressBar(fraction: min(1, Double(chapter.clearedDays) / Double(chapter.target)))
                    Text("Boss progress comes from distinct training or intentional recovery days. +100 XP at the gate.")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(Theme.surfaceRaised.resolve(scheme), in: RoundedRectangle(cornerRadius: 14))
            }
            .card()
            .sheet(isPresented: $showsCampaign) {
                HeroArcJournal(model: model)
            }
            .sheet(isPresented: $showsCheckIn) {
                NavigationStack {
                    ScrollView { ReadinessRow(model: model).padding(Theme.gutter) }
                        .background(Theme.plane.resolve(scheme))
                        .navigationTitle("Aura check-in")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { showsCheckIn = false }
                            }
                        }
                }
            }
        }
    }

    private func mission(_ title: String, subtitle: String, xp: Int, done: Bool, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : symbol)
                .font(.title3)
                .foregroundStyle(done ? Theme.statusInk(Theme.statusGood, scheme) : Theme.system.resolve(scheme))
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Theme.headline)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                Text(subtitle)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Text(done ? "+\(xp) XP" : "\(xp) XP")
                .font(Theme.caption.weight(.semibold))
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? "Complete" : "Available")
    }
}

/// Original comic-book sigils for the stages. Their geometry, design and names
/// are BodVod's, not a recreation of a franchise's character or another app.
private struct ArcSigil: View {
    @Environment(\.colorScheme) private var scheme
    let chapter: HeroArc.Chapter

    var body: some View {
        let colors: [Color] = [Color(hex: 0xE77446), Color(hex: 0x38BFEF),
                               Color(hex: 0x9A81F8), Color(hex: 0xF1CB68),
                               Color(hex: 0xF0956E)]
        let color = colors[min(chapter.index, 4)]
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: [color.opacity(0.35), Color(hex: 0x141624)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(color.opacity(0.7), lineWidth: 1)
            GeometryReader { proxy in
                Path { path in
                    let w = proxy.size.width, h = proxy.size.height
                    path.move(to: CGPoint(x: 0, y: h * 0.72))
                    path.addLine(to: CGPoint(x: w, y: h * 0.05))
                    path.move(to: CGPoint(x: 0, y: h * 0.95))
                    path.addLine(to: CGPoint(x: w, y: h * 0.28))
                }
                .stroke(color.opacity(0.25), lineWidth: 2)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            Image(systemName: chapter.symbol)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(color)
                .shadow(color: color.opacity(0.65), radius: 10)
        }
        .accessibilityHidden(true)
    }
}

private struct HeroArcJournal: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TrainingCharacter.storageKey) private var stored = TrainingCharacter.kai.rawValue
    @AppStorage(TrainingCharacter.shownKey) private var showsCharacter = true
    @Bindable var model: AppModel

    var body: some View {
        let arc = HeroArc.build(sessions: model.sessions, profile: model.profile, asOf: model.asOf)
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 16) {
                        if showsCharacter {
                            CharacterFigure(character: TrainingCharacter(stored: stored), level: model.trainingForm.level)
                                .frame(width: 70, height: 98)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("THE ASCENSION SAGA")
                                .font(Theme.title)
                                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                            Text(model.asOf.formatted(.dateTime.month(.wide).year()))
                                .font(Theme.caption)
                                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                            Text("\(arc.xp) XP  ·  \(arc.bossesDefeated)/\(arc.chapters.count) gates cleared")
                                .font(Theme.headline)
                                .foregroundStyle(Theme.system.resolve(scheme))
                                .monospacedDigit()
                        }
                        Spacer(minLength: 0)
                    }
                    .card()
                    Text("Every day is a new panel in your story. Train or consciously recover; missed days never lock you out. Arc XP resets each month, while your existing hero rank and coins stay separate.")
                        .font(Theme.body)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(arc.chapters) { chapter in
                        chapterPanel(chapter, today: arc.today)
                    }
                }
                .padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            .navigationTitle("Arc journal")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func chapterPanel(_ chapter: HeroArc.Chapter, today: CalendarDay) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ArcSigil(chapter: chapter).frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("CHAPTER \(chapter.index + 1)")
                        .font(Theme.caption.weight(.semibold))
                        .foregroundStyle(Theme.system.resolve(scheme))
                    Text(chapter.title)
                        .font(Theme.title)
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                    Text(chapter.bossDefeated ? "Gate cleared" : "\(chapter.clearedDays)/\(chapter.target) days cleared")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                }
                Spacer(minLength: 0)
            }
            // Comic panels rather than the reference's 3D winding road.
            // A neutral unlogged node remains passable; the calendar never blocks
            // a new day or encourages making up a workout.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 8)], spacing: 8) {
                ForEach(chapter.days) { day in
                    dayNode(day, isToday: day.date == today)
                }
            }
            Label(chapter.bossDefeated ? "\(chapter.boss) defeated · +100 XP" : "Gate: \(chapter.boss)",
                  systemImage: chapter.bossDefeated ? "checkmark.seal.fill" : "shield.lefthalf.filled")
                .font(Theme.headline)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            QuestProgressBar(fraction: min(1, Double(chapter.clearedDays) / Double(chapter.target)))
        }
        .card()
    }

    private func dayNode(_ day: HeroArc.Day, isToday: Bool) -> some View {
        let symbol = day.trained ? "bolt.fill" : day.recoveryConfirmed ? "moon.zzz.fill"
            : day.isFuture ? "circle.dotted" : isToday ? "sparkles" : "circle"
        let label = day.trained ? "Trained" : day.recoveryConfirmed ? "Recovered"
            : day.isFuture ? "Upcoming" : isToday ? "Today" : "Unlogged"
        return VStack(spacing: 5) {
            Text("\(day.date.day)").font(Theme.headline).monospacedDigit()
            Image(systemName: symbol).font(.body.weight(.semibold))
            if day.cleared { Text("+\(day.xp)").font(.caption2).monospacedDigit() }
            else { Text(isToday ? "NOW" : " ").font(.caption2) }
        }
        .foregroundStyle(day.cleared || isToday ? Theme.system.resolve(scheme) : Theme.inkMuted.resolve(scheme))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Theme.surfaceRaised.resolve(scheme), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isToday ? Theme.system.resolve(scheme) : Color.clear, lineWidth: 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Day \(day.date.day), \(label), \(day.xp) XP")
    }
}
