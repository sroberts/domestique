import Foundation

// Weight changes in the middle of a session (weights.ts). Kept apart from the
// live session so the rules can be tested without one.

/// The part of a planned set these rules need.
public protocol PlannedSet {
    var exerciseIndex: Int { get }
    var target: TargetSet { get }
}

/// What a finished set records: the plan's target, and what was lifted.
public struct LoggedTarget: Hashable, Sendable {
    public var targetReps: Int
    public var targetWeightKg: Double
    public var reps: Int
    public var weightKg: Double

    public init(targetReps: Int, targetWeightKg: Double, reps: Int, weightKg: Double) {
        self.targetReps = targetReps
        self.targetWeightKg = targetWeightKg
        self.reps = reps
        self.weightKg = weightKg
    }
}

public enum Weights {
    /// A planned set's target, with any weight carried forward for its
    /// exercise. `override` is the cursor's, keyed by exercise index.
    public static func targetWith(_ slot: some PlannedSet, _ override: [String: Double]) -> TargetSet {
        guard let w = override[String(slot.exerciseIndex)] else { return slot.target }
        return TargetSet(reps: slot.target.reps, weightKg: w)
    }

    /// One tap of the weight buttons: 1 kg under 20 kg, 2.5 kg from 20 up.
    /// Going down from 20 steps by 1, so 20 → 19 and 19 → 20 both work.
    /// `dir` is -1 or 1.
    public static func weightStep(_ kg: Double, _ dir: Int) -> Double {
        (dir < 0 ? kg - 0.01 : kg) < 20 ? 1 : 2.5
    }

    static func clampKg(_ kg: Double) -> Double {
        max(0, min(1000, Format.jsRound(kg * 100) / 100))
    }

    /// The weight for the next set after one tap, before it's started: only
    /// while getting ready or resting. Nil when nothing changes.
    public static func stepNext(_ c: Cursor, _ slot: (any PlannedSet)?, _ dir: Int) -> Double? {
        guard let slot, c.phase == .ready || c.phase == .rest else { return nil }
        let now = targetWith(slot, c.weightOverride).weightKg
        let next = clampKg(now + Double(dir) * weightStep(now, dir))
        return next == now ? nil : next
    }

    /// A weight correction to the set just logged carries to the rest of that
    /// exercise, unless its next set's weight was already chosen separately
    /// (which shows as a carried weight other than the one that was logged).
    public static func correctionCarries(_ carried: Double?, _ loggedKg: Double) -> Bool {
        carried == nil || carried == loggedKg
    }

    /// What a finished set records: the plan's target, and the weight used.
    public static func loggedAt(_ slot: some PlannedSet, _ override: [String: Double]) -> LoggedTarget {
        let t = targetWith(slot, override)
        return LoggedTarget(targetReps: slot.target.reps, targetWeightKg: slot.target.weightKg, reps: t.reps, weightKg: t.weightKg)
    }
}
