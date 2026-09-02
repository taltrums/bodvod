import BodVodCore
import Foundation

// Fixtures. A squat for the systemic/joint axes, and a bench press whose abs
// contribution is a stabiliser — the case that separates fatigue from growth.

private let testSquat = Exercise(
    id: "test-squat",
    name: "Test Back Squat",
    pattern: .squat,
    mechanics: .compound,
    loadStyle: .barbell,
    equipment: [.barbell, .squatRack],
    contributions: [
        .init(muscle: .quads, fraction: 1.0, role: .primary),
        .init(muscle: .glutes, fraction: 0.6, role: .secondary),
        .init(muscle: .abs, fraction: 0.3, role: .stabiliser),
    ]
)

private let testCurl = Exercise(
    id: "test-curl",
    name: "Test Curl",
    pattern: .elbowFlexion,
    mechanics: .isolation,
    loadStyle: .dumbbellPair,
    equipment: [.dumbbell],
    contributions: [.init(muscle: .biceps, fraction: 1.0, role: .primary)]
)

private let recoveryCatalog = ExerciseCatalog(exercises: [testSquat, testCurl])

private let epoch = Date(timeIntervalSince1970: 1_700_000_000)
/// Readable stand-in for "the moment being evaluated" in the readiness cases.
private let now = epoch.addingTimeInterval(48 * 3600)
private func hoursAgo(_ hours: Double) -> Date {
    now.addingTimeInterval(-hours * 3600)
}

private func session(
    exerciseID: String,
    sets: Int,
    reps: Int,
    weightKg: Double,
    rir: Double? = 0,
    kind: SetKind = .working,
    at date: Date,
    rpe: Double? = nil
) -> WorkoutSession {
    let records = (0..<sets).map { _ in
        SetRecord(
            kind: kind,
            reps: reps,
            weightKg: weightKg,
            rir: rir,
            isCompleted: true,
            completedAt: date
        )
    }
    return WorkoutSession(
        id: UUID(),
        startedAt: date,
        endedAt: date.addingTimeInterval(3600),
        entries: [ExerciseEntry(exerciseID: exerciseID, order: 0, sets: records)],
        sessionRPE: rpe
    )
}

let recoverySuite = TestSuite(
    "Recovery",
    [
        // MARK: - Decay

        TestCase("one half-life halves the fatigue") { t in
            t.expectClose(
                FatigueModel.decayed(1.0, hours: 30, halfLifeHours: 30), 0.5,
                tolerance: 1e-12, "exactly one half-life"
            )
            t.expectClose(
                FatigueModel.decayed(1.0, hours: 60, halfLifeHours: 30), 0.25,
                tolerance: 1e-12, "two half-lives"
            )
            t.expectClose(
                FatigueModel.decayed(1.0, hours: 0, halfLifeHours: 30), 1.0,
                tolerance: 1e-12, "no time elapsed, nothing recovered"
            )
        },

        TestCase("decay never returns a negative, a NaN, or an infinity") { t in
            let nonsense: [(Double, Double, Double, String)] = [
                (1, .nan, 30, "NaN hours"),
                (1, 30, .nan, "NaN half-life"),
                (1, .infinity, 30, "infinite hours"),
                (1, 30, 0, "zero half-life"),
                (1, 30, -10, "negative half-life"),
                (.nan, 30, 30, "NaN initial"),
                (-5, 30, 30, "negative initial"),
            ]
            for (initial, hours, halfLife, label) in nonsense {
                let result = FatigueModel.decayed(initial, hours: hours, halfLifeHours: halfLife)
                t.expect(result.isFinite, "\(label) produced \(result)")
                t.expect(result >= 0, "\(label) produced a negative: \(result)")
            }

            // A month later there is nothing meaningful left, but it is still a
            // legal number.
            let month = FatigueModel.decayed(1.0, hours: 24 * 30, halfLifeHours: 30)
            t.expect(month >= 0 && month < 0.0001, "a month on, effectively recovered")
            t.expect(month.isFinite, "and still finite")
        },

        TestCase("saturation keeps fatigue inside 0...1 at any volume") { t in
            t.expectClose(FatigueModel.saturate(0), 0, tolerance: 1e-12, "no work, no fatigue")
            for load in [0.5, 1, 4, 8, 20, 100, 10_000.0] {
                let value = FatigueModel.saturate(load)
                t.expect(
                    value > 0 && value <= 1 && value.isFinite,
                    "saturate(\(load)) out of range: \(value)"
                )
            }
            // Monotonic: more work is never less fatiguing.
            t.expectGreater(FatigueModel.saturate(16), FatigueModel.saturate(8), "16 sets vs 8")
            t.expectGreater(FatigueModel.saturate(8), FatigueModel.saturate(4), "8 sets vs 4")
        },

        // MARK: - Half-lives

        TestCase("larger muscles hold fatigue longer than smaller ones") { t in
            let profile = RecoveryProfile.default
            t.expectGreater(
                profile.halfLifeHours(for: .quads), profile.halfLifeHours(for: .biceps),
                "quads out-last biceps"
            )
            // Joints are the slowest axis, which is the point of tracking them.
            t.expectGreater(
                profile.halfLifeHours(for: .shoulder), profile.halfLifeHours(for: .quads),
                "joints clear slower than any muscle"
            )
            t.expectGreater(
                profile.systemicHalfLife, profile.halfLifeHours(for: .biceps),
                "systemic fatigue outlasts a small muscle"
            )
        },

        TestCase("recovery scale speeds up or slows down every axis") { t in
            let fast = RecoveryProfile(scale: 2.0)
            let normal = RecoveryProfile(scale: 1.0)
            let slow = RecoveryProfile(scale: 0.5)

            // Scale 2.0 means you recover twice as fast, so half the half-life.
            t.expectClose(
                fast.halfLifeHours(for: .quads), normal.halfLifeHours(for: .quads) / 2,
                tolerance: 1e-9, "twice as fast"
            )
            t.expectClose(
                slow.halfLifeHours(for: .quads), normal.halfLifeHours(for: .quads) * 2,
                tolerance: 1e-9, "twice as slow"
            )
            t.expectClose(fast.systemicHalfLife, normal.systemicHalfLife / 2, tolerance: 1e-9)

            // Out-of-range input is clamped rather than trusted.
            t.expectClose(RecoveryProfile(scale: 99).scale, 2.0, tolerance: 1e-9, "clamped high")
            t.expectClose(RecoveryProfile(scale: -3).scale, 0.5, tolerance: 1e-9, "clamped low")

            // A per-muscle override wins over the size default.
            let custom = RecoveryProfile(muscleHalfLifeHours: [.quads: 48])
            t.expectClose(custom.halfLifeHours(for: .quads), 48, tolerance: 1e-9, "override used")
            t.expectClose(
                custom.halfLifeHours(for: .biceps),
                Muscle.biceps.defaultRecoveryHalfLifeHours,
                tolerance: 1e-9, "other muscles unaffected"
            )
        },

        TestCase("recovery profile picks up the user's scale") { t in
            let user = UserProfile(recoveryScale: 1.5)
            t.expectClose(RecoveryProfile(profile: user).scale, 1.5, tolerance: 1e-9)
        },

        // MARK: - Fatigue state

        TestCase("training fatigues the muscles worked and nothing else") { t in
            let workout = session(
                exerciseID: "test-squat", sets: 5, reps: 8, weightKg: 100, at: epoch
            )
            let state = FatigueModel.state(
                at: epoch.addingTimeInterval(60), sessions: [workout], catalog: recoveryCatalog
            )

            t.expectGreater(state.fatigue(for: .quads), 0, "quads are tired")
            t.expectGreater(state.fatigue(for: .glutes), 0, "glutes are tired")
            t.expectGreater(state.systemic, 0, "squats cost you systemically")
            t.expectGreater(state.fatigue(for: .knee), 0, "knees took load")

            // Nothing untrained accrues anything.
            t.expectClose(state.fatigue(for: .biceps), 0, tolerance: 1e-12, "biceps untouched")
            t.expectClose(state.fatigue(for: .wrist), 0, tolerance: 1e-12, "wrists untouched")

            // Primary beats secondary at equal decay.
            t.expectGreater(
                state.fatigue(for: .quads), state.fatigue(for: .glutes),
                "the primary mover is more fatigued"
            )

            for muscle in Muscle.allCases {
                let value = state.fatigue(for: muscle)
                t.expect(
                    value >= 0 && value <= 1 && value.isFinite,
                    "\(muscle.rawValue) fatigue out of range: \(value)"
                )
                let readiness = state.readiness(for: muscle)
                t.expect(
                    readiness >= 0 && readiness <= 1,
                    "\(muscle.rawValue) readiness out of range: \(readiness)"
                )
            }
            t.note("quads \(state.fatigue(for: .quads)), systemic \(state.systemic)")
        },

        TestCase("a stabiliser accrues fatigue but earns no volume") { t in
            // The core invariant of the whole model: bracing your abs under a heavy
            // bar is tiring, but it is not ab training. Getting this backwards would
            // make the generator think your abs were trained every leg day.
            let workout = session(
                exerciseID: "test-squat", sets: 5, reps: 8, weightKg: 100, at: epoch
            )
            let state = FatigueModel.state(
                at: epoch.addingTimeInterval(60), sessions: [workout], catalog: recoveryCatalog
            )
            let volume = VolumeAccounting.trailingWeek(
                sessions: [workout], catalog: recoveryCatalog,
                endingAt: epoch.addingTimeInterval(60)
            )

            t.expectGreater(state.fatigue(for: .abs), 0, "abs are fatigued by bracing")
            t.expectClose(volume[.abs] ?? 0, 0, tolerance: 1e-12, "but earn zero volume credit")
            t.expectGreater(volume[.quads] ?? 0, 0, "quads earn volume")
        },

        TestCase("fatigue decays between sessions") { t in
            let workout = session(
                exerciseID: "test-squat", sets: 5, reps: 8, weightKg: 100, at: epoch
            )
            let immediately = FatigueModel.state(
                at: epoch.addingTimeInterval(60), sessions: [workout], catalog: recoveryCatalog
            )
            let twoDaysLater = FatigueModel.state(
                at: epoch.addingTimeInterval(48 * 3600), sessions: [workout],
                catalog: recoveryCatalog
            )
            let aMonthLater = FatigueModel.state(
                at: epoch.addingTimeInterval(30 * 24 * 3600), sessions: [workout],
                catalog: recoveryCatalog
            )

            t.expectGreater(
                immediately.fatigue(for: .quads), twoDaysLater.fatigue(for: .quads),
                "two days of rest helps"
            )
            t.expectGreater(
                twoDaysLater.fatigue(for: .quads), aMonthLater.fatigue(for: .quads),
                "a month helps more"
            )
            t.expect(aMonthLater.fatigue(for: .quads) < 0.01, "a month on, recovered")

            // Joints still hold more than muscle at the same remove, which is the
            // whole reason they are a separate axis.
            t.expectGreater(
                twoDaysLater.fatigue(for: .knee) / max(immediately.fatigue(for: .knee), 1e-9),
                twoDaysLater.fatigue(for: .quads) / max(immediately.fatigue(for: .quads), 1e-9),
                "joints clear a smaller fraction than muscle over the same window"
            )
        },

        TestCase("warmups and future sets contribute nothing") { t in
            let warmupOnly = session(
                exerciseID: "test-squat", sets: 5, reps: 8, weightKg: 60,
                kind: .warmup, at: epoch
            )
            let state = FatigueModel.state(
                at: epoch.addingTimeInterval(60), sessions: [warmupOnly], catalog: recoveryCatalog
            )
            t.expectClose(state.fatigue(for: .quads), 0, tolerance: 1e-12, "warmups are free")
            t.expectClose(state.systemic, 0, tolerance: 1e-12, "systemically too")

            // Asking about the past must not be contaminated by later training.
            let future = session(
                exerciseID: "test-squat", sets: 5, reps: 8, weightKg: 100,
                at: epoch.addingTimeInterval(7 * 24 * 3600)
            )
            let before = FatigueModel.state(
                at: epoch, sessions: [future], catalog: recoveryCatalog
            )
            t.expectClose(
                before.fatigue(for: .quads), 0, tolerance: 1e-12,
                "next week's workout has not happened yet"
            )
        },

        TestCase("unknown exercises are skipped, not guessed at") { t in
            let orphan = session(
                exerciseID: "no-such-exercise", sets: 5, reps: 8, weightKg: 100, at: epoch
            )
            let state = FatigueModel.state(
                at: epoch.addingTimeInterval(60), sessions: [orphan], catalog: recoveryCatalog
            )
            t.expectClose(state.systemic, 0, tolerance: 1e-12, "no fatigue invented")

            let volume = VolumeAccounting.trailingWeek(
                sessions: [orphan], catalog: recoveryCatalog,
                endingAt: epoch.addingTimeInterval(60)
            )
            t.expect(volume.isEmpty, "and no volume credited to the wrong muscle")
        },

        TestCase("harder sets cost more than easy ones") { t in
            let toFailure = session(
                exerciseID: "test-curl", sets: 3, reps: 10, weightKg: 20, rir: 0, at: epoch
            )
            let easy = session(
                exerciseID: "test-curl", sets: 3, reps: 10, weightKg: 20, rir: 4, at: epoch
            )
            let hard = FatigueModel.state(
                at: epoch.addingTimeInterval(60), sessions: [toFailure], catalog: recoveryCatalog
            )
            let light = FatigueModel.state(
                at: epoch.addingTimeInterval(60), sessions: [easy], catalog: recoveryCatalog
            )
            t.expectGreater(
                hard.fatigue(for: .biceps), light.fatigue(for: .biceps),
                "taking it to failure costs more"
            )

            // And more sets cost more than fewer.
            let many = session(
                exerciseID: "test-curl", sets: 9, reps: 10, weightKg: 20, rir: 0, at: epoch
            )
            let manyState = FatigueModel.state(
                at: epoch.addingTimeInterval(60), sessions: [many], catalog: recoveryCatalog
            )
            t.expectGreater(
                manyState.fatigue(for: .biceps), hard.fatigue(for: .biceps),
                "nine sets beats three"
            )
        },

        TestCase("no training means no fatigue") { t in
            let state = FatigueModel.state(at: epoch, sessions: [], catalog: recoveryCatalog)
            t.expectClose(state.systemic, 0, tolerance: 1e-12)
            t.expect(state.muscle.isEmpty, "nothing recorded per muscle")
            t.expect(state.joint.isEmpty, "nothing recorded per joint")
            for muscle in Muscle.allCases {
                t.expectClose(state.readiness(for: muscle), 1.0, tolerance: 1e-12)
            }
            t.expectClose(state.systemicReadiness, 1.0, tolerance: 1e-12)
        },

        // MARK: - Self-reported readiness

        TestCase("a poor self-report raises fatigue, a good one lowers it") { t in
            // The only channel through which anything outside the training log reaches
            // the model. The app measures nothing about your body, so if you slept badly
            // this is the one way it can know.
            let workout = session(
                exerciseID: "test-squat", sets: 4, reps: 8, weightKg: 100, at: hoursAgo(20)
            )
            let at = now

            func systemic(_ multiplier: Double) -> Double {
                FatigueModel.state(
                    at: at, sessions: [workout], catalog: recoveryCatalog,
                    selfReportedMultiplier: multiplier
                ).systemic
            }

            let wrecked = systemic(1.6)
            let normal = systemic(1.0)
            let great = systemic(0.85)

            t.expectGreater(wrecked, normal, "reporting wrecked reads as more fatigued")
            t.expectGreater(normal, great, "reporting great reads as less")

            // Still a legal fatigue value — the multiplier applies before saturation.
            for value in [wrecked, normal, great] {
                t.expect(value >= 0 && value <= 1, "out of range: \(value)")
            }

            // Absent report means no information, not bad news.
            t.expectClose(
                FatigueModel.state(
                    at: at, sessions: [workout], catalog: recoveryCatalog
                ).systemic,
                normal, tolerance: 1e-12, "the default is neutral"
            )
        },

        TestCase("an extreme multiplier cannot push fatigue out of range") { t in
            let heavy = session(
                exerciseID: "test-squat", sets: 20, reps: 8, weightKg: 150, rir: 0,
                at: hoursAgo(1)
            )
            for multiplier in [0.0, 0.5, 1.0, 2.0, 99.0, -5.0, Double.nan] {
                let state = FatigueModel.state(
                    at: now, sessions: [heavy], catalog: recoveryCatalog,
                    selfReportedMultiplier: multiplier
                )
                t.expect(
                    state.systemic >= 0 && state.systemic <= 1 && state.systemic.isFinite,
                    "multiplier \(multiplier) produced \(state.systemic)"
                )
                for muscle in Muscle.allCases {
                    let value = state.fatigue(for: muscle)
                    t.expect(
                        value >= 0 && value <= 1 && value.isFinite,
                        "multiplier \(multiplier), \(muscle.rawValue): \(value)"
                    )
                }
            }
        },

        TestCase("readiness reports are one per day, bounded, and clamped") { t in
            var reports: [ReadinessReport] = []
            let today = ReadinessReport(day: now, feeling: 2)
            reports = reports.upserting(today)
            t.expectEqual(reports.count, 1, "filed")

            // Filing again for the same day replaces rather than duplicating.
            reports = reports.upserting(ReadinessReport(day: now, feeling: 5))
            t.expectEqual(reports.count, 1, "still one report for today")
            t.expectEqual(reports.report(on: now)?.feeling, 5, "the newer one won")

            // Out-of-range feelings are clamped.
            t.expectEqual(ReadinessReport(day: now, feeling: 99).feeling, 5, "clamped high")
            t.expectEqual(ReadinessReport(day: now, feeling: -3).feeling, 1, "clamped low")

            // Bounded, so the profile record cannot grow forever.
            for day in 0..<(ReadinessReport.retentionDays + 20) {
                reports = reports.upserting(
                    ReadinessReport(day: hoursAgo(Double(day) * 24 + 24), feeling: 3)
                )
            }
            t.expect(
                reports.count <= ReadinessReport.retentionDays,
                "retained \(reports.count), limit \(ReadinessReport.retentionDays)"
            )

            // A neutral report says nothing the model would not have assumed.
            t.expect(ReadinessReport(day: now, feeling: 3).isNeutral, "3 with no rest day")
            t.expect(!ReadinessReport(day: now, feeling: 1).isNeutral, "1 is not neutral")
            t.expect(
                !ReadinessReport(day: now, feeling: 3, isRestDay: true).isNeutral,
                "a rest day is never neutral"
            )
        },

        TestCase("a declared rest day is honoured, not scored around") { t in
            let profile = UserProfile(
                readinessReports: [ReadinessReport(day: now, feeling: 3, isRestDay: true)]
            )
            t.expect(profile.isRestDay(now), "the profile reports a rest day")

            let workout = WorkoutGenerator.generate(
                profile: profile, history: [], catalog: ExerciseCatalog.bundled, asOf: now
            )
            t.expect(workout.isEmpty, "no exercises are planned")
            t.expect(
                workout.notes.contains { $0.contains("rest day") },
                "and it says why: \(workout.notes)"
            )

            // Without the rest day, the same profile gets a session.
            let training = UserProfile()
            t.expect(
                !WorkoutGenerator.generate(
                    profile: training, history: [], catalog: ExerciseCatalog.bundled, asOf: now
                ).isEmpty,
                "an ordinary day still produces a workout"
            )
        },

        TestCase("readiness survives a profile round trip") { t in
            let profile = UserProfile(
                readinessReports: [
                    ReadinessReport(day: now, feeling: 2, isRestDay: true, note: "slept badly")
                ]
            )
            let data = try JSONEncoder().encode(profile)
            let decoded = try JSONDecoder().decode(UserProfile.self, from: data)

            guard let report = decoded.readiness(on: now) else {
                t.fail("the report did not survive")
                return
            }
            t.expectEqual(report.feeling, 2, "feeling survived")
            t.expect(report.isRestDay, "rest day survived")
            t.expectEqual(report.note, "slept badly", "note survived")
            t.expectClose(decoded.fatigueMultiplier(on: now), 1.30, "multiplier applies")

            // An old profile with no reports at all decodes to neutral.
            let legacy = try JSONDecoder().decode(
                UserProfile.self, from: Data(#"{"goal":"hypertrophy"}"#.utf8)
            )
            t.expect(legacy.readinessReports.isEmpty, "no reports")
            t.expectClose(legacy.fatigueMultiplier(on: now), 1.0, "and so neutral")
        },

        // MARK: - Volume landmarks

        TestCase("landmarks are ordered and scale with training age") { t in
            for muscle in Muscle.allCases {
                for experience in ExperienceLevel.allCases {
                    let marks = VolumeLandmarks.landmarks(for: muscle, experience: experience)
                    t.expect(
                        marks.mev < marks.mav && marks.mav < marks.mrv,
                        "\(muscle.rawValue)/\(experience.rawValue): \(marks.mev)/\(marks.mav)/\(marks.mrv)"
                    )
                    t.expectGreater(marks.mev, 0, "\(muscle.rawValue) MEV positive")
                }

                // Beginners need and tolerate less; advanced lifters need more.
                let beginner = VolumeLandmarks.landmarks(for: muscle, experience: .beginner)
                let intermediate = VolumeLandmarks.landmarks(for: muscle, experience: .intermediate)
                let advanced = VolumeLandmarks.landmarks(for: muscle, experience: .advanced)
                t.expectGreater(intermediate.mav, beginner.mav, "\(muscle.rawValue) beginner<inter")
                t.expectGreater(advanced.mav, intermediate.mav, "\(muscle.rawValue) inter<advanced")
            }

            // Large muscles absorb more than small ones.
            let quads = VolumeLandmarks.landmarks(for: .quads, experience: .intermediate)
            let calves = VolumeLandmarks.landmarks(for: .calves, experience: .intermediate)
            t.expectGreater(quads.mrv, calves.mrv, "quads tolerate more than calves")
        },

        TestCase("landmarks tolerate misordered input") { t in
            let scrambled = VolumeLandmarks(mev: 22, mav: 8, mrv: 15)
            t.expectClose(scrambled.mev, 8, "smallest becomes MEV")
            t.expectClose(scrambled.mav, 15, "middle becomes MAV")
            t.expectClose(scrambled.mrv, 22, "largest becomes MRV")
        },

        TestCase("volume status classifies against the landmarks") { t in
            let marks = VolumeLandmarks(mev: 10, mav: 16, mrv: 22)
            t.expectEqual(marks.status(sets: 0), .underMinimum, "nothing trained")
            t.expectEqual(marks.status(sets: 9.9), .underMinimum, "just under MEV")
            t.expectEqual(marks.status(sets: 10), .productive, "at MEV")
            t.expectEqual(marks.status(sets: 16), .productive, "at MAV")
            t.expectEqual(marks.status(sets: 18), .diminishing, "past MAV")
            t.expectEqual(marks.status(sets: 30), .overreaching, "past MRV")
            t.expectEqual(marks.status(sets: .nan), .underMinimum, "NaN degrades safely")

            t.expectClose(marks.deficit(sets: 4), 6, "six sets short of MEV")
            t.expectClose(marks.deficit(sets: 20), 0, "no deficit once MEV is met")
            t.expect(marks.status(sets: 12).wantsMoreVolume, "productive still wants more")
            t.expect(!marks.status(sets: 30).wantsMoreVolume, "overreaching does not")
        },

        TestCase("weekly volume counts effective sets, not raw ones") { t in
            // Five sets of squats: quads at 1.0 credit each, glutes at 0.6.
            let workout = session(
                exerciseID: "test-squat", sets: 5, reps: 8, weightKg: 100, at: epoch
            )
            let volume = VolumeAccounting.trailingWeek(
                sessions: [workout], catalog: recoveryCatalog,
                endingAt: epoch.addingTimeInterval(60)
            )
            t.expectClose(volume[.quads] ?? -1, 5.0, tolerance: 1e-9, "five direct sets")
            t.expectClose(volume[.glutes] ?? -1, 3.0, tolerance: 1e-9, "5 × 0.6 indirect")

            // Outside the window, it does not count.
            let stale = VolumeAccounting.trailingWeek(
                sessions: [workout], catalog: recoveryCatalog,
                endingAt: epoch.addingTimeInterval(14 * 24 * 3600)
            )
            t.expect(stale.isEmpty, "a fortnight ago is not this week")
        },

        TestCase("volume targets respect priorities and exclusions") { t in
            let plain = UserProfile()
            let prioritised = UserProfile(priorityMuscles: [.sideDelts])
            let injured = UserProfile(excludedMuscles: [.sideDelts])

            t.expectGreater(
                VolumeAccounting.targetSets(for: .sideDelts, profile: prioritised),
                VolumeAccounting.targetSets(for: .sideDelts, profile: plain),
                "a priority muscle gets a higher target"
            )
            t.expectClose(
                VolumeAccounting.targetSets(for: .sideDelts, profile: injured), 0,
                tolerance: 1e-12, "an excluded muscle targets nothing"
            )

            // Excluded muscles are omitted from the report rather than nagging you
            // to train something you have ruled out.
            let statuses = VolumeAccounting.statusByMuscle(
                sessions: [], catalog: recoveryCatalog, profile: injured, endingAt: epoch
            )
            t.expect(statuses[.sideDelts] == nil, "excluded muscle is not reported")
            t.expectEqual(statuses[.quads], .underMinimum, "untrained quads are under-trained")
        },

        // MARK: - Recalibration

        TestCase("the model recalibrates toward what you actually report") { t in
            let base = RecoveryProfile.default

            // Sessions consistently harder than predicted mean slower recovery than
            // modelled, so the scale must come down.
            let harder = (0..<5).map { _ in (reportedRPE: 9.0, predictedRPE: 6.0) }
            let slowed = base.recalibrated(comparing: harder)
            t.expect(slowed.scale < base.scale, "harder than predicted slows the model")

            let easier = (0..<5).map { _ in (reportedRPE: 4.0, predictedRPE: 7.0) }
            let quickened = base.recalibrated(comparing: easier)
            t.expectGreater(quickened.scale, base.scale, "easier than predicted speeds it up")

            // Accurate predictions leave it alone.
            let accurate = (0..<5).map { _ in (reportedRPE: 7.0, predictedRPE: 7.0) }
            t.expectClose(
                base.recalibrated(comparing: accurate).scale, base.scale,
                tolerance: 1e-9, "no error, no change"
            )
        },

        TestCase("recalibration resists small samples and stays clamped") { t in
            let base = RecoveryProfile.default

            // One bad session — logged while ill, say — must not move the model.
            let single = [(reportedRPE: 10.0, predictedRPE: 3.0)]
            t.expectClose(
                base.recalibrated(comparing: single).scale, base.scale,
                tolerance: 1e-12, "one session is not evidence"
            )
            t.expectClose(
                base.recalibrated(comparing: []).scale, base.scale,
                tolerance: 1e-12, "no samples, no change"
            )

            // Hammering it with extreme reports cannot push it out of range.
            var extreme = RecoveryProfile.default
            for _ in 0..<200 {
                extreme = extreme.recalibrated(
                    comparing: (0..<5).map { _ in (reportedRPE: 10.0, predictedRPE: 1.0) }
                )
            }
            t.expect(extreme.scale >= 0.5, "clamped at the floor, got \(extreme.scale)")
            t.expect(extreme.scale.isFinite, "and still finite")

            var opposite = RecoveryProfile.default
            for _ in 0..<200 {
                opposite = opposite.recalibrated(
                    comparing: (0..<5).map { _ in (reportedRPE: 1.0, predictedRPE: 10.0) }
                )
            }
            t.expect(opposite.scale <= 2.0, "clamped at the ceiling, got \(opposite.scale)")

            // Non-finite reports are discarded rather than poisoning the mean.
            let poisoned = [
                (reportedRPE: Double.nan, predictedRPE: 5.0),
                (reportedRPE: 8.0, predictedRPE: Double.infinity),
                (reportedRPE: 8.0, predictedRPE: 6.0),
            ]
            t.expect(
                base.recalibrated(comparing: poisoned).scale.isFinite,
                "NaN samples cannot produce a NaN scale"
            )
        },

        TestCase("predicted session RPE tracks how much work was done") { t in
            let light = session(
                exerciseID: "test-curl", sets: 2, reps: 12, weightKg: 15, rir: 3, at: epoch
            )
            let brutal = session(
                exerciseID: "test-squat", sets: 8, reps: 8, weightKg: 140, rir: 0, at: epoch
            )

            guard let lightRPE = FatigueModel.predictedSessionRPE(
                      for: light, history: [light], catalog: recoveryCatalog),
                  let brutalRPE = FatigueModel.predictedSessionRPE(
                      for: brutal, history: [brutal], catalog: recoveryCatalog)
            else {
                t.fail("expected predictions for both sessions")
                return
            }

            t.expectGreater(brutalRPE, lightRPE, "eight heavy squat sets beat two easy curls")
            // Guard against passing on a zero: if the exercise could not be resolved
            // the prediction collapses to the 1.0 floor and the comparison above
            // would still hold, for entirely the wrong reason.
            t.expectGreater(lightRPE, 1.0, "even easy work rates above the floor")
            for rpe in [lightRPE, brutalRPE] {
                t.expect(rpe >= 1 && rpe <= 10, "RPE out of the 1-10 scale: \(rpe)")
            }

            // An empty session cannot be rated.
            let empty = WorkoutSession(startedAt: epoch)
            t.expect(
                FatigueModel.predictedSessionRPE(
                    for: empty, history: [], catalog: recoveryCatalog) == nil,
                "nothing logged, nothing to predict"
            )
            t.note("light \(lightRPE), brutal \(brutalRPE)")
        },

        TestCase("end-to-end recalibration from logged sessions") { t in
            // Four sessions the lifter found much harder than the model expected.
            let sessions = (0..<4).map { week in
                session(
                    exerciseID: "test-squat", sets: 5, reps: 8, weightKg: 100, rir: 0,
                    at: epoch.addingTimeInterval(Double(week) * 7 * 24 * 3600), rpe: 10
                )
            }
            let tuned = FatigueModel.recalibrate(
                .default, sessions: sessions, catalog: recoveryCatalog
            )
            t.expect(
                tuned.scale < RecoveryProfile.default.scale,
                "reporting 10s when the model expects less slows it down"
            )
            t.expect(tuned.scale >= 0.5, "and stays in range")

            // Sessions without a reported RPE teach nothing.
            let unrated = (0..<4).map { week in
                session(
                    exerciseID: "test-squat", sets: 5, reps: 8, weightKg: 100, rir: 0,
                    at: epoch.addingTimeInterval(Double(week) * 7 * 24 * 3600)
                )
            }
            t.expectClose(
                FatigueModel.recalibrate(.default, sessions: unrated, catalog: recoveryCatalog).scale,
                RecoveryProfile.default.scale,
                tolerance: 1e-12, "no RPE reported, no recalibration"
            )
        },

        // MARK: - Encoding

        TestCase("muscle-keyed dictionaries encode as readable objects") { t in
            // Without CodingKeyRepresentable on Muscle, Swift encodes this as a flat
            // alternating array — valid JSON, but unreadable in an export you are
            // meant to be able to open and understand.
            let profile = RecoveryProfile(
                muscleHalfLifeHours: [.quads: 36, .biceps: 12], scale: 1.25
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(profile)
            guard let json = String(data: data, encoding: .utf8) else {
                t.fail("could not stringify the encoded profile")
                return
            }
            t.expect(json.contains("\"quads\":36"), "quads keyed by name in \(json)")
            t.expect(json.contains("\"biceps\":12"), "biceps keyed by name")

            let decoded = try JSONDecoder().decode(RecoveryProfile.self, from: data)
            t.expectClose(decoded.halfLifeHours(for: .quads), 36 / 1.25, tolerance: 1e-9)
            t.expectClose(decoded.scale, 1.25, tolerance: 1e-9, "scale round-trips")

            // A partial profile decodes to defaults rather than failing.
            let sparse = Data(#"{"scale":0.8}"#.utf8)
            let lenient = try JSONDecoder().decode(RecoveryProfile.self, from: sparse)
            t.expectClose(lenient.scale, 0.8, tolerance: 1e-9, "what was given is used")
            t.expectClose(
                lenient.systemicHalfLifeHours, RecoveryProfile.default.systemicHalfLifeHours,
                tolerance: 1e-9, "what was missing defaults"
            )
        },

        TestCase("fatigue state round-trips through JSON") { t in
            let workout = session(
                exerciseID: "test-squat", sets: 5, reps: 8, weightKg: 100, at: epoch
            )
            let state = FatigueModel.state(
                at: epoch.addingTimeInterval(3600), sessions: [workout], catalog: recoveryCatalog
            )
            let data = try JSONEncoder().encode(state)
            let decoded = try JSONDecoder().decode(FatigueState.self, from: data)

            t.expectClose(
                decoded.fatigue(for: .quads), state.fatigue(for: .quads),
                tolerance: 1e-12, "quad fatigue survives"
            )
            t.expectClose(decoded.systemic, state.systemic, tolerance: 1e-12, "systemic survives")
            t.expectClose(
                decoded.fatigue(for: .knee), state.fatigue(for: .knee),
                tolerance: 1e-12, "joint stress survives"
            )
        },
    ]
)
