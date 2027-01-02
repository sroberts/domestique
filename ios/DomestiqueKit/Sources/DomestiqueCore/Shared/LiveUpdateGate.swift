import Foundation

/// Decides when the Live Activity is told about a new `SessionLiveState`.
/// A step (a set logged, rest begun, the exercise changed) goes at once;
/// live heart rate alone changes every second or so, so it goes at most
/// every `heartRateEvery` and the latest reading is sent when that's up.
/// iOS budgets Live Activity updates; the session's own steps come first.
public struct LiveUpdateGate: Sendable {
    public enum Decision: Equatable, Sendable {
        case send
        /// Nothing the Lock Screen shows changed.
        case skip
        /// Only heart rate changed: send the latest at this time.
        case wait(until: Date)
    }

    public let heartRateEvery: TimeInterval
    public private(set) var lastSent: SessionLiveState?
    private var sentAt: Date?

    public init(heartRateEvery: TimeInterval = 10) {
        self.heartRateEvery = heartRateEvery
    }

    public func decide(_ s: SessionLiveState, now: Date) -> Decision {
        guard let last = lastSent, let at = sentAt else { return .send }
        if s == last { return .skip }
        if s.withoutBPM != last.withoutBPM { return .send }
        let due = at.addingTimeInterval(heartRateEvery)
        return now >= due ? .send : .wait(until: due)
    }

    /// Call once `s` has gone to the Live Activity.
    public mutating func sent(_ s: SessionLiveState, at now: Date) {
        lastSent = s
        sentAt = now
    }

    /// The session ended: the next one starts fresh.
    public mutating func reset() {
        lastSent = nil
        sentAt = nil
    }
}
