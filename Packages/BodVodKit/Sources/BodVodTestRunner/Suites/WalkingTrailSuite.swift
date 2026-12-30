import BodVodCore
import Foundation

let walkingTrailSuite = TestSuite("Walking trail", [
    TestCase("real cumulative steps move worlds and checkpoints independently of daily goal") { t in
        let now = Date()
        let trail = WalkingTrail(total: 32_000, today: 5_800, goal: 5_000, readAt: now, asOf: now)!
        t.expectEqual(trail.world, .sprintCity, "second world")
        t.expectEqual(trail.stepsInWorld, 7_000, "steps in world")
        t.expectEqual(trail.checkpoints, 6, "six cleared checkpoints")
        t.expectEqual(trail.stepsToCheckpoint, 3_000, "next gate")
        t.expect(trail.dailyCleared, "goal reached")
        t.expectClose(trail.dailyProgress, 1, tolerance: 0.001, "capped daily bar")
    },
    TestCase("new laps preserve cumulative progress and count exact milestones once") { t in
        let now = Date()
        let trail = WalkingTrail(total: 125_000, today: 0, goal: 123, readAt: now, asOf: now)!
        t.expectEqual(trail.world, .ironDistrict, "world one again")
        t.expectEqual(trail.lap, 2, "second lap")
        t.expectEqual(trail.checkpoints, 25, "all first lap gates")
        t.expectEqual(trail.stepsToCheckpoint, 5_000, "next gate")
        t.expectEqual(trail.goal, WalkingTrail.defaultGoal, "invalid goal uses default")
        t.expect(!trail.dailyCleared, "new day does not imply goal met")
    },
    TestCase("unavailable, hostile and previous-day readings do not imply steps") { t in
        let now = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        t.expect(WalkingTrail(total: nil, today: 22, goal: 3_000, readAt: now, asOf: now) == nil, "missing total")
        t.expect(WalkingTrail(total: 10, today: .nan, goal: 3_000, readAt: now, asOf: now) == nil, "invalid today")
        t.expect(WalkingTrail(total: 10, today: 12, goal: 3_000, readAt: yesterday, asOf: now) == nil, "stale")
        t.expect(WalkingTrail(total: -1, today: 0, goal: 3_000, readAt: now, asOf: now) == nil, "negative")
        let bounded = WalkingTrail(total: Double.greatestFiniteMagnitude, today: 0, goal: 3_000, readAt: now, asOf: now)!
        t.expectEqual(bounded.totalSteps, 1_000_000_000, "bounded before integer conversion")
    }
])
