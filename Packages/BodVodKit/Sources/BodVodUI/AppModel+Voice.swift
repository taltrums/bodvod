import BodVodCore
import Foundation
import Observation

/// What a spoken set did, for the note under the workout header and the spoken reply.
public enum VoiceLogResult: Equatable, Sendable {
    case logged(VoiceLoggedSet)
    /// An exercise was named that isn't in this workout.
    case notInWorkout(exerciseName: String)
    /// More than one exercise in this workout fits what was said.
    case unclearExercise
    /// Heard, but not as a set.
    case notUnderstood(heard: String)
    /// Nothing left to log in this workout.
    case nothingLeft
}

public struct VoiceLoggedSet: Equatable, Sendable {
    public let entryID: UUID
    public let setID: UUID
    let previous: SetRecord?
    /// "Barbell Bench Press · 60 kg × 8"
    public let summary: String
    /// "Barbell Bench Press, 60 kilograms, 8 reps."
    public let spoken: String
}

extension AppModel {
    /// The exercises in the workout in progress, which is what speech is matched to
    /// first. Also given to the speech recogniser as words to expect.
    public var voiceLoggingExerciseNames: [String] {
        (activeSession?.orderedEntries ?? []).compactMap { catalog.exercise(id: $0.exerciseID)?.name }
    }

    /// Log a set from what was said, like "bench press, 60 kilos, 8 reps".
    public func logSpokenSet(_ transcript: String) -> VoiceLogResult {
        guard garminUnits == nil, var session = activeSession else { return .nothingLeft }
        let inWorkout = session.orderedEntries.compactMap { catalog.exercise(id: $0.exerciseID) }
        let spoken = SpokenSetParser.parse(transcript, exercises: inWorkout, units: profile.units)

        // Named an exercise, just not one in this workout: say so rather than log the
        // numbers into whatever is next.
        if spoken.exerciseID == nil {
            let here = SpokenSetParser.exerciseMatches(inTranscript: transcript, among: inWorkout)
            if here.score > 0 {
                return .unclearExercise
            }
            let elsewhere = SpokenSetParser.exerciseMatches(
                inTranscript: transcript, among: catalog.exercises
            )
            if elsewhere.score >= 3 {
                let name = elsewhere.ids.count == 1
                    ? elsewhere.ids.first.flatMap { catalog.exercise(id: $0)?.name }
                    : nil
                return .notInWorkout(exerciseName: name ?? "That exercise")
            }
        }

        switch session.applySpokenSet(spoken, catalog: catalog, at: workoutClock) {
        case .nothingToLog:
            return .notUnderstood(heard: transcript)
        case .noExercise:
            return .nothingLeft
        case let .logged(entryID, setID, previous):
            activeSession = session
            guard let entry = session.entries.first(where: { $0.id == entryID }),
                  let record = entry.sets.first(where: { $0.id == setID })
            else { return .nothingLeft }
            let exercise = catalog.exercise(id: entry.exerciseID)
            let name = exercise?.name ?? entry.exerciseID
            let tracksWeight = exercise?.loadStyle.tracksWeight ?? true
            var summary = name + " · "
            var said = name + ", "
            if tracksWeight, record.weightKg > 0 {
                summary += Mass.formatted(record.weightKg, in: profile.units) + " × \(record.reps)"
                let amount = Mass.formatted(record.weightKg, in: profile.units, includeUnit: false)
                said += "\(amount) \(profile.units == .metric ? "kilograms" : "pounds"), "
            } else {
                summary += "\(record.reps) reps"
            }
            said += record.reps == 1 ? "1 rep." : "\(record.reps) reps."
            return .logged(VoiceLoggedSet(
                entryID: entryID, setID: setID, previous: previous, summary: summary, spoken: said
            ))
        }
    }

    /// Put a spoken set back the way it was.
    public func undo(_ logged: VoiceLoggedSet) {
        guard garminUnits == nil, var session = activeSession else { return }
        session.undoSpokenSet(entryID: logged.entryID, setID: logged.setID, previous: logged.previous)
        activeSession = session
    }
}

/// Where a set logged from outside the workout screen, by Siri, is handed over, so
/// the workout screen can start the rest just as it does after a tap.
@MainActor
@Observable
public final class SpokenSetInbox {
    public static let shared = SpokenSetInbox()

    /// The app's model, once the app has made it. Weak: the app owns it.
    @ObservationIgnored public weak var model: AppModel?
    /// The latest set Siri logged, for the workout screen to act on.
    public private(set) var latest: VoiceLoggedSet?

    private init() {}

    /// Log a set from what was said to Siri, and return what to say back.
    public func logFromSiri(_ transcript: String) -> String {
        guard let model, model.activeSession != nil else {
            return "There's no workout in progress. Start one in BodVod, then try again."
        }
        if model.garminUnits != nil { return "Log this set on your Garmin watch." }
        switch model.logSpokenSet(transcript) {
        case .logged(let logged):
            latest = logged
            return "Logged " + logged.spoken
        case .notInWorkout(let name):
            return "\(name) isn't in this workout. Add it in BodVod first."
        case .unclearExercise:
            return "More than one exercise fits. Say its full name."
        case .notUnderstood:
            return "I didn't catch a set. Try bench press, 60 kilos, 8 reps."
        case .nothingLeft:
            return "No exercise in this workout has a set left to log."
        }
    }
}
