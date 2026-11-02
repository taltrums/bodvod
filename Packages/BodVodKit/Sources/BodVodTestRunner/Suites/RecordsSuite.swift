import BodVodCore
import Foundation

// Fixtures.

private let recBench = Exercise(
    id: "rec-bench",
    name: "Rec Bench Press",
    pattern: .horizontalPush,
    mechanics: .compound,
    loadStyle: .barbell,
    equipment: [.barbell, .flatBench],
    contributions: [.init(muscle: .chest, fraction: 1.0, role: .primary)]
)

private let recDumbbellCurl = Exercise(
    id: "rec-db-curl",
    name: "Rec Dumbbell Curl",
    pattern: .elbowFlexion,
    mechanics: .isolation,
    loadStyle: .dumbbellPair,
    equipment: [.dumbbell],
    contributions: [.init(muscle: .biceps, fraction: 1.0, role: .primary)]
)

private let recPushUp = Exercise(
    id: "rec-push-up",
    name: "Rec Push-Up",
    pattern: .horizontalPush,
    mechanics: .compound,
    loadStyle: .bodyweight,
    equipment: [.none],
    contributions: [.init(muscle: .chest, fraction: 1.0, role: .primary)]
)

private let recCatalog = ExerciseCatalog(
    exercises: [recBench, recDumbbellCurl, recPushUp]
)

private let recEpoch = Date(timeIntervalSince1970: 1_750_000_000)
private func recDaysAgo(_ days: Double) -> Date {
    recEpoch.addingTimeInterval(-days * 24 * 3600)
}

/// A session of one exercise with the given sets.
private func recSession(
    _ exerciseID: String,
    _ sets: [(reps: Int, weightKg: Double, kind: SetKind)],
    at date: Date,
    bodyweightKg: Double? = 78
) -> WorkoutSession {
    WorkoutSession(
        startedAt: date,
        endedAt: date.addingTimeInterval(3600),
        entries: [
            ExerciseEntry(
                exerciseID: exerciseID,
                order: 0,
                sets: sets.map { spec in
                    SetRecord(
                        kind: spec.kind, reps: spec.reps, weightKg: spec.weightKg, rir: 1,
                        isCompleted: true, completedAt: date
                    )
                }
            )
        ],
        bodyweightKg: bodyweightKg
    )
}

private func record(
    _ records: [PersonalRecord], _ kind: PRKind, weightKg: Double? = nil
) -> PersonalRecord? {
    records.first {
        $0.kind == kind && (weightKg == nil || abs($0.weightKg - weightKg!) < 0.001)
    }
}

let recordsSuite = TestSuite(
    "Records",
    [
        // MARK: - Detection

        TestCase("one set establishes every applicable record") { t in
            let sessions = [
                recSession("rec-bench", [(8, 100, .working)], at: recDaysAgo(3))
            ]
            let records = RecordDetector.records(in: sessions, catalog: recCatalog)

            t.expectClose(
                record(records, .heaviestWeight)?.value ?? -1, 100, "heaviest weight"
            )
            t.expectClose(
                record(records, .setVolume)?.value ?? -1, 800, "8 × 100 set volume"
            )
            t.expectClose(
                record(records, .repsAtWeight, weightKg: 100)?.value ?? -1, 8,
                "eight reps at 100"
            )
            // e1RM for 8 reps at 100 kg is around 125–127 by the blend.
            let estimate = record(records, .estimatedOneRepMax)?.value ?? -1
            t.expect(estimate > 100 && estimate < 140, "e1RM plausible, got \(estimate)")
        },

        TestCase("warmups and drop sets cannot set records") { t in
            // A drop set is performed pre-fatigued, so a "PR" there reflects the set
            // before it, not a gain. `eligibleForPR` is what enforces both.
            let sessions = [
                recSession(
                    "rec-bench",
                    [(20, 200, .warmup), (15, 180, .dropSet), (5, 100, .working)],
                    at: recDaysAgo(2)
                )
            ]
            let records = RecordDetector.records(in: sessions, catalog: recCatalog)

            // The 200 kg warmup and 180 kg drop set must not win anything.
            t.expectClose(
                record(records, .heaviestWeight)?.value ?? -1, 100,
                "only the working set counts"
            )
            t.expect(
                record(records, .repsAtWeight, weightKg: 200) == nil,
                "no rep record at the warmup weight"
            )
            t.expect(
                record(records, .repsAtWeight, weightKg: 180) == nil,
                "no rep record at the drop-set weight"
            )
        },

        TestCase("rep records are kept per weight, not per exercise") { t in
            // A rep record at 80 kg says nothing about one at 100 kg, so they are
            // separate slots rather than one competing number.
            let sessions = [
                recSession("rec-bench", [(12, 80, .working)], at: recDaysAgo(5)),
                recSession("rec-bench", [(5, 100, .working)], at: recDaysAgo(3)),
            ]
            let records = RecordDetector.records(in: sessions, catalog: recCatalog)

            t.expectClose(
                record(records, .repsAtWeight, weightKg: 80)?.value ?? -1, 12,
                "twelve at 80 survives"
            )
            t.expectClose(
                record(records, .repsAtWeight, weightKg: 100)?.value ?? -1, 5,
                "five at 100 is its own record"
            )
            // And the heavier day still owns the weight record.
            t.expectClose(
                record(records, .heaviestWeight)?.value ?? -1, 100, "heaviest is 100"
            )
        },

        TestCase("later sessions beat earlier ones, and ties keep the first") { t in
            let sessions = [
                recSession("rec-bench", [(5, 100, .working)], at: recDaysAgo(20)),
                recSession("rec-bench", [(5, 100, .working)], at: recDaysAgo(10)),
                recSession("rec-bench", [(5, 110, .working)], at: recDaysAgo(2)),
            ]
            let records = RecordDetector.records(in: sessions, catalog: recCatalog)

            guard let heaviest = record(records, .heaviestWeight) else {
                t.fail("expected a weight record")
                return
            }
            t.expectClose(heaviest.value, 110, "the heaviest day wins")

            // The 100 kg rep record was set the first time, not re-stamped when it
            // was matched ten days later.
            guard let reps = record(records, .repsAtWeight, weightKg: 100) else {
                t.fail("expected a rep record at 100")
                return
            }
            t.expect(
                abs(reps.achievedAt.timeIntervalSince(recDaysAgo(20))) < 3600,
                "a matched record keeps its original date"
            )
        },

        TestCase("bodyweight work gets a rep record and nothing nonsensical") { t in
            let sessions = [
                recSession("rec-push-up", [(30, 0, .working)], at: recDaysAgo(2))
            ]
            let records = RecordDetector.records(in: sessions, catalog: recCatalog)

            t.expectClose(
                record(records, .repsAtWeight, weightKg: 0)?.value ?? -1, 30,
                "thirty push-ups is the record"
            )
            // Zero-weight volume is zero, and a push-up has no heaviest weight or
            // meaningful one-rep max, so none of those should exist.
            t.expect(record(records, .heaviestWeight) == nil, "no weight record")
            t.expect(record(records, .setVolume) == nil, "no volume record")
            t.expect(record(records, .estimatedOneRepMax) == nil, "no e1RM")
            t.expectEqual(records.count, 1, "exactly one record, got \(records.count)")
        },

        TestCase("dumbbell records use the weight you would say out loud") { t in
            // Logged weight is per hand for a pair. The record reports 22.5 — what
            // is written on the dumbbell — while the e1RM goes through OneRepMax and
            // interprets the pair as 45 kg of total load.
            let sessions = [
                recSession("rec-db-curl", [(10, 22.5, .working)], at: recDaysAgo(2))
            ]
            let records = RecordDetector.records(in: sessions, catalog: recCatalog)

            t.expectClose(
                record(records, .heaviestWeight)?.value ?? -1, 22.5, "per-hand weight"
            )
            let estimate = record(records, .estimatedOneRepMax)?.value ?? -1
            t.expectGreater(estimate, 45, "e1RM is based on both hands")
        },

        TestCase("unknown exercises and empty history yield nothing") { t in
            t.expect(
                RecordDetector.records(in: [], catalog: recCatalog).isEmpty,
                "no sessions, no records"
            )

            let orphan = [
                recSession("no-such-exercise", [(8, 100, .working)], at: recDaysAgo(2))
            ]
            t.expect(
                RecordDetector.records(in: orphan, catalog: recCatalog).isEmpty,
                "records are not invented for unknown exercises"
            )

            // A logged set of zero reps is not evidence of anything.
            let zero = [recSession("rec-bench", [(0, 100, .working)], at: recDaysAgo(2))]
            t.expect(
                RecordDetector.records(in: zero, catalog: recCatalog).isEmpty,
                "zero reps sets no record"
            )
        },

        TestCase("incomplete sets set no records") { t in
            // A prescribed-but-unlogged set holds target values. Counting it would
            // hand you a PR for work you have not done.
            let planned = WorkoutSession(
                startedAt: recDaysAgo(1),
                entries: [
                    ExerciseEntry(
                        exerciseID: "rec-bench", order: 0,
                        sets: [
                            SetRecord(kind: .working, reps: 12, weightKg: 200, isCompleted: false)
                        ]
                    )
                ]
            )
            t.expect(
                RecordDetector.records(in: [planned], catalog: recCatalog).isEmpty,
                "a plan is not an achievement"
            )
        },

        // MARK: - New records

        TestCase("a new record is one that beats what came before") { t in
            let history = [
                recSession("rec-bench", [(5, 100, .working)], at: recDaysAgo(10))
            ]
            let today = recSession("rec-bench", [(5, 105, .working)], at: recDaysAgo(1))

            let fresh = RecordDetector.newRecords(
                in: today, history: history + [today], catalog: recCatalog
            )
            t.expect(!fresh.isEmpty, "beating 100 kg is a record")
            t.expectClose(
                record(fresh, .heaviestWeight)?.value ?? -1, 105, "the new weight"
            )
            t.expect(
                RecordDetector.hasNewRecords(
                    in: today, history: history + [today], catalog: recCatalog
                ),
                "and the convenience check agrees"
            )
        },

        TestCase("matching a record is not beating it") { t in
            let history = [
                recSession("rec-bench", [(5, 100, .working)], at: recDaysAgo(10))
            ]
            let today = recSession("rec-bench", [(5, 100, .working)], at: recDaysAgo(1))

            let fresh = RecordDetector.newRecords(
                in: today, history: history + [today], catalog: recCatalog
            )
            t.expect(
                record(fresh, .heaviestWeight) == nil,
                "equalling your best is not a PR"
            )
            t.expect(
                record(fresh, .repsAtWeight, weightKg: 100) == nil,
                "nor is repeating the same reps"
            )
        },

        TestCase("a lift's first time is told apart from beating something") { t in
            let first = recSession("rec-bench", [(8, 100, .working)], at: recDaysAgo(10))
            let warmUpOnly = recSession("rec-db-curl", [(10, 10, .warmup)], at: recDaysAgo(8))
            let second = recSession("rec-bench", [(8, 105, .working)], at: recDaysAgo(3))
            let all = [first, warmUpOnly, second]

            t.expect(
                RecordDetector.exercisesWithHistory(
                    in: all, before: first.startedAt, excluding: first.id
                ).isEmpty,
                "nothing came before the first session"
            )
            let beforeSecond = RecordDetector.exercisesWithHistory(
                in: all, before: second.startedAt, excluding: second.id
            )
            t.expect(beforeSecond.contains("rec-bench"), "by the second, the bench has history")
            t.expect(!beforeSecond.contains("rec-db-curl"), "warm-ups alone are not history")
            t.expect(
                RecordDetector.exercisesWithHistory(
                    in: [second], before: second.startedAt.addingTimeInterval(60),
                    excluding: second.id
                ).isEmpty,
                "and a session is never its own history"
            )
        },

        TestCase("a session is not compared against itself") { t in
            // The naive bug: include the session in its own baseline and every set
            // ties with itself, so nothing is ever a record.
            let first = recSession("rec-bench", [(8, 100, .working)], at: recDaysAgo(1))
            let fresh = RecordDetector.newRecords(
                in: first, history: [first], catalog: recCatalog
            )
            t.expect(!fresh.isEmpty, "a first session sets records")
            t.expectClose(
                record(fresh, .heaviestWeight)?.value ?? -1, 100, "its own weight"
            )
        },

        TestCase("later history does not steal a record from an earlier session") { t in
            // Asking what the middle session achieved must ignore the future.
            let old = recSession("rec-bench", [(5, 90, .working)], at: recDaysAgo(20))
            let middle = recSession("rec-bench", [(5, 100, .working)], at: recDaysAgo(10))
            let recent = recSession("rec-bench", [(5, 120, .working)], at: recDaysAgo(1))
            let all = [old, middle, recent]

            let middleRecords = RecordDetector.newRecords(
                in: middle, history: all, catalog: recCatalog
            )
            t.expectClose(
                record(middleRecords, .heaviestWeight)?.value ?? -1, 100,
                "the middle session did set a record at the time"
            )

            let oldRecords = RecordDetector.newRecords(
                in: old, history: all, catalog: recCatalog
            )
            t.expectClose(
                record(oldRecords, .heaviestWeight)?.value ?? -1, 90,
                "and so did the first"
            )
        },

        TestCase("one PR per slot, however many sets earn it") { t in
            // Three progressively heavier working sets should announce the heaviest
            // weight once, not three times.
            let today = recSession(
                "rec-bench",
                [(5, 100, .working), (5, 105, .working), (5, 110, .working)],
                at: recDaysAgo(1)
            )
            let fresh = RecordDetector.newRecords(
                in: today, history: [today], catalog: recCatalog
            )

            let weightRecords = fresh.filter { $0.kind == .heaviestWeight }
            t.expectEqual(weightRecords.count, 1, "one weight record announced")
            t.expectClose(weightRecords.first?.value ?? -1, 110, "and it is the best one")

            // Rep records are still per weight, so three distinct weights is three.
            let repRecords = fresh.filter { $0.kind == .repsAtWeight }
            t.expectEqual(repRecords.count, 3, "one rep record per distinct weight")
        },

        // MARK: - Presentation

        TestCase("records format for display in both unit systems") { t in
            let sessions = [
                recSession("rec-bench", [(8, 100, .working)], at: recDaysAgo(2))
            ]
            let records = RecordDetector.records(in: sessions, catalog: recCatalog)

            guard let heaviest = record(records, .heaviestWeight),
                  let reps = record(records, .repsAtWeight, weightKg: 100),
                  let volume = record(records, .setVolume)
            else {
                t.fail("expected all three records")
                return
            }

            t.expectEqual(heaviest.formattedValue(in: .metric), "100 kg", "metric weight")
            t.expect(
                heaviest.formattedValue(in: .imperial).contains("lb"),
                "imperial uses pounds"
            )
            t.expectEqual(reps.formattedValue(in: .metric), "8 reps", "rep count")
            t.expectEqual(reps.formattedContext(in: .metric), "at 100 kg", "rep context")
            t.expect(
                volume.formattedContext(in: .metric)?.contains("8 ×") ?? false,
                "volume context shows the set"
            )

            // Slot identity must be stable across recomputation, since records are
            // derived and every pass mints a fresh UUID.
            let again = RecordDetector.records(in: sessions, catalog: recCatalog)
            t.expectEqual(
                Set(records.map(\.slotID)), Set(again.map(\.slotID)),
                "slot ids are stable"
            )
            t.expect(
                Set(records.map(\.id)) != Set(again.map(\.id)),
                "while the UUIDs are not — which is why slotID exists"
            )
        },

        TestCase("bodyweight rep record reads as bodyweight, not 0 kg") { t in
            let sessions = [
                recSession("rec-push-up", [(30, 0, .working)], at: recDaysAgo(2))
            ]
            let records = RecordDetector.records(in: sessions, catalog: recCatalog)
            guard let reps = records.first else {
                t.fail("expected a record")
                return
            }
            t.expectEqual(reps.formattedValue(in: .metric), "30 reps")
            t.expectEqual(reps.formattedContext(in: .metric), "bodyweight", "not \"at 0 kg\"")
        },

        TestCase("records survive a realistic block of training") { t in
            // A sweep over the bundled catalog rather than fixtures: nothing here
            // should produce a non-finite value, a zero record, or a duplicate slot.
            let catalog = ExerciseCatalog.bundled
            var sessions: [WorkoutSession] = []
            for week in 0..<6 {
                sessions.append(
                    recSession(
                        "barbell-bench-press",
                        [(8, 80 + Double(week) * 2.5, .working)],
                        at: recDaysAgo(Double((6 - week) * 7))
                    )
                )
            }

            let records = RecordDetector.records(in: sessions, catalog: catalog)
            t.expect(!records.isEmpty, "six weeks of pressing sets records")

            var seen = Set<String>()
            for entry in records {
                t.expect(entry.value.isFinite, "\(entry.slotID) value is finite")
                t.expectGreater(entry.value, 0, "\(entry.slotID) value positive")
                t.expect(seen.insert(entry.slotID).inserted, "duplicate slot \(entry.slotID)")
                t.expect(entry.sessionID != nil, "\(entry.slotID) links to its session")
            }

            // The final week owns the weight record.
            t.expectClose(
                record(records, .heaviestWeight)?.value ?? -1, 92.5,
                "the last week is the heaviest"
            )
            t.note("\(records.count) records across the block")
        },
        TestCase("the sessions that beat a record match what the finish screen celebrates") { t in
            let first = recSession("rec-bench", [(8, 80, .working)], at: recDaysAgo(9))
            let same = recSession("rec-bench", [(8, 80, .working)], at: recDaysAgo(6))
            let better = recSession("rec-bench", [(8, 85, .working)], at: recDaysAgo(3))
            let newLift = recSession("rec-db-curl", [(10, 14, .working)], at: recDaysAgo(1))
            let history = [newLift, better, same, first]
            let found = RecordDetector.sessionsWithCelebratedRecords(
                in: history, catalog: recCatalog
            )
            t.expectEqual(found, [better.id], "only the heavier bench session")

            for session in history {
                let known = RecordDetector.exercisesWithHistory(
                    in: history, before: session.startedAt, excluding: session.id
                )
                let celebrated = RecordDetector.newRecords(
                    in: session, history: history, catalog: recCatalog
                ).filter { known.contains($0.exerciseID) }
                t.expectEqual(
                    found.contains(session.id), !celebrated.isEmpty,
                    "agrees with newRecords for each session"
                )
            }
        },

        TestCase("a later, weaker session at the same weight beats nothing") { t in
            let first = recSession("rec-bench", [(8, 100, .working)], at: recDaysAgo(5))
            let weaker = recSession(
                "rec-bench", [(6, 100, .working), (7, 100, .working)], at: recDaysAgo(2)
            )
            let found = RecordDetector.sessionsWithCelebratedRecords(
                in: [first, weaker], catalog: recCatalog
            )
            t.expect(found.isEmpty, "7 after 6 the same day is still short of 8")
        },
    ]
)
