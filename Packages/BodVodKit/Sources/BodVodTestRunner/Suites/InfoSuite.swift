import BodVodCore
import Foundation

// The ⓘ explanations. The app promises they are built from the engine's own numbers,
// so these tests hold them to it: change a constant and the explanation must change
// with it, or a test here fails.

private func explanation(
    _ topic: InfoTopic,
    profile: UserProfile = UserProfile(),
    recovery: RecoveryProfile = .default
) -> InfoContent {
    InfoLibrary.content(for: topic, profile: profile, recovery: recovery)
}

private func percent(_ fraction: Double) -> String {
    "\(Int((fraction * 100).rounded()))%"
}

let infoSuite = TestSuite(
    "Info",
    [
        TestCase("every topic has a real explanation") { t in
            for topic in InfoTopic.allCases {
                let content = explanation(topic)
                t.expect(!content.summary.isEmpty, "\(topic.title) has a summary")
                t.expect(!content.sections.isEmpty, "\(topic.title) has sections")
                for section in content.sections {
                    t.expect(
                        !section.body.isEmpty || !section.facts.isEmpty,
                        "\(topic.title) › \(section.heading) says something"
                    )
                }
                t.expect(!content.related.contains(topic), "\(topic.title) does not link to itself")
                t.expectEqual(
                    Set(content.related).count, content.related.count,
                    "\(topic.title) lists each related topic once"
                )
                let headings = content.sections.map(\.heading)
                t.expectEqual(Set(headings).count, headings.count, "\(topic.title) headings are unique")
            }
        },

        TestCase("the guide lists every topic exactly once") { t in
            let listed = InfoTopic.groups.flatMap(\.topics)
            t.expectEqual(listed.count, InfoTopic.allCases.count, "nothing listed twice")
            t.expectEqual(Set(listed), Set(InfoTopic.allCases), "nothing left out")
        },

        TestCase("explanations quote the engine's own numbers") { t in
            let deload = explanation(.deload).allText
            t.expect(
                deload.contains(percent(Deload.systemicFatigueThreshold)),
                "the deload threshold is the one the engine uses"
            )

            let plan = explanation(.howPlansWork)
            let weights = plan.sections.first?.facts.compactMap {
                Int($0.value.replacingOccurrences(of: "%", with: ""))
            } ?? []
            t.expectEqual(weights.count, 6, "all six scoring parts are listed")
            t.expectEqual(weights.reduce(0, +), 100, "and they add up to the whole score")
            t.expect(
                plan.allText.contains("\(WorkoutGenerator.maximumExercises) exercises"),
                "the exercise cap is the generator's"
            )

            t.expect(
                explanation(.focus).allText.contains(
                    "at most \(Int(WorkoutGenerator.focusedSessionSetCap)) direct sets"
                ),
                "the focused-session ceiling is the generator's"
            )

            let rpe = explanation(.sessionRPE).allText
            t.expect(
                rpe.contains("at least \(RecoveryProfile.minimumRecalibrationSamples) rated"),
                "the recalibration minimum is the recovery profile's"
            )
        },

        TestCase("explanations use this person's numbers, not the defaults") { t in
            // Recovery twice as fast halves every half-life shown.
            let fast = RecoveryProfile(scale: 2.0)
            let normalHours = RecoveryProfile.default.halfLifeHours(for: .quads)
            let fastHours = fast.halfLifeHours(for: .quads)
            t.expect(fastHours < normalHours, "a faster scale shortens the half-life")
            t.expect(
                explanation(.muscleFatigue, recovery: fast).allText
                    .contains("\(Int(fastHours.rounded())) h"),
                "the fatigue explanation shows the scaled half-life"
            )

            // Landmarks follow experience.
            for experience in ExperienceLevel.allCases {
                let mev = VolumeLandmarks.landmarks(for: .quads, experience: experience).mev
                let text = explanation(
                    .volumeLandmarks, profile: UserProfile(experience: experience)
                ).allText
                t.expect(
                    text.contains("MEV \(mev.formatted(.number.precision(.fractionLength(0))))"),
                    "\(experience.displayName) sees their own MEV"
                )
            }

            // The session length is the one they set.
            t.expect(
                explanation(.sessionLength, profile: UserProfile(sessionMinutes: 45))
                    .allText.contains("45 minutes"),
                "the session length is theirs"
            )

            // Goal numbers come from the goal.
            let strength = explanation(.goal, profile: UserProfile(goal: .strength)).allText
            t.expect(
                strength.contains(TrainingGoal.strength.preferredRepRange.description),
                "the rep range shown is the strength goal's"
            )
        },

        TestCase("the readiness answers are the ones the engine applies") { t in
            let facts = explanation(.readiness).sections.first?.facts ?? []
            t.expectEqual(facts.count, 5, "five answers")
            t.expectEqual(facts.first?.label, "Great", "best first")
            t.expectEqual(facts.last?.label, "Wrecked", "worst last")

            let wrecked = ReadinessReport(day: .now, feeling: 1)
            let text = facts.last?.value ?? ""
            t.expect(
                text.contains(
                    wrecked.fatigueMultiplier.formatted(.number.precision(.fractionLength(0...2)))
                ),
                "wrecked shows its real multiplier: \(text)"
            )
            t.expect(
                text.contains("\(wrecked.workingSetReduction) fewer"),
                "and its real set reduction"
            )
            t.expect(text.contains("more rep in reserve"), "and its extra rep in reserve")
        },

        TestCase("sessions per week explains the shares and the split it will suggest") { t in
            for days in [1, 3, 4, 6] {
                let profile = UserProfile(daysPerWeek: days)
                let text = explanation(.trainingDays, profile: profile).allText
                let mev = VolumeLandmarks.landmarks(for: .quads, experience: .intermediate).mev
                let share = WorkoutGenerator.sessionShare(
                    deficit: mev, weeklyTarget: mev, daysPerWeek: days
                )
                t.expect(
                    text.contains(
                        "about \(share.formatted(.number.precision(.fractionLength(0)))) sets"
                    ),
                    "\(days) a week shows the generator's own share"
                )
                let options = WorkoutGenerator.suggestableFoci(daysPerWeek: days)
                    .map(\.displayName).joined(separator: ", ")
                t.expect(text.contains(options), "\(days) a week names the split it suggests")
            }
        },

        TestCase("the profile explanations quote the engine and the profile") { t in
            let priority = explanation(.priorityMuscles).allText
            t.expect(
                priority.contains(
                    "at \(Int(WorkoutGenerator.priorityDeficitSaturationSets)) sets short, "
                        + "rather than \(Int(WorkoutGenerator.deficitSaturationSets))"
                ),
                "the priority saturation is the generator's"
            )
            t.expect(
                priority.contains(
                    "×\(WorkoutGenerator.priorityDeficitMultiplier.formatted(.number.precision(.fractionLength(0...1))))"
                ),
                "and so is the multiplier"
            )
            let equivalent = (WorkoutGenerator.priorityTargetWeight * WorkoutGenerator.deficitSaturationSets)
                .formatted(.number.precision(.fractionLength(0)))
            t.expect(
                priority.contains("pulls like an ordinary muscle \(equivalent) sets short"),
                "and so is the pull past the minimum"
            )

            let calves = UserProfile(priorityMuscles: [.calves])
            let mev = VolumeLandmarks.landmarks(for: .calves, experience: calves.experience).mev
            t.expect(
                explanation(.priorityMuscles, profile: calves).allText
                    .contains("MEV \(mev.formatted(.number.precision(.fractionLength(0))))"),
                "a chosen priority shows its own minimum"
            )

            let equipment = explanation(.equipment).allText
            for preset in EquipmentPreset.allCases {
                let count = ExerciseCatalog.bundled.exercises(availableWith: preset.equipment).count
                t.expect(
                    equipment.contains("\(preset.displayName)")
                        && equipment.contains("\(count) exercises"),
                    "\(preset.displayName) is listed with its \(count) exercises"
                )
            }

            let imperial = UserProfile(units: .imperial, bodyweightKg: Mass.kg(fromPounds: 180))
            t.expect(
                explanation(.bodyweight, profile: imperial).allText.contains("180 lb"),
                "bodyweight is shown in their units"
            )
            t.expect(
                explanation(.bodyweight).allText.contains("not set"),
                "and says so when there is none"
            )

            var injured = UserProfile()
            injured.setMuscle(.frontDelts, excluded: true)
            injured.setMuscle(.lowerBack, excluded: true)
            t.expect(
                explanation(.exclusions, profile: injured).allText
                    .contains("2 muscles, 0 exercises"),
                "the exclusions count is theirs"
            )

            let history = explanation(.history).allText
            t.expect(
                history.contains("from \(Int(SetRecord.rirRange.lowerBound)) to "
                    + "\(Int(SetRecord.rirRange.upperBound))"),
                "the RIR range is the model's"
            )
            t.expect(
                history.contains("from \(Int(WorkoutSession.sessionRPERange.lowerBound)) to "
                    + "\(Int(WorkoutSession.sessionRPERange.upperBound))"),
                "and so is the session RPE range"
            )
        },

        TestCase("planning when you train quotes the planner's own times") { t in
            let content = explanation(.schedule)
            let text = content.allText
            let defaults = ScheduleReminderSettings()
            t.expect(text.contains(ReminderPlanner.eveningAskTime.formatted()), "the evening question")
            t.expect(text.contains(ReminderPlanner.morningAskTime.formatted()), "the morning question")
            t.expect(
                text.contains(
                    "between \(ReminderPlanner.quietStart.formatted()) and "
                        + "\(ReminderPlanner.quietEnd.formatted())"
                ),
                "the quiet hours"
            )
            t.expect(
                text.contains("\(ReminderPlanner.askMarginMinutes) minutes before the session"),
                "how early is too early to ask on the day"
            )
            let facts = Dictionary(
                content.sections.flatMap(\.facts).map { ($0.label, $0.value) },
                uniquingKeysWith: { first, _ in first }
            )
            t.expect(
                facts["Meal reminder"]?.hasPrefix(
                    ScheduleReminderSettings.leadText(defaults.mealLeadMinutes) + " before"
                ) == true,
                "the meal reminder's lead time"
            )
            t.expect(
                facts["Starting soon"]?.hasPrefix(
                    ScheduleReminderSettings.leadText(defaults.startLeadMinutes) + " before"
                ) == true,
                "the start reminder's lead time"
            )
            t.expect(
                facts["Snooze"]?.hasPrefix("\(ReminderPlanner.snoozeMinutes) minutes") == true,
                "the snooze"
            )
            t.expect(
                text.contains("If \(ReminderPlanner.unansweredLimit) questions in a row"),
                "when Today offers to stop asking"
            )
            t.expect(text.contains("\(ReminderPlanner.windowDays) days ahead"), "how far ahead")
            t.expect(
                explanation(.trainingDays).related.contains(.schedule),
                "sessions per week points to the schedule"
            )
        },
    ]
)
