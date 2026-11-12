import BodVodCore
import Foundation

// Age, gender, and training remembered from before the log began: the first-launch
// questions, and the small adjustments each answer makes.

private let aboutCatalog = ExerciseCatalog.bundled
/// Mid-year, so a birth year worked out from an age is never on a band boundary.
private let aboutNow = Date(timeIntervalSince1970: 1_750_000_000)

private func aboutDaysAgo(_ days: Double) -> Date {
    aboutNow.addingTimeInterval(-days * 24 * 3600)
}

private func profile(age: Int?, experience: ExperienceLevel = .intermediate) -> UserProfile {
    var profile = UserProfile(experience: experience)
    profile.setAge(age, on: aboutNow)
    return profile
}

private let advancedLift = Exercise(
    id: "test-advanced-lift",
    name: "Test Advanced Lift",
    pattern: .hinge,
    mechanics: .compound,
    loadStyle: .barbell,
    equipment: [.barbell],
    contributions: [.init(muscle: .hamstrings, fraction: 1.0, role: .primary)],
    skill: .advanced
)

let aboutYouSuite = TestSuite(
    "AboutYou",
    [
        TestCase("age, gender and recent training survive a save") { t in
            var original = profile(age: 34)
            original.gender = .woman
            original.recentTraining = RecentTraining(
                parts: [.chest, .triceps], trainedOn: aboutDaysAgo(2)
            )
            let data = try JSONEncoder().encode(original)
            let restored = try JSONDecoder().decode(UserProfile.self, from: data)
            t.expectEqual(restored.birthYear, original.birthYear, "birth year")
            t.expectEqual(restored.gender, .woman, "gender")
            t.expectEqual(restored.recentTraining, original.recentTraining, "recent training")
            t.expectEqual(restored.age(on: aboutNow), 34, "age")
        },

        TestCase("a profile saved before the questions reads as unanswered") { t in
            let old = Data(#"{"goal":"strength","gender":"something_new"}"#.utf8)
            let restored = try JSONDecoder().decode(UserProfile.self, from: old)
            t.expectEqual(restored.goal, .strength, "the rest still loads")
            t.expect(restored.birthYear == nil, "no age")
            t.expect(restored.gender == nil, "an unknown gender reads as unanswered")
            t.expect(restored.recentTraining == nil, "no recent training")
        },

        TestCase("ages outside the accepted range are refused") { t in
            var profile = UserProfile()
            t.expect(profile.setAge(40, on: aboutNow), "40 is accepted")
            t.expect(!profile.setAge(7, on: aboutNow), "7 is refused")
            t.expect(!profile.setAge(140, on: aboutNow), "140 is refused")
            t.expectEqual(profile.age(on: aboutNow), 40, "a refused age keeps the old one")
            t.expect(profile.setAge(nil, on: aboutNow), "clearing is accepted")
            t.expect(profile.ageBand(on: aboutNow) == nil, "cleared")
        },

        TestCase("age bands and what they change") { t in
            t.expectEqual(AgeBand(age: 16), .under18)
            t.expectEqual(AgeBand(age: 30), .adult)
            t.expectEqual(AgeBand(age: 55), .fiftyPlus)
            t.expectEqual(AgeBand(age: 70), .sixtyFivePlus)
            t.expectClose(AgeBand.adult.jointCare, 1.0, "adults are unchanged")
            t.expectGreater(AgeBand.fiftyPlus.jointCare, AgeBand.adult.jointCare)
            t.expectGreater(AgeBand.sixtyFivePlus.jointCare, AgeBand.fiftyPlus.jointCare)
            t.expectClose(UserProfile().jointCare(on: aboutNow), 1.0, "no age, no change")
        },

        TestCase("skill reach is off under 18 and from 65") { t in
            t.expect(profile(age: nil).permits(advancedLift, on: aboutNow), "no age: reach")
            t.expect(profile(age: 35).permits(advancedLift, on: aboutNow), "35: reach")
            t.expect(profile(age: 55).permits(advancedLift, on: aboutNow), "55: reach")
            t.expect(!profile(age: 16).permits(advancedLift, on: aboutNow), "16: none")
            t.expect(!profile(age: 70).permits(advancedLift, on: aboutNow), "70: none")
            t.expect(
                profile(age: 70, experience: .advanced).permits(advancedLift, on: aboutNow),
                "an advanced lifter of 70 still gets advanced lifts"
            )
        },

        TestCase("recent training counts as fatigue and fades") { t in
            let recent = RecentTraining(parts: [.chest], trainedOn: aboutDaysAgo(1))
            let state = FatigueModel.state(
                at: aboutNow, sessions: [], catalog: aboutCatalog, recentTraining: recent
            )
            t.expectGreater(state.fatigue(for: .chest), 0.1, "chest reads as worked")
            t.expectClose(state.fatigue(for: .quads), 0, "untouched muscles stay fresh")

            let later = FatigueModel.state(
                at: aboutNow.addingTimeInterval(21 * 24 * 3600),
                sessions: [], catalog: aboutCatalog, recentTraining: recent
            )
            t.expectGreater(state.fatigue(for: .chest), later.fatigue(for: .chest), "fades")
            t.expect(later.fatigue(for: .chest) < 0.01, "gone within three weeks")

            let before = FatigueModel.state(
                at: aboutDaysAgo(2), sessions: [], catalog: aboutCatalog, recentTraining: recent
            )
            t.expectClose(before.fatigue(for: .chest), 0, "nothing before it happened")
        },

        TestCase("a first plan steers away from what was trained yesterday") { t in
            var rested = UserProfile()
            rested.setAge(30, on: aboutNow)
            var worked = rested
            worked.recentTraining = RecentTraining(
                parts: [.chest, .shoulders, .triceps], trainedOn: aboutDaysAgo(1)
            )
            let pressing: Set<Muscle> = [.chest, .upperChest, .frontDelts, .triceps]
            func pressingPicks(_ profile: UserProfile) -> Int {
                WorkoutGenerator.generate(
                    profile: profile, history: [], catalog: aboutCatalog, asOf: aboutNow
                ).picks.count { pick in
                    pick.exercise.primaryMuscles.contains(where: pressing.contains)
                }
            }
            let fresh = pressingPicks(rested)
            let tired = pressingPicks(worked)
            t.note("pressing picks: \(fresh) rested, \(tired) after yesterday's push day")
            t.expect(tired <= fresh, "no more pressing after a push day than without one")
        },

        TestCase("women get slightly shorter rest; everyone else is unchanged") { t in
            guard let squat = aboutCatalog.exercises.first(where: { $0.pattern == .squat })
            else { return t.fail("no squat in the catalog") }
            func rest(_ gender: Gender?) -> Int {
                var profile = UserProfile()
                profile.gender = gender
                return ProgressionEngine.prescribe(
                    exercise: squat, history: [], profile: profile,
                    catalog: aboutCatalog, asOf: aboutNow
                ).restSeconds
            }
            t.expectGreater(rest(nil), rest(.woman), "shorter for women")
            t.expectEqual(rest(.man), rest(nil), "men unchanged")
            t.expectEqual(rest(.nonBinary), rest(nil), "non-binary unchanged")
            t.expectEqual(rest(.preferNotToSay), rest(nil), "not saying unchanged")
        },

        TestCase("onboarding writes only what was answered") { t in
            var existing = UserProfile(goal: .strength, experience: .advanced, daysPerWeek: 5)
            existing.setBodyweight(82)
            existing.setAge(41, on: aboutNow)

            t.expectEqual(
                OnboardingAnswers().applied(to: existing, on: aboutNow), existing,
                "no answers, no change"
            )

            let answers = OnboardingAnswers(
                age: "29", gender: .preferNotToSay, goal: .endurance,
                recentParts: [.quads], recentWhen: .yesterday
            )
            let updated = answers.applied(to: existing, on: aboutNow)
            t.expectEqual(updated.age(on: aboutNow), 29, "age")
            t.expectEqual(updated.gender, .preferNotToSay, "gender")
            t.expectEqual(updated.goal, .endurance, "goal")
            t.expectEqual(updated.experience, .advanced, "untouched experience kept")
            t.expectEqual(updated.daysPerWeek, 5, "untouched days kept")
            t.expectEqual(updated.bodyweightKg, 82, "untouched bodyweight kept")
            t.expectEqual(updated.recentTraining?.muscles, Set([Muscle.quads]), "recent training")

            let typo = OnboardingAnswers(age: "4o", bodyweight: "9000")
                .applied(to: existing, on: aboutNow)
            t.expectEqual(typo.age(on: aboutNow), 41, "a typo keeps the old age")
            t.expectEqual(typo.bodyweightKg, 82, "a typo keeps the old bodyweight")

            let cleared = OnboardingAnswers(age: "", bodyweight: " ")
                .applied(to: existing, on: aboutNow)
            t.expect(cleared.birthYear == nil, "empty clears the age")
            t.expect(cleared.bodyweightKg == nil, "empty clears the bodyweight")

            let pounds = OnboardingAnswers(bodyweight: "180", units: .imperial)
                .applied(to: existing, on: aboutNow)
            t.expectClose(pounds.bodyweightKg ?? 0, Mass.kg(fromPounds: 180), tolerance: 0.01,
                          "typed in the units picked alongside it")
        },

        TestCase("onboarding needs age, gender and bodyweight to go on") { t in
            let blank = UserProfile()
            t.expect(!OnboardingAnswers().hasRequiredAnswers(given: blank, on: aboutNow),
                     "nothing answered")
            t.expect(
                OnboardingAnswers(age: "30", gender: .preferNotToSay, bodyweight: "70")
                    .hasRequiredAnswers(given: blank, on: aboutNow),
                "all three, with prefer not to say"
            )
            t.expect(
                !OnboardingAnswers(age: "30", bodyweight: "70")
                    .hasRequiredAnswers(given: blank, on: aboutNow),
                "no gender"
            )
            t.expect(
                !OnboardingAnswers(age: " ", gender: .man, bodyweight: "70")
                    .hasRequiredAnswers(given: blank, on: aboutNow),
                "a blank age"
            )
            t.expect(
                !OnboardingAnswers(age: "30", gender: .man, bodyweight: "7")
                    .hasRequiredAnswers(given: blank, on: aboutNow),
                "a bodyweight that is a typo"
            )

            var known = UserProfile(bodyweightKg: 80)
            known.setAge(40, on: aboutNow)
            known.gender = .woman
            t.expect(OnboardingAnswers().hasRequiredAnswers(given: known, on: aboutNow),
                     "already in the profile")
            t.expect(
                !OnboardingAnswers(bodyweight: "").hasRequiredAnswers(given: known, on: aboutNow),
                "clearing one stops it"
            )
        },

        TestCase("onboarding input checks") { t in
            t.expect(OnboardingAnswers.isValidAge(""), "blank is fine")
            t.expect(OnboardingAnswers.isValidAge("35"), "35")
            t.expect(!OnboardingAnswers.isValidAge("5"), "5")
            t.expect(!OnboardingAnswers.isValidAge("thirty"), "words")
            t.expect(OnboardingAnswers.isValidBodyweight("72,5", units: .metric), "comma decimal")
            t.expect(!OnboardingAnswers.isValidBodyweight("7", units: .metric), "7 kg")
            t.expect(OnboardingAnswers.isValidBodyweight("160", units: .imperial), "160 lb")
        },

        TestCase("lifts you already do survive a save, and older profiles have none") { t in
            var original = UserProfile()
            original.familiarExerciseIDs = ["barbell-back-squat", "push-up"]
            let data = try JSONEncoder().encode(original)
            let restored = try JSONDecoder().decode(UserProfile.self, from: data)
            t.expectEqual(restored.familiarExerciseIDs, original.familiarExerciseIDs, "kept")

            let old = Data(#"{"goal":"strength"}"#.utf8)
            let older = try JSONDecoder().decode(UserProfile.self, from: old)
            t.expect(older.familiarExerciseIDs.isEmpty, "none before the question existed")
        },

        TestCase("every lift offered is in the catalog, once") { t in
            let ids = FamiliarLifts.groups.flatMap(\.exerciseIDs)
            t.expectEqual(Set(ids).count, ids.count, "no lift offered twice")
            for id in ids {
                t.expect(aboutCatalog.exercise(id: id) != nil, "\(id) is in the catalog")
            }
        },

        TestCase("a lift you already do skips the skill check, not your exclusions") { t in
            var beginner = profile(age: 30, experience: .beginner)
            t.expect(!beginner.permits(advancedLift, on: aboutNow), "too far a reach")
            beginner.familiarExerciseIDs = [advancedLift.id]
            t.expect(beginner.permits(advancedLift, on: aboutNow), "but you already do it")
            beginner.excludedExerciseIDs = [advancedLift.id]
            t.expect(!beginner.permits(advancedLift, on: aboutNow), "an exclusion still wins")
        },

        TestCase("a first plan leans toward lifts you already do") { t in
            let known: Set<String> = [
                "goblet-squat", "dumbbell-bench-press", "lat-pulldown",
                "seated-cable-row", "dumbbell-shoulder-press", "lying-leg-curl",
            ]
            var plain = UserProfile()
            plain.setAge(30, on: aboutNow)
            var familiar = plain
            familiar.familiarExerciseIDs = known
            func knownPicks(_ profile: UserProfile) -> Int {
                WorkoutGenerator.generate(
                    profile: profile, history: [], catalog: aboutCatalog, asOf: aboutNow
                ).picks.count { known.contains($0.exercise.id) }
            }
            let before = knownPicks(plain)
            let after = knownPicks(familiar)
            t.note("known lifts picked: \(before) without the answer, \(after) with it")
            t.expect(after >= before, "never fewer")
            t.expectGreater(after, 0, "some of them")
        },

        TestCase("onboarding adds lifts you already do to any earlier answer") { t in
            var existing = UserProfile()
            existing.familiarExerciseIDs = ["push-up"]
            let updated = OnboardingAnswers(familiarExercises: ["pull-up"])
                .applied(to: existing, on: aboutNow)
            t.expectEqual(updated.familiarExerciseIDs, ["push-up", "pull-up"], "both kept")
            t.expectEqual(
                OnboardingAnswers().applied(to: existing, on: aboutNow).familiarExerciseIDs,
                ["push-up"], "no answer, no change"
            )
        },

        TestCase("a working weight you gave starts that lift, until you log it") { t in
            guard let bench = aboutCatalog.exercise(id: "barbell-bench-press"),
                  let pushUp = aboutCatalog.exercise(id: "push-up")
            else { return t.fail("lifts missing from the catalog") }
            var profile = UserProfile()
            profile.familiarExerciseIDs = [bench.id, pushUp.id]
            profile.startingWeightsKg = [bench.id: 60, pushUp.id: 20]

            func first(_ exercise: Exercise, _ history: [WorkoutSession] = []) -> Prescription {
                ProgressionEngine.prescribe(
                    exercise: exercise, history: history, profile: profile,
                    catalog: aboutCatalog, asOf: aboutNow
                )
            }
            let start = first(bench)
            t.expectEqual(start.reason, .noHistory, "still a first time")
            t.expectClose(start.weightKg ?? 0, 60, tolerance: 0.01, "your number")
            t.expect(first(pushUp).weightKg == nil, "no weight for a push-up")
            t.expect(
                ProgressionEngine.prescribe(
                    exercise: bench, history: [], profile: UserProfile(),
                    catalog: aboutCatalog, asOf: aboutNow
                ).weightKg == nil,
                "no number given, no weight"
            )

            let logged = WorkoutSession(
                startedAt: aboutDaysAgo(3),
                endedAt: aboutDaysAgo(3).addingTimeInterval(3000),
                entries: [ExerciseEntry(
                    exerciseID: bench.id, order: 0,
                    sets: [SetRecord(kind: .working, reps: 8, weightKg: 80, rir: 2,
                                     isCompleted: true, completedAt: aboutDaysAgo(3))]
                )]
            )
            t.expect(first(bench, [logged]).reason != .noHistory, "your log takes over")
        },

        TestCase("onboarding sets equipment, workout length and working weights") { t in
            var existing = UserProfile(sessionMinutes: 45)
            existing.familiarExerciseIDs = []
            let answers = OnboardingAnswers(
                familiarExercises: ["barbell-bench-press", "barbell-back-squat"],
                startingWeights: [
                    "barbell-bench-press": "60",
                    "barbell-back-squat": "9000",
                    "leg-press": "100",
                ],
                equipment: .homeGym,
                sessionMinutes: 300
            )
            let updated = answers.applied(to: existing, on: aboutNow)
            t.expectEqual(EquipmentPreset.matching(updated.equipment.available), .homeGym,
                          "home gym")
            t.expectEqual(updated.sessionMinutes, 120, "kept to the offered range")
            t.expectEqual(updated.startingWeightsKg["barbell-bench-press"], 60, "bench")
            t.expect(updated.startingWeightsKg["barbell-back-squat"] == nil, "a typo is left out")
            t.expect(updated.startingWeightsKg["leg-press"] == nil, "only lifts you picked")

            let untouched = OnboardingAnswers().applied(to: existing, on: aboutNow)
            t.expectEqual(untouched.sessionMinutes, 45, "no answer, no change")
            t.expectEqual(untouched.equipment, existing.equipment, "equipment kept")

            let pounds = OnboardingAnswers(
                units: .imperial,
                familiarExercises: ["barbell-bench-press"],
                startingWeights: ["barbell-bench-press": "135"]
            ).applied(to: existing, on: aboutNow)
            t.expectClose(pounds.startingWeightsKg["barbell-bench-press"] ?? 0,
                          Mass.kg(fromPounds: 135), tolerance: 0.01, "typed in pounds")

            t.expect(OnboardingAnswers.isValidStartingWeight("", units: .metric), "blank")
            t.expect(OnboardingAnswers.isValidStartingWeight("62,5", units: .metric), "62,5")
            t.expect(!OnboardingAnswers.isValidStartingWeight("abc", units: .metric), "words")
        },

        TestCase("sample workouts from older builds are recognised, real ones are not") { t in
            let samples = SampleData.history(catalog: aboutCatalog, endingAt: aboutNow)
            t.expect(!samples.isEmpty, "there is sample history")
            t.expect(samples.allSatisfy(SampleData.isSample), "every sample matches")

            // The store keeps dates to the second.
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let stored = try decoder.decode(
                [WorkoutSession].self, from: try encoder.encode(samples)
            )
            t.expect(stored.allSatisfy(SampleData.isSample), "still matches once saved")

            var noted = samples[0]
            noted.notes = "felt good"
            t.expect(!SampleData.isSample(noted), "a note you added keeps it")

            var heavier = samples[0]
            heavier.bodyweightKg = 80
            t.expect(!SampleData.isSample(heavier), "a different bodyweight is yours")

            var logged = samples[0]
            if let done = logged.entries[0].sets[0].completedAt {
                logged.entries[0].sets[0].completedAt = done.addingTimeInterval(37)
            }
            t.expect(!SampleData.isSample(logged), "a set ticked off on your own time is yours")

            let generated = WorkoutGenerator.generate(
                profile: UserProfile(), history: [], catalog: aboutCatalog, asOf: aboutNow
            ).session(bodyweightKg: 78, title: "Upper")
            t.expect(!SampleData.isSample(generated), "a planned workout is not a sample")
        },

        TestCase("each body part names muscles") { t in
            for part in BodyPart.allCases {
                t.expect(!part.muscles.isEmpty, "\(part.displayName) covers some muscle")
            }
            let covered = BodyPart.allCases.reduce(into: Set<Muscle>()) { $0.formUnion($1.muscles) }
            t.expect(covered.contains(.chest) && covered.contains(.quads), "the big ones")
        },
    ]
)
