import Foundation

// Supersets: two or more exercises done back to back, resting after the round.
//
// The model has carried `ExerciseEntry.supersetGroup` since the first version; these
// are the edits and the one question the workout screen needs answered — after this
// set, rest, or go straight to the next exercise?

extension WorkoutSession {
    /// Pair an exercise with the one after it — or bring that one into the superset
    /// it is already in. Returns `false` when there is no exercise after it.
    @discardableResult
    public mutating func linkWithNext(_ entryID: UUID) -> Bool {
        let ordered = orderedEntries
        guard let position = ordered.firstIndex(where: { $0.id == entryID }),
              position + 1 < ordered.count
        else { return false }

        let first = ordered[position]
        let second = ordered[position + 1]
        let group = first.supersetGroup ?? second.supersetGroup ?? nextSupersetGroup
        // Two supersets meeting become one.
        let merging = Set([first.supersetGroup, second.supersetGroup].compactMap { $0 })

        for index in entries.indices {
            let entry = entries[index]
            if entry.id == first.id || entry.id == second.id
                || entry.supersetGroup.map(merging.contains) == true {
                entries[index].supersetGroup = group
            }
        }
        return true
    }

    /// Take an exercise out of its superset. A superset left with one exercise is no
    /// superset, so that one is taken out too.
    public mutating func unlinkSuperset(_ entryID: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == entryID }),
              let group = entries[index].supersetGroup
        else { return }
        entries[index].supersetGroup = nil

        let remaining = entries.indices.filter { entries[$0].supersetGroup == group }
        if remaining.count == 1, let last = remaining.first {
            entries[last].supersetGroup = nil
        }
    }

    /// The exercises in the same superset as this one, including it, in order. Empty
    /// when it is not in one.
    public func superset(containing entryID: UUID) -> [ExerciseEntry] {
        guard let group = entries.first(where: { $0.id == entryID })?.supersetGroup else {
            return []
        }
        return orderedEntries.filter { $0.supersetGroup == group }
    }

    /// "A", "B", … — each superset lettered by where it first appears in the workout.
    public func supersetLabel(for entryID: UUID) -> String? {
        guard let group = entries.first(where: { $0.id == entryID })?.supersetGroup else {
            return nil
        }
        var seen: [Int] = []
        for entry in orderedEntries {
            if let other = entry.supersetGroup, !seen.contains(other) {
                seen.append(other)
            }
        }
        guard let rank = seen.firstIndex(of: group) else { return nil }
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return rank < letters.count ? String(letters[rank]) : "\(rank + 1)"
    }

    /// Where to go after logging a working set of this exercise: the next exercise in
    /// its superset that is behind on sets and still has one to do. `nil` means the
    /// round is done — time to rest.
    ///
    /// Counting sets rather than following a fixed order is what copes with real
    /// workouts: if one exercise has fewer sets than its partner, the partner simply
    /// carries on, resting between sets like any other exercise.
    public func nextInSuperset(after entryID: UUID) -> ExerciseEntry? {
        let members = superset(containing: entryID)
        guard let position = members.firstIndex(where: { $0.id == entryID }) else { return nil }
        let done = members[position].completedWorkingSets.count

        let rotation = Array(members[(position + 1)...]) + Array(members[..<position])
        return rotation.first { partner in
            partner.sets.contains { !$0.isCompleted && $0.kind != .warmup }
                && partner.completedWorkingSets.count < done
        }
    }

    /// The next exercise with a set to do, following the current superset round.
    public func nextPendingEntry(after entryID: UUID? = nil) -> ExerciseEntry? {
        guard let entryID else {
            return orderedEntries.first { $0.nextPendingSet != nil }
        }
        if let partner = nextInSuperset(after: entryID) { return partner }
        if let member = superset(containing: entryID).first(where: { $0.nextPendingSet != nil }) {
            return member
        }
        let ordered = orderedEntries
        guard let index = ordered.firstIndex(where: { $0.id == entryID }) else {
            return ordered.first { $0.nextPendingSet != nil }
        }
        return ordered.dropFirst(index).first { $0.nextPendingSet != nil }
    }

    /// Take the last exercise out of any superset that has only one left — after the
    /// other was removed, say. A superset of one is not a superset.
    public mutating func dissolveLoneSupersets() {
        let counts = Dictionary(grouping: entries.compactMap(\.supersetGroup), by: { $0 })
            .mapValues(\.count)
        for index in entries.indices {
            if let group = entries[index].supersetGroup, counts[group] == 1 {
                entries[index].supersetGroup = nil
            }
        }
    }

    private var nextSupersetGroup: Int {
        (entries.compactMap(\.supersetGroup).max() ?? 0) + 1
    }
}
