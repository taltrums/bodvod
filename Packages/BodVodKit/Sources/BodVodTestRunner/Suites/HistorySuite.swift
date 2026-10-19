import BodVodCore
import Foundation

// Correcting the log, and the Settings the engine cannot learn from it: equipment,
// exclusions, priorities, and bodyweight. The rule under all of it is that nothing
// downstream of the log is stored, so these check that a correction reaches
// everything that came from the value it corrects.

private let historyCatalog = ExerciseCatalog.bundled
private let historyEpoch = Date(timeIntervalSince1970: 1_750_000_000)

private func historyDaysAgo(_ days: Double) -> Date {
    historyEpoch.addingTimeInterval(-days * 24 * 3600)
}

/// One exercise, one set per (reps, kg) pair, all logged.
private func loggedSession(
    _ exerciseID: String,
    _ sets: [(reps: Int, kg: Double)],
    at date: Date
) -> WorkoutSession {
    WorkoutSession(
        startedAt: date,
        endedAt: date.addingTimeInterval(3600),
        title: "Test",
        entries: [
            ExerciseEntry(
                exerciseID: exerciseID,
                order: 0,
                sets: sets.map {
                    SetRecord(
                        kind: .working, reps: $0.reps, weightKg: $0.kg, rir: 2,
                        isCompleted: true, completedAt: date
                    )
                }
            ),
        ],
        bodyweightKg: 80
    )
}

private func heaviest(_ exerciseID: String, in sessions: [WorkoutSession]) -> PersonalRecord? {
    RecordDetector.records(in: sessions, catalog: historyCatalog)
        .first { $0.exerciseID == exerciseID && $0.kind == .heaviestWeight }
}

let historySuite = TestSuite(
    "History",
    [
        // MARK: - Correcting a session

        TestCase("a corrected set keeps to what a set can be") { t in
            var session = loggedSession("barbell-bench-press", [(8, 60)], at: historyDaysAgo(1))
            let entry = session.entries[0]
            let set = entry.sets[0]

            t.expect(
                session.updateSet(id: set.id, inEntry: entry.id, reps: 10, weightKg: 62.5, rir: 1),
                "the set is found"
            )
            t.expectEqual(session.entries[0].sets[0].reps, 10, "reps")
            t.expectClose(session.entries[0].sets[0].weightKg, 62.5, "weight")
            t.expectEqual(session.entries[0].sets[0].rir, 1, "RIR")

            session.updateSet(id: set.id, inEntry: entry.id, reps: -3, weightKg: -10, rir: 14)
            t.expectEqual(session.entries[0].sets[0].reps, 0, "no negative reps")
            t.expectClose(session.entries[0].sets[0].weightKg, 0, "no negative weight")
            t.expectEqual(session.entries[0].sets[0].rir, SetRecord.rirRange.upperBound, "RIR held in range")

            session.updateSet(id: set.id, inEntry: entry.id, weightKg: .nan)
            t.expectClose(session.entries[0].sets[0].weightKg, 0, "a non-number is ignored")

            t.expect(session.setRIR(nil, forSet: set.id, inEntry: entry.id), "RIR can be cleared")
            t.expectEqual(session.entries[0].sets[0].rir, nil, "back to not recorded")

            let unknown = UUID()
            let before = session
            t.expect(!session.updateSet(id: unknown, inEntry: entry.id, reps: 5), "an unknown set")
            t.expect(!session.updateSet(id: set.id, inEntry: unknown, reps: 5), "an unknown exercise")
            t.expect(!session.setRIR(3, forSet: unknown, inEntry: entry.id), "an unknown set's RIR")
            t.expectEqual(session, before, "and nothing changed")
        },

        TestCase("removing a set takes the exercise with its last one") { t in
            var session = loggedSession("barbell-bench-press", [(8, 60), (8, 60)], at: historyDaysAgo(1))
            let entry = session.entries[0]

            t.expect(session.removeSet(id: entry.sets[0].id, inEntry: entry.id), "first set removed")
            t.expectEqual(session.entries.count, 1, "the exercise stays while a set is left")
            t.expectEqual(session.completedSetCount, 1, "one set left")

            t.expect(session.removeSet(id: entry.sets[1].id, inEntry: entry.id), "last set removed")
            t.expect(session.entries.isEmpty, "an exercise with nothing logged is not kept")
            t.expect(!session.removeSet(id: entry.sets[1].id, inEntry: entry.id), "it is gone")

            var other = loggedSession("barbell-row", [(10, 50)], at: historyDaysAgo(2))
            t.expect(other.removeEntry(id: other.entries[0].id), "a whole exercise")
            t.expect(other.entries.isEmpty, "is removed")
            t.expect(!other.removeEntry(id: UUID()), "an unknown one is refused")
        },

        TestCase("a session is rated from 1 to 10, or not at all") { t in
            var session = loggedSession("barbell-bench-press", [(8, 60)], at: historyDaysAgo(1))
            session.setSessionRPE(7.5)
            t.expectEqual(session.sessionRPE, 7.5, "a rating")
            session.setSessionRPE(12)
            t.expectEqual(session.sessionRPE, WorkoutSession.sessionRPERange.upperBound, "held at the top")
            session.setSessionRPE(0)
            t.expectEqual(session.sessionRPE, WorkoutSession.sessionRPERange.lowerBound, "and the bottom")
            session.setSessionRPE(nil)
            t.expectEqual(session.sessionRPE, nil, "cleared")
            session.setSessionRPE(.infinity)
            t.expectEqual(session.sessionRPE, nil, "a non-number clears rather than being stored")
        },

        TestCase("fixing a mis-logged set takes back the record it earned") { t in
            let honest = loggedSession("barbell-bench-press", [(5, 80)], at: historyDaysAgo(4))
            // 800 typed for 80.
            var typo = loggedSession("barbell-bench-press", [(5, 800)], at: historyDaysAgo(1))

            t.expectClose(
                heaviest("barbell-bench-press", in: [honest, typo])?.value ?? 0, 800, tolerance: 0.001,
                "the typo is a record"
            )

            let entry = typo.entries[0]
            typo.updateSet(id: entry.sets[0].id, inEntry: entry.id, weightKg: 80)

            let fixed = heaviest("barbell-bench-press", in: [honest, typo])
            t.expectClose(fixed?.value ?? 0, 80, tolerance: 0.001, "the record is the real weight")
            t.expectEqual(fixed?.sessionID, honest.id, "and belongs to the session that set it first")
        },

        TestCase("removing a set that never happened takes its volume with it") { t in
            let date = historyDaysAgo(1)
            var session = loggedSession("barbell-bench-press", [(8, 60), (8, 60), (8, 60)], at: date)
            let before = VolumeAccounting.trailingWeek(
                sessions: [session], catalog: historyCatalog, endingAt: historyEpoch
            )[.chest] ?? 0

            let entry = session.entries[0]
            session.removeSet(id: entry.sets[2].id, inEntry: entry.id)
            let after = VolumeAccounting.trailingWeek(
                sessions: [session], catalog: historyCatalog, endingAt: historyEpoch
            )[.chest] ?? 0

            t.expectGreater(before, 0, "the bench counted toward chest")
            t.expectClose(after, before * 2 / 3, "two of three sets still count")
        },

        // MARK: - Reading it back

        TestCase("history reads newest first, a month at a time") { t in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
            func day(_ month: Int, _ day: Int, _ hour: Int) -> Date {
                calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))
                    ?? historyEpoch
            }

            let lateAugust = loggedSession("barbell-row", [(8, 60)], at: day(8, 31, 23))
            let earlySeptember = loggedSession("barbell-row", [(8, 60)], at: day(9, 1, 1))
            let midSeptember = loggedSession("barbell-row", [(8, 60), (8, 60)], at: day(9, 15, 9))

            let newest = WorkoutHistory.newestFirst([earlySeptember, lateAugust, midSeptember])
            t.expectEqual(
                newest.map(\.id), [midSeptember.id, earlySeptember.id, lateAugust.id],
                "newest first"
            )

            let months = WorkoutHistory.months(
                [lateAugust, midSeptember, earlySeptember], calendar: calendar
            )
            t.expectEqual(months.count, 2, "two months")
            t.expectEqual(months.first?.start, day(9, 1, 0), "September first")
            t.expectEqual(
                months.first?.sessions.map(\.id), [midSeptember.id, earlySeptember.id],
                "newest first within the month"
            )
            t.expectEqual(months.first?.setCount, 3, "its sets add up")
            t.expectEqual(months.last?.sessions.map(\.id), [lateAugust.id], "an hour before midnight is August")
        },

        TestCase("two workouts at the same instant always read in the same order") { t in
            let date = historyDaysAgo(2)
            let a = loggedSession("barbell-row", [(8, 60)], at: date)
            let b = loggedSession("barbell-row", [(8, 60)], at: date)
            t.expectEqual(
                WorkoutHistory.newestFirst([a, b]).map(\.id),
                WorkoutHistory.newestFirst([b, a]).map(\.id),
                "the input order does not decide it"
            )
        },

        // MARK: - Equipment

        TestCase("each quick setup is recognised, and anything else is custom") { t in
            // The beach has the same equipment as bodyweight only, so equipment alone
            // reads as bodyweight only; the profile keeps which one was picked.
            for preset in EquipmentPreset.allCases where preset != .beach {
                t.expectEqual(EquipmentPreset.matching(preset.equipment), preset, preset.displayName)
                t.expectEqual(
                    EquipmentPreset.matching(preset.equipment.subtracting([.none])), preset,
                    "\(preset.displayName) without \"no equipment\" listed"
                )
            }
            t.expectEqual(EquipmentPreset.matching(EquipmentPreset.beach.equipment), .bodyweight,
                          "the beach's equipment alone reads as bodyweight only")
            t.expectEqual(
                EquipmentPreset.matching(Equipment.homeGym.union([.barbell])), nil,
                "a home gym with a barbell is custom"
            )
        },

        TestCase("switching gear back on restores loading a bodyweight setup cleared") { t in
            let bare = EquipmentProfile.bodyweightOnly
            let home = bare.with(available: Equipment.homeGym)
            let defaults = EquipmentProfile()

            t.expectEqual(home.available, Equipment.homeGym, "the new equipment")
            t.expectEqual(home.plates, defaults.plates, "plates are back")
            t.expectClose(home.dumbbellIncrementKg, defaults.dumbbellIncrementKg, "dumbbell steps")
            t.expectClose(home.dumbbellMaxKg, defaults.dumbbellMaxKg, "and range")

            var mine = EquipmentProfile(barbellKg: 15, dumbbellIncrementKg: 2, dumbbellMaxKg: 30)
            mine = mine.with(available: Equipment.homeGym)
            t.expectClose(mine.barbellKg, 15, "your own bar is kept")
            t.expectClose(mine.dumbbellIncrementKg, 2, "your own dumbbell steps are kept")
            t.expectClose(mine.dumbbellMaxKg, 30, "and your heaviest pair")
        },

        TestCase("restored loading is in your units") { t in
            var profile = UserProfile(units: .imperial, equipment: .bodyweightOnly)
            profile.setAvailableEquipment(Equipment.homeGym)
            t.expectEqual(
                profile.equipment.plates, EquipmentProfile.standardImperialPlates, "pound plates"
            )
            t.expectClose(
                profile.equipment.dumbbellIncrementKg, Mass.kg(fromPounds: 5), "5 lb dumbbell steps"
            )

            var metric = UserProfile(units: .metric, equipment: .bodyweightOnly)
            metric.setAvailableEquipment(Equipment.homeGym)
            t.expectEqual(
                metric.equipment.plates, EquipmentProfile.standardMetricPlates, "kilogram plates"
            )
        },

        TestCase("no equipment is always available") { t in
            var profile = UserProfile()
            profile.setAvailableEquipment([.dumbbell])
            t.expect(profile.equipment.available.contains(.none), "kept")
            t.expect(profile.equipment.available.contains(.dumbbell), "and the dumbbells")
            t.expect(
                historyCatalog.exercise(id: "push-up").map(profile.permits) ?? false,
                "so push-ups are still on offer"
            )
        },

        TestCase("a home gym still trains every part of the body") { t in
            var profile = UserProfile()
            profile.setAvailableEquipment(Equipment.homeGym)
            let open = historyCatalog.exercises(permittedBy: profile)

            for region in BodyRegion.allCases where region != .other {
                t.expect(
                    open.contains { exercise in
                        exercise.primaryMuscles.contains { $0.region == region }
                    },
                    "\(region.displayName) has something"
                )
            }

            let plan = WorkoutGenerator.generate(
                profile: profile, history: [], catalog: historyCatalog, asOf: historyEpoch
            )
            t.expect(!plan.picks.isEmpty, "and a plan can be made")
            t.expect(
                plan.picks.allSatisfy { $0.exercise.isAvailable(with: Equipment.homeGym) },
                "from home equipment only"
            )
        },

        // MARK: - Exclusions and priorities

        TestCase("a ruled-out muscle cannot also be a priority") { t in
            var profile = UserProfile()
            t.expect(profile.setMuscle(.frontDelts, prioritised: true), "prioritised")
            profile.setMuscle(.frontDelts, excluded: true)
            t.expect(profile.excludedMuscles.contains(.frontDelts), "ruled out")
            t.expect(!profile.priorityMuscles.contains(.frontDelts), "which drops the priority")
            t.expect(!profile.setMuscle(.frontDelts, prioritised: true), "and refuses it again")
            t.expect(!profile.priorityMuscles.contains(.frontDelts), "still not a priority")

            profile.setMuscle(.frontDelts, excluded: false)
            t.expect(profile.setMuscle(.frontDelts, prioritised: true), "allowed back, it can be one")
            t.expect(profile.setMuscle(.frontDelts, prioritised: false), "and stop being one")
            t.expect(profile.priorityMuscles.isEmpty, "gone")
        },

        TestCase("ruling out Front Delts removes every press") { t in
            // The Settings screen and its ⓘ both say this. Hold them to it.
            let presses = historyCatalog.exercises.filter {
                $0.pattern == .horizontalPush || $0.pattern == .verticalPush
            }
            t.expectGreater(presses.count, 0, "the catalog has presses")

            let removed = Set(historyCatalog.exercises(ruledOutBy: .frontDelts).map(\.id))
            var profile = UserProfile(experience: .advanced)
            profile.setMuscle(.frontDelts, excluded: true)
            for press in presses {
                t.expect(removed.contains(press.id), "\(press.name) is removed")
                t.expect(!profile.permits(press), "\(press.name) is not offered")
            }
        },

        TestCase("an exercise ruled out by name is never suggested") { t in
            let history = [
                loggedSession("barbell-bench-press", [(8, 60), (8, 60), (8, 60)], at: historyDaysAgo(8)),
            ]
            let before = WorkoutGenerator.generate(
                profile: UserProfile(), history: history, catalog: historyCatalog, asOf: historyEpoch
            )
            let picked = before.picks.map(\.exercise.id)
            guard let target = picked.first else {
                t.fail("expected a plan to rule something out of")
                return
            }

            var profile = UserProfile()
            profile.setExercise(target, excluded: true)
            let after = WorkoutGenerator.generate(
                profile: profile, history: history, catalog: historyCatalog, asOf: historyEpoch
            )
            t.expect(!after.picks.contains { $0.exercise.id == target }, "\(target) is left out")
            t.expect(!after.picks.isEmpty, "and something else takes its place")

            profile.setExercise("not-in-the-catalog", excluded: true)
            t.expectEqual(
                profile.excludedExercises(in: historyCatalog).map(\.id), [target],
                "unknown ids are not listed"
            )
            profile.setExercise(target, excluded: false)
            t.expect(!profile.excludedExerciseIDs.contains(target), "and it can be allowed back")
        },

        TestCase("the priority numbers are the generator's") { t in
            t.expect(
                WorkoutGenerator.priorityDeficitSaturationSets
                    < WorkoutGenerator.deficitSaturationSets,
                "a priority reaches full urgency sooner"
            )
            t.expectGreater(WorkoutGenerator.priorityDeficitMultiplier, 1, "and counts for more")
            t.expect(
                WorkoutGenerator.priorityTargetWeight > 0 && WorkoutGenerator.priorityTargetWeight < 1,
                "and keeps a gentler pull of its own past the minimum"
            )
            t.expect(
                WorkoutGenerator.priorityTargetWeightBeforeMinimums > 0
                    && WorkoutGenerator.priorityTargetWeightBeforeMinimums
                        < WorkoutGenerator.priorityTargetWeight,
                "gentler still while other minimums are being covered"
            )
        },

        // MARK: - Bodyweight and typed numbers

        TestCase("a bodyweight has to be one a person could weigh") { t in
            var profile = UserProfile()
            t.expect(profile.setBodyweight(80), "80 kg")
            t.expectEqual(profile.bodyweightKg, 80, "set")
            t.expect(!profile.setBodyweight(10), "10 kg is refused")
            t.expect(!profile.setBodyweight(900), "so is 900")
            t.expect(!profile.setBodyweight(.nan), "and a non-number")
            t.expectEqual(profile.bodyweightKg, 80, "keeping the last good one")
            t.expect(profile.setBodyweight(nil), "it can be cleared")
            t.expectEqual(profile.bodyweightKg, nil, "cleared")
        },

        TestCase("typed numbers accept either decimal separator and nothing else") { t in
            t.expectEqual(NumberEntry.decimal("80,5"), 80.5, "a comma")
            t.expectEqual(NumberEntry.decimal("80.5"), 80.5, "a point")
            t.expectEqual(NumberEntry.decimal(" 72 "), 72, "spaces around it")
            t.expectEqual(NumberEntry.decimal("80."), 80, "half-typed")
            t.expectEqual(NumberEntry.decimal(".5"), 0.5, "a leading point")
            for junk in ["", " ", ".", "1.2.3", "1e3", "-5", "abc", "inf", "nan", "٣"] {
                t.expectEqual(NumberEntry.decimal(junk), nil, "\"\(junk)\" is refused")
            }
            t.expectEqual(NumberEntry.whole("12"), 12, "whole")
            for junk in ["", "1.5", "-2", "12a", "99999999999999999999999"] {
                t.expectEqual(NumberEntry.whole(junk), nil, "\"\(junk)\" is not a whole number")
            }
        },
    ]
)
