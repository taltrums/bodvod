import BodVodCore
import Foundation

// Small helpers around a workout: plate loading, your own exercise notes, workout
// reminders, the bodyweight log, and where you train.

private let extrasNow = Date(timeIntervalSince1970: 1_750_000_000)

let extrasSuite = TestSuite(
    "Extras",
    [
        TestCase("plates for a barbell set, each side") { t in
            let gear = EquipmentProfile()
            guard let summary = PlateMath.loadingSummary(
                for: 62.5, style: .barbell, equipment: gear, units: .metric
            ) else { return t.fail("no summary for 62.5 kg") }
            t.note(summary)
            t.expect(summary.hasPrefix("Each side: "), "says it is per side")
            t.expect(summary.contains("1.25"), "uses the small plate")
            t.expect(!summary.contains("on the bar"), "exact, so no correction")

            let off = PlateMath.loadingSummary(
                for: 101, style: .barbell, equipment: gear, units: .metric
            )
            t.expect(off?.contains("on the bar") == true, "says what the bar will weigh")

            t.expect(PlateMath.loadingSummary(
                for: 20, style: .barbell, equipment: gear, units: .metric
            ) == nil, "the bare bar needs no plates")
            t.expect(PlateMath.loadingSummary(
                for: 30, style: .dumbbellPair, equipment: gear, units: .metric
            ) == nil, "only barbells")
            t.expect(PlateMath.loadingSummary(
                for: 0, style: .barbell, equipment: gear, units: .metric
            ) == nil, "no weight yet")
        },

        TestCase("exercise notes are trimmed, capped, cleared and saved") { t in
            var profile = UserProfile()
            profile.setNote("  Seat on 4  ", for: "leg-press")
            t.expectEqual(profile.exerciseNotes["leg-press"], "Seat on 4", "trimmed")
            profile.setNote(String(repeating: "a", count: 500), for: "leg-press")
            t.expectEqual(profile.exerciseNotes["leg-press"]?.count,
                          UserProfile.exerciseNoteLimit, "capped")
            profile.setNote("Wide grip", for: "lat-pulldown")
            profile.setNote("   ", for: "leg-press")
            t.expect(profile.exerciseNotes["leg-press"] == nil, "blank clears it")

            let restored = try JSONDecoder().decode(
                UserProfile.self, from: try JSONEncoder().encode(profile)
            )
            t.expectEqual(restored.exerciseNotes, ["lat-pulldown": "Wide grip"], "saved")
        },

        TestCase("reminders: suggested days, triggers and limits") { t in
            t.expectEqual(WorkoutReminderSchedule.suggestedWeekdays(daysPerWeek: 3), [2, 4, 6],
                          "Monday, Wednesday, Friday")
            for days in 1...7 {
                t.expectEqual(
                    WorkoutReminderSchedule.suggestedWeekdays(daysPerWeek: days).count, days,
                    "\(days) days"
                )
            }
            t.expect(WorkoutReminderSchedule().triggers.isEmpty, "off by default")

            let on = WorkoutReminderSchedule(isOn: true, weekdays: [1, 2, 9], hour: 30, minute: 15)
            t.expectEqual(on.weekdays, [1, 2], "a day that doesn't exist is dropped")
            t.expectEqual(on.hour, 23, "hour kept in range")
            t.expectEqual(on.triggers.map(\.weekday), [2, 1], "Monday first")
            t.expect(on.triggers.allSatisfy { $0.hour == 23 && $0.minute == 15 }, "the time")

            let restored = try JSONDecoder().decode(
                WorkoutReminderSchedule.self, from: try JSONEncoder().encode(on)
            )
            t.expectEqual(restored, on, "saved")
        },

        TestCase("bodyweight log: one a day, refused typos, a trend") { t in
            var profile = UserProfile()
            let day = 24.0 * 3600
            t.expect(profile.recordBodyweight(80, on: extrasNow.addingTimeInterval(-10 * day)),
                     "first")
            t.expect(profile.recordBodyweight(79, on: extrasNow), "today")
            t.expect(profile.recordBodyweight(78.5, on: extrasNow.addingTimeInterval(60)),
                     "again today")
            t.expect(!profile.recordBodyweight(5, on: extrasNow), "a typo is refused")
            t.expectEqual(profile.bodyweightLog.map(\.kg), [80, 78.5], "one a day, latest kept")
            t.expectEqual(profile.bodyweightKg, 78.5, "and it is the current bodyweight")
            t.expectEqual(
                profile.bodyweightTrend(days: 5, before: extrasNow).map(\.kg), [78.5],
                "only the window asked for"
            )

            for index in 0..<(UserProfile.bodyweightLogLimit + 10) {
                profile.recordBodyweight(70, on: extrasNow.addingTimeInterval(Double(index) * day))
            }
            t.expectEqual(profile.bodyweightLog.count, UserProfile.bodyweightLogLimit, "capped")

            let restored = try JSONDecoder().decode(
                UserProfile.self, from: try JSONEncoder().encode(profile)
            )
            t.expectEqual(restored.bodyweightLog, profile.bodyweightLog, "saved")
        },

        TestCase("a picked place is kept, even when its equipment matches another") { t in
            var profile = UserProfile()
            t.expectEqual(profile.usualPlace, .fullGym, "a new profile trains at a full gym")

            profile.setPlace(.beach)
            t.expectEqual(profile.usualPlace, .beach, "the beach, not bodyweight only")
            t.expectEqual(profile.equipment.available, Equipment.bodyweightOnly, "no equipment")
            let restored = try JSONDecoder().decode(
                UserProfile.self, from: try JSONEncoder().encode(profile)
            )
            t.expectEqual(restored.usualPlace, .beach, "saved")

            profile.setAvailableEquipment([.none, .dumbbell])
            t.expectEqual(profile.usualPlace, nil, "changed equipment is custom, not the beach")

            profile.setPlace(.park)
            t.expectEqual(profile.usualPlace, .park, "the park")
            t.expect(profile.equipment.available.contains(.pullUpBar), "with its bars")

            let answers = OnboardingAnswers(equipment: .beach)
            t.expectEqual(
                answers.applied(to: UserProfile(), on: extrasNow).usualPlace, .beach,
                "picked in the first-launch questions"
            )
        },

        TestCase("profiles saved before places existed read as before") { t in
            let old = Data(#"{"goal":"strength"}"#.utf8)
            let profile = try JSONDecoder().decode(UserProfile.self, from: old)
            t.expectEqual(profile.trainingPlace, nil, "no place picked")
            t.expectEqual(profile.usualPlace, .fullGym, "read from the equipment")
        },

        TestCase("a workout somewhere else today uses only what is there") { t in
            let catalog = ExerciseCatalog.bundled
            let gym = UserProfile(bodyweightKg: 75)
            t.expectEqual(gym.training(at: nil), gym, "no place keeps your own")
            t.expectEqual(gym.training(at: .fullGym), gym, "nor does your usual place")

            for place in [EquipmentPreset.park, .beach] {
                let away = gym.training(at: place)
                t.expectEqual(away.goal, gym.goal, "\(place.displayName): the rest is yours")
                let picks = WorkoutGenerator.generate(
                    profile: away, history: [], catalog: catalog, asOf: extrasNow
                ).picks
                t.expect(!picks.isEmpty, "\(place.displayName): still a workout")
                for pick in picks {
                    t.expect(
                        pick.exercise.equipment.isSubset(of: place.equipment),
                        "\(place.displayName): \(pick.exercise.name) needs only what is there"
                    )
                }
            }
        },

        TestCase("the park and the beach have lifts for every part of a workout") { t in
            let catalog = ExerciseCatalog.bundled
            func patterns(_ place: EquipmentPreset) -> Set<MovementPattern> {
                Set(catalog.exercises(availableWith: place.equipment).map(\.pattern))
            }
            for pattern in [MovementPattern.squat, .lunge, .singleLegHinge, .ankleExtension,
                            .horizontalPush, .spinalFlexion, .rotation] {
                t.expect(patterns(.beach).contains(pattern),
                         "the beach has \(pattern.displayName)")
            }
            for pattern in [MovementPattern.horizontalPull, .verticalPull, .lunge] {
                t.expect(patterns(.park).contains(pattern),
                         "the park has \(pattern.displayName)")
            }
        },
    ]
)
