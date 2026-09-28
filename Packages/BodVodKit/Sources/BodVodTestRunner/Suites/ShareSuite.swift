import BodVodCore
import Foundation

// Sharing a workout: what the card says, and how its count-up and video move. The
// drawing itself is SwiftUI; everything it shows is decided here, where it can be
// checked.

private let shareCatalog = ExerciseCatalog.bundled
private let shareStart = Date(timeIntervalSince1970: 1_750_000_000)

private func done(_ reps: Int, _ kg: Double, kind: SetKind = .working) -> SetRecord {
    SetRecord(kind: kind, reps: reps, weightKg: kg, rir: 1, isCompleted: true, completedAt: shareStart)
}

private func sharedSession(
    title: String = "Push",
    minutes: Double? = 55,
    _ entries: [(id: String, sets: [SetRecord])]
) -> WorkoutSession {
    WorkoutSession(
        startedAt: shareStart,
        endedAt: minutes.map { shareStart.addingTimeInterval($0 * 60) },
        title: title,
        entries: entries.enumerated().map { index, entry in
            ExerciseEntry(exerciseID: entry.id, order: index, sets: entry.sets)
        },
        bodyweightKg: 80
    )
}

let shareSuite = TestSuite(
    "Share",
    [
        TestCase("a share counts working sets and volume, never warm-ups") { t in
            let session = sharedSession([
                (id: "barbell-bench-press", sets: [
                    done(5, 60, kind: .warmup), done(5, 100), done(5, 100), done(5, 100),
                ]),
            ])
            let summary = ShareSummary(session: session, catalog: shareCatalog, records: 0)
            t.expectEqual(summary.workingSets, 3, "three working sets; the warm-up is not one")
            t.expectClose(summary.volumeKg, 1500, "volume is the working sets only")
            t.expectEqual(summary.lifts.first?.sets, 3, "the lift lists its working sets")
            t.expectClose(summary.lifts.first?.bestWeightKg ?? 0, 100, "the best set is a working one")
            t.expectEqual(summary.lifts.first?.name, "Barbell Bench Press", "named from the catalog")
        },

        TestCase("the best set is the heaviest, then the most reps") { t in
            let session = sharedSession([
                (id: "barbell-bench-press", sets: [done(8, 90), done(5, 100), done(6, 100), done(3, 95)]),
            ])
            let lift = ShareSummary(session: session, catalog: shareCatalog, records: 0).lifts.first
            t.expectClose(lift?.bestWeightKg ?? 0, 100, "heaviest weight first")
            t.expectEqual(lift?.bestReps, 6, "then the most reps at it")
            t.expectEqual(lift?.tracksWeight, true, "a barbell lift has a weight")
        },

        TestCase("at most five lifts are listed, in order, and the rest are counted") { t in
            let ids = [
                "barbell-bench-press", "barbell-back-squat", "barbell-row", "pull-up",
                "push-up", "plank", "side-plank",
            ]
            let session = sharedSession(ids.map { (id: $0, sets: [done(8, 20)]) })
            let summary = ShareSummary(session: session, catalog: shareCatalog, records: 0)
            t.expectEqual(summary.lifts.count, ShareSummary.liftLimit, "five on the card")
            t.expectEqual(summary.moreLifts, 2, "and two more")
            t.expectEqual(summary.exerciseCount, 7, "every exercise done is counted")
            t.expectEqual(
                summary.lifts.map(\.id),
                session.orderedEntries.prefix(5).map(\.id.uuidString),
                "in the order they were done"
            )
        },

        TestCase("an exercise with only warm-ups done is left off") { t in
            let session = sharedSession([
                (id: "barbell-back-squat", sets: [done(5, 60, kind: .warmup)]),
                (id: "barbell-bench-press", sets: [done(5, 100)]),
            ])
            let summary = ShareSummary(session: session, catalog: shareCatalog, records: 0)
            t.expectEqual(summary.lifts.map(\.name), ["Barbell Bench Press"], "only the lift that was worked")
            t.expectEqual(summary.exerciseCount, 1, "warm-ups alone are not an exercise done")
            t.expectEqual(summary.moreLifts, 0, "nothing hidden")
        },

        TestCase("each lift's bar is its share of the volume") { t in
            let session = sharedSession([
                (id: "barbell-back-squat", sets: [done(5, 100), done(5, 100), done(5, 100)]),
                (id: "barbell-bench-press", sets: [done(5, 100)]),
            ])
            let lifts = ShareSummary(session: session, catalog: shareCatalog, records: 0).lifts
            t.expectClose(lifts.first?.volumeShare ?? 0, 0.75, "1500 of 2000")
            t.expectClose(lifts.last?.volumeShare ?? 0, 0.25, "500 of 2000")
            t.expectClose(lifts.reduce(0) { $0 + $1.volumeShare }, 1, "the shares add up")
        },

        TestCase("a workout with no weight lifted draws no bars and shows reps") { t in
            let session = sharedSession([(id: "push-up", sets: [done(20, 0), done(15, 0)])])
            let summary = ShareSummary(session: session, catalog: shareCatalog, records: 0)
            t.expectClose(summary.volumeKg, 0, "bodyweight reps carry no volume load")
            t.expectClose(summary.lifts.first?.volumeShare ?? -1, 0, "no bar, rather than a divide by zero")
            t.expectEqual(summary.lifts.first?.tracksWeight, false, "a push-up has no weight to show")
            t.expectEqual(summary.lifts.first?.bestReps, 20, "its best set is its reps")
        },

        TestCase("the muscles named are the most worked, three at most") { t in
            let session = sharedSession([
                (id: "barbell-bench-press", sets: [done(5, 100), done(5, 100)]),
            ])
            let muscles = ShareSummary(session: session, catalog: shareCatalog, records: 0).topMuscles
            t.expectEqual(muscles.count, ShareSummary.muscleLimit, "three named")
            t.expectEqual(muscles.first, .chest, "the prime mover first")
            t.expectEqual(Set(muscles.dropFirst()), [.frontDelts, .triceps], "then the next-most worked")
            t.expect(!muscles.contains(.upperChest), "the least-worked is left off")
        },

        TestCase("a share never needs a title, an end, or a sensible record count") { t in
            let untitled = sharedSession(title: "   ", minutes: nil, [
                (id: "barbell-bench-press", sets: [done(5, 100)]),
            ])
            let summary = ShareSummary(session: untitled, catalog: shareCatalog, records: -3)
            t.expectEqual(summary.title, "Workout", "a blank title reads as Workout")
            t.expectEqual(summary.durationSeconds, nil, "no end, no time shown")
            t.expectEqual(summary.records, 0, "records never go negative")

            let instant = sharedSession(minutes: 0, [(id: "barbell-bench-press", sets: [done(5, 100)])])
            t.expectEqual(
                ShareSummary(session: instant, catalog: shareCatalog, records: 2).durationSeconds, nil,
                "a zero-length workout shows no time"
            )
            let timed = sharedSession(minutes: 55, [(id: "barbell-bench-press", sets: [done(5, 100)])])
            t.expectEqual(
                ShareSummary(session: timed, catalog: shareCatalog, records: 2).durationSeconds, 3300,
                "55 minutes"
            )
        },

        TestCase("the count-up eases out and lands exactly") { t in
            t.expectClose(ShareAnimation.eased(0), 0, "starts at zero")
            t.expectClose(ShareAnimation.eased(1), 1, "ends at one")
            t.expectClose(ShareAnimation.eased(0.5), 0.875, "fast first: most of the way at half time")
            t.expectClose(ShareAnimation.eased(-2), 0, "clamped below")
            t.expectClose(ShareAnimation.eased(3), 1, "clamped above")
            t.expectClose(ShareAnimation.eased(.nan), 1, "a bad time shows the finished card")

            let samples = stride(from: 0.0, through: 1.0, by: 0.05).map(ShareAnimation.eased)
            t.expect(zip(samples, samples.dropFirst()).allSatisfy { $0 <= $1 }, "never runs backwards")

            t.expectClose(ShareAnimation.progress(after: ShareAnimation.countUpSeconds), 1, "done on time")
            t.expectClose(ShareAnimation.progress(after: 60), 1, "and it holds")
            t.expectEqual(ShareAnimation.value(12_345.5, at: 1), 12_345.5, "the finished figure is exact")
            t.expectClose(ShareAnimation.value(100, at: 0.5), 50, "part-way is proportional")
            t.expectClose(ShareAnimation.value(100, at: -1), 0, "never below zero")
        },

        TestCase("the story video is 9:16, counts up, then holds") { t in
            t.expectEqual(StoryVideo.pixelWidth * 16, StoryVideo.pixelHeight * 9, "story shape")
            t.expectEqual(StoryVideo.frameCount, 120, "four seconds at 30 fps")
            t.expectClose(StoryVideo.progress(atFrame: 0), 0, "the first frame starts from zero")
            t.expectClose(StoryVideo.progress(atFrame: StoryVideo.frameCount - 1), 1, "the last frame is finished")

            let frames = (0..<StoryVideo.frameCount).map(StoryVideo.progress(atFrame:))
            t.expect(zip(frames, frames.dropFirst()).allSatisfy { $0 <= $1 }, "never runs backwards")
            let settled = Int((ShareAnimation.countUpSeconds * Double(StoryVideo.framesPerSecond)).rounded(.up))
            t.expect(frames[settled...].allSatisfy { $0 == 1 }, "holds the finished card to the end")
            t.expectGreater(
                StoryVideo.frameCount - settled, StoryVideo.framesPerSecond * 2,
                "at least two seconds to read it"
            )

            t.expectClose(StoryVideo.progress(atFrame: -5), 0, "before the start is the start")
            t.expectClose(StoryVideo.progress(atFrame: 10_000), 1, "past the end is the end")
        },
    ]
)
