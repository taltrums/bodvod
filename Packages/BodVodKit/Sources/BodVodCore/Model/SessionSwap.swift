import Foundation

extension WorkoutSession {
    /// Put `replacement` where an exercise was.
    ///
    /// Nothing logged is lost. An exercise with sets already done keeps them — only
    /// its unlogged sets go — and the replacement follows straight after it. One with
    /// nothing done is replaced outright, in the same place. Either way the
    /// replacement joins any superset the exercise was in. Returns `false` when the
    /// exercise is not in this session.
    @discardableResult
    public mutating func swapEntry(id entryID: UUID, with replacement: ExerciseEntry) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return false }
        let original = entries[index]
        var incoming = replacement
        incoming.supersetGroup = original.supersetGroup

        guard original.completedSetCount > 0 else {
            incoming.order = original.order
            entries[index] = incoming
            return true
        }

        entries[index].sets.removeAll { !$0.isCompleted }
        for position in entries.indices where entries[position].order > original.order {
            entries[position].order += 1
        }
        incoming.order = original.order + 1
        entries.insert(incoming, at: index + 1)
        return true
    }
}
