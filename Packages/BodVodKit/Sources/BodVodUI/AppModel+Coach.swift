import BodVodCore
import Foundation

extension AppModel {
    /// What the fitness chat tells the on-device model about the person, built from
    /// what the app already shows them. Nothing here leaves the phone.
    var coachContext: FitnessChatContext {
        let units = profile.units
        let weight: (Double) -> String = { Mass.formatted($0, in: units) }

        let todaysPlan = plan.map { planned -> String in
            let p = planned.prescription
            var line = "\(planned.exercise.name): \(p.sets) × \(p.reps)"
            if let kg = p.weightKg { line += " at \(weight(kg))" }
            return line
        }

        let recentWorkouts = sessions
            .filter { $0.endedAt != nil && $0.startedAt <= asOf }
            .sorted { $0.startedAt > $1.startedAt }
            .prefix(4)
            .map { session -> String in
                let names = session.orderedEntries
                    .compactMap { catalog.exercise(id: $0.exerciseID)?.name }
                    .prefix(5)
                    .joined(separator: ", ")
                let day = session.startedAt.formatted(.dateTime.day().month(.abbreviated))
                return "\(day): \(names.isEmpty ? session.title : names)"
            }

        let mostTired = readouts
            .filter { $0.fatigue >= 0.6 }
            .sorted { $0.fatigue > $1.fatigue }
            .prefix(4)
            .map { "\($0.muscle.displayName) (\(Int(($0.fatigue * 100).rounded()))% tired)" }

        let records = recentRecords
            .filter { $0.kind == .heaviestWeight || $0.kind == .estimatedOneRepMax }
            .prefix(4)
            .compactMap { record -> String? in
                guard let name = catalog.exercise(id: record.exerciseID)?.name else { return nil }
                return "\(name), \(record.kind.displayName): \(weight(record.value))"
            }

        return FitnessChatContext(
            goal: profile.goal.displayName,
            experience: profile.experience.displayName,
            ageRange: profile.ageBand(on: asOf)?.displayName,
            daysPerWeek: profile.daysPerWeek,
            sessionMinutes: profile.sessionMinutes,
            units: units == .metric ? "kg" : "lb",
            readiness: profile.readiness(on: asOf)?.displayName,
            sessionsThisWeek: sessionsThisWeek,
            todaysPlan: todaysPlan,
            recentWorkouts: Array(recentWorkouts),
            belowWeeklyMinimum: underTrained.prefix(5).map(\.muscle.displayName),
            aboveWeeklyMaximum: overreaching.prefix(5).map(\.muscle.displayName),
            mostTired: Array(mostTired),
            recentRecords: Array(records),
            isRestDay: profile.isRestDay(asOf)
        )
    }
}

extension AppModel {
    /// The chat's answers on iPhones without Apple Intelligence, and the fallback
    /// when the on-device model doesn't answer.
    var offlineCoach: OfflineCoach {
        OfflineCoach(context: coachContext, profile: profile, recovery: recovery, catalog: catalog)
    }
}
