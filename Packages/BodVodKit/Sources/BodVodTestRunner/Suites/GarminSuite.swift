import BodVodCore
import Foundation

private func watchSession() -> WorkoutSession {
    let work = SetRecord(reps: 8, weightKg: 60)
    return WorkoutSession(
        startedAt: Date(timeIntervalSince1970: 1_750_000_000), title: "Push & pull",
        entries: [
            ExerciseEntry(exerciseID: "barbell-bench-press", order: 0, sets: [
                SetRecord(kind: .warmup, reps: 10, weightKg: 25), work, SetRecord(reps: 8, weightKg: 60)
            ], supersetGroup: 1, targetRestSeconds: 90),
            ExerciseEntry(exerciseID: "pull-up", order: 1, sets: [
                SetRecord(reps: 5, weightKg: -5)
            ], supersetGroup: 1, targetRestSeconds: 120)
        ],
        bodyweightKg: 77, origin: .generated
    )
}

private func receipt(_ id: UUID, _ rows: [Any]) -> [Any] {
    ["BV1.done", id.uuidString, 1_750_000_010, 1_750_000_300, 8, rows]
}

let garminSuite = TestSuite("Garmin", [
    TestCase("orders uneven supersets, shortens warm-up rests and preserves identity") { t in
        let session = watchSession()
        let plan = try GarminWorkout(session, units: .metric, catalog: .bundled)
        t.expectEqual(plan.message[1] as? String, session.id.uuidString)
        t.expectEqual(plan.message[3] as? String, "kg")
        t.expectEqual(plan.message[5] as? [[Int]], [
            [0, 0, 10, 2500, WarmUp.restSeconds, 1, 1],
            [0, 1, 8, 6000, 0, 1, 0],
            [1, 0, 5, -500, 120, 2, 0],
            [0, 2, 8, 6000, 90, 1, 0]
        ])
        let packet = receipt(session.id, [
            [0, 0, 10, 2500, -1, 1_750_000_030],
            [0, 1, 7, 6250, 1, 1_750_000_120],
            [1, 0, 6, -750, 0, 1_750_000_170]
        ])
        let result = try GarminWorkout.Result(packet as NSArray)
        let saved = try plan.finished(with: result)
        t.expectEqual(saved.id, session.id)
        t.expectEqual(saved.entries.first?.sets.last?.id, session.entries[0].sets[1].id)
        t.expectEqual(saved.completedSetCount, 3)
        t.expectEqual(saved.completedSets.count, 2)
        t.expectEqual(saved.totalVolumeLoadKg, 437.5)
        t.expectEqual(saved.entries.last?.sets.first?.weightKg, -7.5)
        t.expectEqual(saved.entries.first?.sets.first?.rir, nil)
        t.expectEqual(saved.entries.first?.sets.last?.rir, 1)
        t.expectEqual(saved.sessionRPE, 8)
        t.expectEqual(saved.duration, 290)
        t.expectEqual(saved.bodyweightKg, 77)
        t.expectEqual(saved.origin, .generated)
        t.expectEqual(result.acknowledgement, ["BV1.saved", session.id.uuidString])
        t.expectEqual(try plan.finished(with: result), saved, "retry keeps session and set IDs")
    },
    TestCase("restored draft keeps watch units and discards skipped sets") { t in
        let session = watchSession()
        let draft = WorkoutDraft(session: session, garminUnits: .imperial, savedAt: session.startedAt)
        let restored = try JSONDecoder().decode(WorkoutDraft.self, from: JSONEncoder().encode(draft))
        t.expectEqual(restored.garminUnits, .imperial)
        let plan = try GarminWorkout(restored.session, units: restored.garminUnits ?? .metric, catalog: .bundled)
        t.expectEqual(plan.message[3] as? String, "lb")
        let result = try GarminWorkout.Result(receipt(session.id, [
            [0, 1, 9, 13500, 2, 1_750_000_270]
        ]))
        let saved = try plan.finished(with: result)
        t.expectClose(saved.completedSets.first?.set.weightKg ?? 0, Mass.kg(fromPounds: 135))
        t.expectEqual(saved.entries.count, 1)
        t.expectEqual(saved.entries.first?.supersetGroup, nil)
        t.expectEqual(draft.restored(history: [saved], now: Date()), nil)
    },
    TestCase("rejects malformed, stale, reordered and repeated sets without partial imports") { t in
        let session = watchSession()
        let plan = try GarminWorkout(session, units: .metric, catalog: .bundled)
        let time = 1_750_000_020
        let row = [0, 1, 8, 6000, 2, time]
        let invalid: [[Any]] = [
            [], [row, row], [[0, 0, 5, 2000, 1, time]], [[1, 0, 5, 0, 1, time], row],
            [[0, 3, 8, 6000, 2, time]], [[0, 1, 8, -100, 2, time]],
            [[0, 1, 8, 6000, 11, time]], [[0, 1, true, 6000, 2, time] as [Any]],
            [[0, 1, 1.5, 6000, 2, time] as [Any]], [[0, 1, 8, 6000, 2, time - 200]],
            [row, [1, 0, 5, 0, -1, time - 2]], [[0, 1, 8, Int.max, 2, time]]
        ]
        for rows in invalid {
            t.expect((try? plan.finished(with: GarminWorkout.Result(receipt(session.id, rows)))) == nil,
                     "accepted invalid rows \(rows)")
        }
        let stale = try GarminWorkout.Result(receipt(UUID(), [row]))
        t.expect((try? plan.finished(with: stale)) == nil, "old draft rejected")
    },
    TestCase("rejects unsupported or already started plans without truncating") { t in
        var session = watchSession()
        session.entries[0].sets[0].isCompleted = true
        t.expect((try? GarminWorkout(session, units: .metric, catalog: .bundled)) == nil, "set logged")
        session.entries[0].sets = Array(repeating: SetRecord(reps: 5), count: 48)
        t.expect((try? GarminWorkout(session, units: .metric, catalog: .bundled)) == nil, "too many sets")
        session.entries[0].sets = [SetRecord(reps: 5, weightKg: .nan)]
        t.expect((try? GarminWorkout(session, units: .metric, catalog: .bundled)) == nil, "invalid weight")
    }
])
