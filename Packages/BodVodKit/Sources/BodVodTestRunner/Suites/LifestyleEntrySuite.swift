import BodVodCore
import Foundation

private let logDay = CalendarDay(year: 2026, month: 2, day: 8)!
private let morning = logDay.at(ClockTime(hour: 7, minute: 0), in: .current)

let lifestyleEntrySuite = TestSuite(
    "Lifestyle log",
    [
        TestCase("a day can be edited, skipped or cleared without changing adjacent days") { t in
            let previous = LifestyleEntry(day: logDay.adding(days: -1).start(in: .current), note: "Trip")
            var entry = LifestyleEntry(day: morning, habits: [.exercise: true, .lateCaffeine: false])
            let history = [previous].upserting(entry) ?? []
            t.expectEqual(history.first?.day, Calendar.current.startOfDay(for: morning))
            t.expectEqual(history.entry(on: morning)?.habits[.lateCaffeine], false)
            t.expectEqual(history.entry(on: morning)?.habits[.alcohol], nil)
            entry.habits[.exercise] = nil
            entry.note = "  \(String(repeating: "a", count: LifestyleEntry.noteLimit + 1)) "
            let updated = history.upserting(entry) ?? []
            t.expectEqual(updated.count, 2)
            t.expectEqual(updated.first?.habits, [.lateCaffeine: false])
            t.expectEqual(updated.first?.note.count, LifestyleEntry.noteLimit)
            let blank = LifestyleEntry(day: entry.day, note: " \n")
            t.expectEqual(updated.upserting(blank), [previous])
        },

        TestCase("custom labels use one identity and reject blanks and duplicate built-ins") { t in
            guard let habit = LifestyleHabit(customName: " Read  before\nbed ") else {
                t.fail("valid custom habit rejected")
                return
            }
            t.expectEqual(habit.displayName, "Read before bed")
            t.expectEqual(habit, LifestyleHabit(customName: "read before BED"))
            t.expectEqual(LifestyleHabit(rawValue: habit.rawValue), habit)
            t.expect(LifestyleHabit(customName: "  \n ") == nil, "blank accepted")
            t.expect(LifestyleHabit(customName: "EXERCISE") == nil, "duplicate accepted")
            let long = String(repeating: "a", count: LifestyleHabit.customNameLimit + 1)
            t.expect(LifestyleHabit(customName: long) == nil, "long label accepted")
        },

        TestCase("manual sleep must be a real interval ending on the journal day") { t in
            for seconds in [-1.0, 0, 59, 86_401] {
                t.expect(
                    ManualSleep(start: morning.addingTimeInterval(-seconds), end: morning) == nil,
                    "invalid duration: \(seconds)"
                )
            }
            let sleep = ManualSleep(start: morning.addingTimeInterval(-27_000), end: morning)
            let entry = LifestyleEntry(day: morning, manualSleep: sleep)
            t.expectClose(sleep?.hours ?? -1, 7.5)
            t.expect(!entry.isEmpty, "manual sleep alone saves a day")
            t.expectEqual([LifestyleEntry]().upserting(entry), [entry])
            let wrongDay = LifestyleEntry(day: logDay.adding(days: 1).start(in: .current), manualSleep: sleep)
            t.expect([LifestyleEntry]().upserting(wrongDay) == nil, "mismatched day accepted")
            let data = try JSONEncoder().encode(wrongDay)
            let decoded = try? JSONDecoder().decode(LifestyleEntry.self, from: data)
            t.expect(decoded == nil, "mismatched day restored")
        },

        TestCase("backup includes manual sleep and custom answers and omits Health") { t in
            let custom = LifestyleHabit(customName: "Evening walk")!
            let entry = LifestyleEntry(
                day: morning, habits: [custom: true, .lateMeal: false], note: "Felt rested",
                manualSleep: ManualSleep(start: morning.addingTimeInterval(-28_800), end: morning)
            )
            var profile = UserProfile(lifestyleEntries: [entry])
            profile.health = HealthSnapshot(readAt: morning, sleepHours: 4, hrvMs: 37)
            let data = try DataTransfer.export(
                profile: profile, recovery: RecoveryProfile(), sessions: [], exportedAt: morning
            )
            let text = String(decoding: data, as: UTF8.self)
            t.expect(text.contains("custom:Evening walk"), "custom answer has a readable key")
            t.expect(!text.contains("hrvMs") && !text.contains("sleepHours"), "Health leaked")
            let archive = try DataTransfer.archive(from: data)
            t.expectEqual(archive.profile.lifestyleEntries, [entry])
            t.expect(archive.profile.health == nil, "Health restored")
            let legacy = try JSONDecoder().decode(UserProfile.self, from: Data("{}".utf8))
            t.expect(legacy.lifestyleEntries.isEmpty, "legacy profile did not default to empty")
        },

        TestCase("restoring an older file keeps local days and replaces only matching days") { t in
            let yesterday = logDay.adding(days: -1).start(in: .current)
            let recent = LifestyleEntry(day: morning, note: "Recent")
            let older = LifestyleEntry(day: yesterday, note: "Older")
            let current = UserProfile(lifestyleEntries: [recent, older])
            let legacy = ExportArchive(
                exportedAt: morning, profile: UserProfile(), recovery: RecoveryProfile(), sessions: []
            )
            t.expectEqual(legacy.mergingLifestyle(from: current).profile.lifestyleEntries, [recent, older])
            let replacement = LifestyleEntry(day: yesterday, habits: [.daylight: true])
            let archive = ExportArchive(
                exportedAt: morning, profile: UserProfile(lifestyleEntries: [replacement]),
                recovery: RecoveryProfile(), sessions: []
            )
            let merged = archive.mergingLifestyle(from: current).profile
            t.expectEqual(merged.lifestyleEntries, [recent, replacement])
            t.expectEqual(archive.mergingLifestyle(from: merged).profile, merged, "idempotent import")
        },

        TestCase("only the newest unique days count toward the journal limit") { t in
            var days = (0...LifestyleEntry.retentionDays).map {
                LifestyleEntry(day: logDay.adding(days: -$0).start(in: .current), note: "Entry")
            }
            days.append(LifestyleEntry(day: morning, note: "Edited"))
            let profile = UserProfile(lifestyleEntries: days)
            t.expectEqual(profile.lifestyleEntries.count, LifestyleEntry.retentionDays)
            t.expectEqual(profile.lifestyleEntries.first?.note, "Edited")
            t.expectEqual(profile.lifestyleEntries.last?.id, logDay.adding(days: 1 - LifestyleEntry.retentionDays))
        },
    ]
)
