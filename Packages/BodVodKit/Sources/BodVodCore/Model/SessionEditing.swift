import Foundation

// Correcting a logged session after the fact.
//
// Nothing in the engine stores a result — records, recovery, weekly volume, and the
// next plan are all worked out from the log each time. So fixing a mis-logged set is
// the whole of fixing everything that came from it, and these are the only edits a
// past session needs.

extension SetRecord {
    /// Reps in reserve a set can be logged with. Past about five a set is barely
    /// training, but the model accepts up to ten rather than rewrite what was entered.
    public static let rirRange: ClosedRange<Double> = 0...10
}

extension WorkoutSession {
    /// How hard a whole session can be rated.
    public static let sessionRPERange: ClosedRange<Double> = 1...10

    /// Change a logged set's numbers. `nil` leaves a value as it was. Values are
    /// clamped to what a set can be: no negative reps or weight, and reps in reserve
    /// within ``SetRecord/rirRange``. Returns `false` when the set is not in this
    /// session.
    @discardableResult
    public mutating func updateSet(
        id setID: UUID,
        inEntry entryID: UUID,
        reps: Int? = nil,
        weightKg: Double? = nil,
        rir: Double? = nil
    ) -> Bool {
        guard let entry = entries.firstIndex(where: { $0.id == entryID }),
              let set = entries[entry].sets.firstIndex(where: { $0.id == setID })
        else { return false }

        if let reps {
            entries[entry].sets[set].reps = max(0, reps)
        }
        if let weightKg, weightKg.isFinite {
            entries[entry].sets[set].weightKg = max(0, weightKg)
        }
        if let rir, rir.isFinite {
            entries[entry].sets[set].rir = rir.clamped(to: SetRecord.rirRange)
        }
        return true
    }

    /// Set or clear a logged set's reps in reserve. `nil` goes back to "not
    /// recorded", which the engine reads as 2 — the middle of the productive range.
    /// Returns `false` when the set is not in this session.
    @discardableResult
    public mutating func setRIR(_ rir: Double?, forSet setID: UUID, inEntry entryID: UUID) -> Bool {
        guard let entry = entries.firstIndex(where: { $0.id == entryID }),
              let set = entries[entry].sets.firstIndex(where: { $0.id == setID })
        else { return false }

        if let rir {
            guard rir.isFinite else { return false }
            entries[entry].sets[set].rir = rir.clamped(to: SetRecord.rirRange)
        } else {
            entries[entry].sets[set].rir = nil
        }
        return true
    }

    /// Remove one set — and the exercise with it, when that was its last set, so a
    /// session never keeps an exercise with nothing logged. Returns `false` when the
    /// set is not in this session.
    @discardableResult
    public mutating func removeSet(id setID: UUID, inEntry entryID: UUID) -> Bool {
        guard let entry = entries.firstIndex(where: { $0.id == entryID }),
              let set = entries[entry].sets.firstIndex(where: { $0.id == setID })
        else { return false }

        entries[entry].sets.remove(at: set)
        if entries[entry].sets.isEmpty {
            entries.remove(at: entry)
        }
        return true
    }

    /// Remove a whole exercise. Returns `false` when it is not in this session.
    @discardableResult
    public mutating func removeEntry(id entryID: UUID) -> Bool {
        guard let entry = entries.firstIndex(where: { $0.id == entryID }) else { return false }
        entries.remove(at: entry)
        return true
    }

    /// Rate the session, or clear the rating. Clamped to ``sessionRPERange``; a value
    /// that is not a number clears it rather than being stored.
    public mutating func setSessionRPE(_ rpe: Double?) {
        guard let rpe, rpe.isFinite else {
            sessionRPE = nil
            return
        }
        sessionRPE = rpe.clamped(to: Self.sessionRPERange)
    }
}

extension Double {
    /// This value, held inside `range`.
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
