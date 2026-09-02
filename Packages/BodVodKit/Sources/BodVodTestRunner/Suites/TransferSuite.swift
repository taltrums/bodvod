import BodVodCore
import Foundation

// Moving history between devices, and getting it back after a reinstall.

private let transferEpoch = Date(timeIntervalSince1970: 1_750_000_000)

private func transferSession(
    daysAgo: Double,
    weightKg: Double = 100,
    reps: Int = 8,
    id: UUID = UUID()
) -> WorkoutSession {
    let start = transferEpoch.addingTimeInterval(-daysAgo * 24 * 3600)
    return WorkoutSession(
        id: id,
        startedAt: start,
        endedAt: start.addingTimeInterval(3600),
        title: "Session",
        entries: [
            ExerciseEntry(
                exerciseID: "barbell-bench-press",
                order: 0,
                sets: [
                    SetRecord(kind: .warmup, reps: 10, weightKg: weightKg * 0.5, rir: 5,
                              isCompleted: true, completedAt: start),
                    SetRecord(kind: .working, reps: reps, weightKg: weightKg, rir: 2,
                              isCompleted: true, completedAt: start.addingTimeInterval(300)),
                ]
            )
        ],
        bodyweightKg: 78,
        sessionRPE: 7,
        origin: .generated
    )
}

private func exportFixture(
    sessions: [WorkoutSession],
    profile: UserProfile = UserProfile(goal: .strength, experience: .advanced,
                                       units: .imperial, bodyweightKg: 81)
) throws -> Data {
    try DataTransfer.export(
        profile: profile,
        recovery: RecoveryProfile(muscleHalfLifeHours: [.quads: 42], scale: 1.3),
        sessions: sessions,
        exportedAt: transferEpoch
    )
}

let transferSuite = TestSuite(
    "Transfer",
    [
        // MARK: - Round trip

        TestCase("a full history survives export and import") { t in
            // The whole point: reinstall the app, import the file, and be where you
            // left off.
            let original = [
                transferSession(daysAgo: 30, weightKg: 90),
                transferSession(daysAgo: 14, weightKg: 95),
                transferSession(daysAgo: 2, weightKg: 100, reps: 12),
            ]
            let data = try exportFixture(sessions: original)
            let archive = try DataTransfer.archive(from: data)

            t.expectEqual(archive.sessionCount, 3, "all three sessions travelled")
            t.expectEqual(archive.schemaVersion, BodVod.schemaVersion, "version stamped")
            t.expectEqual(archive.profile.goal, .strength, "profile travelled")
            t.expectEqual(archive.profile.units, .imperial, "units travelled")
            t.expectClose(archive.profile.bodyweightKg ?? -1, 81, "bodyweight travelled")
            t.expectClose(archive.recovery.scale, 1.3, "recovery scale travelled")
            t.expectClose(
                archive.recovery.muscleHalfLifeHours[.quads] ?? -1, 42,
                "per-muscle override travelled"
            )

            // Oldest first, as documented.
            t.expect(
                archive.sessions[0].startedAt < archive.sessions[2].startedAt,
                "ordered oldest first"
            )

            // Set kinds must survive, or a warmup starts counting as volume.
            guard let entry = archive.sessions.last?.entries.first else {
                t.fail("entry lost")
                return
            }
            t.expectEqual(entry.sets.first?.kind, .warmup, "warmup stayed a warmup")
            t.expectEqual(entry.sets.last?.kind, .working, "working stayed working")
            t.expectEqual(entry.sets.last?.reps, 12, "reps survived")
        },

        TestCase("the engine cannot tell imported history from local") { t in
            // A round trip that preserves fields but changes engine output is still a
            // broken round trip.
            let catalog = ExerciseCatalog.bundled
            let original = [
                transferSession(daysAgo: 6, weightKg: 95),
                transferSession(daysAgo: 2, weightKg: 100),
            ]
            let archive = try DataTransfer.archive(from: try exportFixture(sessions: original))
            let restored = archive.sessions

            let before = FatigueModel.state(
                at: transferEpoch, sessions: original, catalog: catalog
            )
            let after = FatigueModel.state(
                at: transferEpoch, sessions: restored, catalog: catalog
            )
            t.expectClose(after.systemic, before.systemic, tolerance: 1e-6, "systemic fatigue")
            t.expectClose(
                after.fatigue(for: .chest), before.fatigue(for: .chest),
                tolerance: 1e-6, "chest fatigue"
            )

            let volumeBefore = VolumeAccounting.trailingWeek(
                sessions: original, catalog: catalog, endingAt: transferEpoch
            )
            let volumeAfter = VolumeAccounting.trailingWeek(
                sessions: restored, catalog: catalog, endingAt: transferEpoch
            )
            t.expectClose(
                volumeAfter[.chest] ?? -1, volumeBefore[.chest] ?? -2,
                tolerance: 1e-6, "weekly chest volume"
            )

            // Records are recomputed rather than shipped, so they must match too.
            let recordsBefore = RecordDetector.records(in: original, catalog: catalog)
            let recordsAfter = RecordDetector.records(in: restored, catalog: catalog)
            t.expectEqual(
                Set(recordsBefore.map(\.slotID)), Set(recordsAfter.map(\.slotID)),
                "the same records are derived from the imported log"
            )
        },

        TestCase("two exports of unchanged data are byte-identical") { t in
            // Deterministic output is what makes an export diffable, and what stops a
            // backup tool seeing spurious changes every time.
            let sessions = [
                transferSession(daysAgo: 5, id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!),
                transferSession(daysAgo: 1, id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!),
            ]
            let first = try exportFixture(sessions: sessions)
            // Reversed input order must not change the output.
            let second = try exportFixture(sessions: sessions.reversed())
            t.expectEqual(first, second, "ordering is normalised, so bytes match")
        },

        TestCase("the file is readable JSON, not an opaque blob") { t in
            // Data ownership means opening your own file without this app.
            let data = try exportFixture(sessions: [transferSession(daysAgo: 1)])
            guard let text = String(data: data, encoding: .utf8) else {
                t.fail("not even UTF-8")
                return
            }
            t.expect(text.contains("\"schemaVersion\""), "version is legible")
            t.expect(text.contains("\"sessions\""), "sessions are legible")
            t.expect(text.contains("barbell-bench-press"), "exercise slugs are legible")
            t.expect(text.contains("\n"), "pretty-printed rather than one long line")
            // ISO dates, not seconds since a reference nobody remembers.
            t.expect(text.contains("2025-"), "dates are ISO-8601: \(text.prefix(0))")
            t.expect(
                !text.contains("personalRecords"),
                "records are derived, so they are not shipped"
            )
        },

        // MARK: - Import hardening

        TestCase("a newer schema is refused, not guessed at") { t in
            // A half-imported history is worse than a failed import: you do not notice
            // until the numbers have been wrong for months.
            let future = #"{"schemaVersion":99,"exportedAt":"2026-01-01T00:00:00Z"}"#
            var refused = false
            do {
                _ = try DataTransfer.archive(from: Data(future.utf8))
            } catch let error as ArchiveError {
                if case let .unsupportedSchema(found, supported) = error {
                    refused = true
                    t.expectEqual(found, 99, "reports what it found")
                    t.expectEqual(supported, BodVod.schemaVersion, "and what it supports")
                }
            }
            t.expect(refused, "a v99 file must be refused")
        },

        TestCase("junk and oversized files are refused before decoding") { t in
            for junk in ["", "{}", "not json at all", #"{"sessions":[]}"#, "[1,2,3]"] {
                var threw = false
                do {
                    _ = try DataTransfer.archive(from: Data(junk.utf8))
                } catch {
                    threw = true
                }
                t.expect(threw, "should refuse: \(junk.prefix(20))")
            }

            // Size is checked first, so a huge file never reaches the decoder.
            let oversized = Data(repeating: 0x20, count: ExportArchive.maximumBytes + 1)
            var tooLarge = false
            do {
                _ = try DataTransfer.archive(from: oversized)
            } catch let error as ArchiveError {
                if case .tooLarge = error { tooLarge = true }
            }
            t.expect(tooLarge, "an oversized file is refused on size, not on parse")
        },

        TestCase("a hostile archive cannot crash the engine") { t in
            // Import is the one genuinely untrusted channel, so the clamps have to hold
            // on this path too.
            let hostile = #"""
            {
              "schemaVersion": 1,
              "exportedAt": "2026-01-01T00:00:00Z",
              "profile": {
                "equipment": {
                  "plates": [{"weightKg": 1e12, "countPerSide": 999999}]
                }
              },
              "recovery": {"scale": 99},
              "sessions": [{
                "startedAt": "2025-06-01T10:00:00Z",
                "entries": [{
                  "exerciseID": "barbell-bench-press",
                  "sets": [{"kind":"working","reps":-9,"weightKg":1e17,"isCompleted":true}]
                }]
              }],
              "customExercises": []
            }
            """#
            let archive = try DataTransfer.archive(from: Data(hostile.utf8))

            // Clamps applied on the way in.
            for plate in archive.profile.equipment.plates {
                t.expect(plate.countPerSide <= 100, "plate count bounded")
                t.expect(plate.weightKg <= 1000, "plate weight bounded")
            }
            t.expect(archive.recovery.scale <= 2.0, "recovery scale clamped")
            t.expectEqual(
                archive.sessions.first?.entries.first?.sets.first?.reps, 0,
                "negative reps floored"
            )

            // And the engine runs over it without trapping.
            let catalog = ExerciseCatalog.bundled
            let fatigue = FatigueModel.state(
                at: transferEpoch, sessions: archive.sessions, catalog: catalog
            )
            t.expect(fatigue.systemic.isFinite, "fatigue finite")
            let generated = WorkoutGenerator.generate(
                profile: archive.profile, history: archive.sessions,
                catalog: catalog, asOf: transferEpoch
            )
            t.expect(generated.estimatedMinutes.isFinite, "generation finite")
        },

        // MARK: - Merging, not replacing

        TestCase("importing adds to local history rather than replacing it") { t in
            // Restoring a two-year-old backup must not delete last week.
            // The *same value*, not two sessions built with a matching id: entries and
            // sets carry their own UUIDs, so rebuilding one produces a session that
            // shares an id while comparing unequal — which would read as an update.
            let onBothDevices = transferSession(daysAgo: 40, weightKg: 80)
            let localOnly = transferSession(daysAgo: 1, weightKg: 105)
            let existing = [onBothDevices, localOnly]

            let fromOtherDevice = [
                onBothDevices,
                transferSession(daysAgo: 20, weightKg: 90),
                transferSession(daysAgo: 10, weightKg: 95),
            ]
            let archive = try DataTransfer.archive(
                from: try exportFixture(sessions: fromOtherDevice)
            )

            let plan = DataTransfer.plan(importing: archive, into: existing)
            t.expectEqual(plan.added.count, 2, "two sessions are new")
            t.expectEqual(plan.unchanged, 1, "one is already identical")
            t.expectEqual(plan.updated.count, 0, "none differ")
            t.expectEqual(plan.untouched, 1, "the local-only session is left alone")
            t.expectEqual(plan.changeCount, 2, "so two changes in total")

            let merged = DataTransfer.merged(importing: archive, into: existing)
            t.expectEqual(merged.count, 4, "4 unique sessions, not 5")
            t.expect(
                merged.contains { $0.id == localOnly.id },
                "the local-only session survived the import"
            )
            t.expect(
                merged.map(\.startedAt) == merged.map(\.startedAt).sorted(),
                "merged history is ordered oldest first"
            )
        },

        TestCase("the file wins where both sides have the same session") { t in
            // The user chose to import, so the incoming copy is the intended one.
            let shared = UUID()
            let mine = transferSession(daysAgo: 5, weightKg: 100, reps: 8, id: shared)
            let theirs = transferSession(daysAgo: 5, weightKg: 110, reps: 10, id: shared)

            let archive = try DataTransfer.archive(from: try exportFixture(sessions: [theirs]))
            let plan = DataTransfer.plan(importing: archive, into: [mine])
            t.expectEqual(plan.updated.count, 1, "recognised as an update, not an addition")
            t.expectEqual(plan.added.count, 0)

            let merged = DataTransfer.merged(importing: archive, into: [mine])
            t.expectEqual(merged.count, 1, "still one session")
            t.expectClose(
                merged.first?.entries.first?.sets.last?.weightKg ?? -1, 110,
                "the imported values won"
            )
        },

        TestCase("importing the same file twice changes nothing the second time") { t in
            // Idempotence: a nervous user tapping import twice must not double their
            // training volume.
            let sessions = [transferSession(daysAgo: 5), transferSession(daysAgo: 2)]
            let archive = try DataTransfer.archive(from: try exportFixture(sessions: sessions))

            let once = DataTransfer.merged(importing: archive, into: [])
            t.expectEqual(once.count, 2, "first import adds both")

            let twice = DataTransfer.merged(importing: archive, into: once)
            t.expectEqual(twice.count, 2, "second import adds nothing")

            let plan = DataTransfer.plan(importing: archive, into: once)
            t.expect(plan.isEmpty, "and the plan reports no changes")
            t.expectEqual(plan.unchanged, 2, "both recognised as already present")
        },

        TestCase("importing into an empty device restores everything") { t in
            // The reinstall case.
            let sessions = (0..<20).map { transferSession(daysAgo: Double($0) * 3 + 1) }
            let archive = try DataTransfer.archive(from: try exportFixture(sessions: sessions))

            let plan = DataTransfer.plan(importing: archive, into: [])
            t.expectEqual(plan.added.count, 20, "everything is new")
            t.expectEqual(plan.untouched, 0, "there was nothing to keep")

            let merged = DataTransfer.merged(importing: archive, into: [])
            t.expectEqual(merged.count, 20, "all restored")
        },

        // MARK: - Hand-built sessions

        TestCase("a hand-built session is recorded as freestyle, not generated") { t in
            // `origin` exists so it can eventually be answered whether generated
            // sessions produce better results for you than the ones you write yourself.
            // Recording a hand-built session as generated would make that unanswerable,
            // and it survives export so the distinction is not lost on a new device.
            let freestyle = WorkoutSession(
                startedAt: transferEpoch,
                endedAt: transferEpoch.addingTimeInterval(3600),
                title: "My workout",
                entries: [
                    ExerciseEntry(
                        exerciseID: "barbell-bench-press", order: 0,
                        sets: [SetRecord(kind: .working, reps: 8, weightKg: 100, rir: 1,
                                         isCompleted: true, completedAt: transferEpoch)]
                    )
                ],
                bodyweightKg: 78,
                origin: .freestyle
            )

            let archive = try DataTransfer.archive(
                from: try exportFixture(sessions: [freestyle])
            )
            t.expectEqual(
                archive.sessions.first?.origin, .freestyle,
                "origin survived the round trip"
            )

            // And the engine treats it identically — a hand-built session is real
            // training and must count toward volume and fatigue like any other.
            let catalog = ExerciseCatalog.bundled
            let volume = VolumeAccounting.trailingWeek(
                sessions: archive.sessions, catalog: catalog, endingAt: transferEpoch
            )
            t.expectGreater(volume[.chest] ?? 0, 0, "freestyle work counts toward volume")
            let fatigue = FatigueModel.state(
                at: transferEpoch, sessions: archive.sessions, catalog: catalog
            )
            t.expectGreater(fatigue.systemic, 0, "and toward fatigue")
            let records = RecordDetector.records(in: archive.sessions, catalog: catalog)
            t.expect(!records.isEmpty, "and can set personal records")
        },

        TestCase("the suggested filename is dated and stable") { t in
            let name = DataTransfer.suggestedFileName(for: transferEpoch)
            t.expect(name.hasPrefix("bodvod-"), "prefixed: \(name)")
            t.expect(name.hasSuffix(".json"), "and a readable extension: \(name)")
            t.expectEqual(
                name, DataTransfer.suggestedFileName(for: transferEpoch),
                "same date, same name"
            )
            t.expect(
                name != DataTransfer.suggestedFileName(
                    for: transferEpoch.addingTimeInterval(-5 * 24 * 3600)
                ),
                "a different date gives a different name, so exports do not overwrite"
            )
        },
    ]
)
