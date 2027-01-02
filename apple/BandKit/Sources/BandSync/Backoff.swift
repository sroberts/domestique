import Foundation

/// How long to hold off after consecutive failures: `base` after the first,
/// doubling each time up to `cap`. A success starts it over.
public struct Backoff: Sendable, Equatable {
    public let base: TimeInterval
    public let cap: TimeInterval
    /// Failures since the last success.
    public private(set) var failures = 0
    /// When the next try may start, or nil if it may start now.
    public private(set) var until: Date?

    public init(base: TimeInterval = 30, cap: TimeInterval = 30 * 60) {
        self.base = base
        self.cap = cap
    }

    /// The wait after `failures` failures in a row.
    public static func delay(failures: Int, base: TimeInterval, cap: TimeInterval) -> TimeInterval {
        guard failures > 0 else { return 0 }
        return min(cap, base * pow(2, Double(min(failures - 1, 32))))
    }

    /// Records a failure at `now` and returns when the next try may start.
    @discardableResult
    public mutating func fail(now: Date) -> Date {
        failures += 1
        let next = now + Self.delay(failures: failures, base: base, cap: cap)
        until = next
        return next
    }

    /// A success, or a fresh start: the next failure waits `base` again.
    public mutating func reset() {
        failures = 0
        until = nil
    }

    /// Whether a try may start at `now`.
    public func allows(_ now: Date) -> Bool {
        guard let until else { return true }
        return now >= until
    }
}
