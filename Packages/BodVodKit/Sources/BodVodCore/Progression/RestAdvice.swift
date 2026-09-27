import Foundation

/// How long to rest after the set just logged.
///
/// The prescribed rest assumes the set went as planned. When it came in closer to
/// failure than the target — fewer reps in reserve — there is more to recover before
/// the next set can match it, so the timer runs longer. It never runs *shorter* for an
/// easy set: rest is cheap next to a failed set, and an easy set is usually a sign the
/// weight should go up next time, not that the next set should be rushed.
public enum RestAdvice {
    /// Extra rest per rep the set came in under its target RIR, as a fraction.
    public static let extraPerRepUnderTarget = 0.10
    /// The most a hard set can lengthen the rest, as a fraction.
    public static let maximumExtra = 0.30

    /// `prescribed` seconds, lengthened when `loggedRIR` is below `targetRIR`, to the
    /// nearest 5 seconds. With no RIR logged, the prescribed rest stands.
    public static func seconds(prescribed: Int, loggedRIR: Double?, targetRIR: Double) -> Int {
        let base = max(prescribed, 0)
        guard let rir = loggedRIR, rir.isFinite, targetRIR.isFinite else { return base }
        let repsUnder = max(0, targetRIR - rir)
        let extra = min(repsUnder * extraPerRepUnderTarget, maximumExtra)
        guard extra > 0 else { return base }
        let lengthened = Double(base) * (1 + extra)
        return Int((lengthened / 5).rounded()) * 5
    }
}
