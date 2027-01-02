import BandKit
import Foundation

/// A drain's reason, as far as live heart rate cares: a manual drain turns
/// live heart rate off for itself; the others wait for it to be let go.
public protocol DrainKind: Equatable, Sendable {
    var isManual: Bool { get }
}

/// Live heart rate and drains take turns on one connection: the band
/// streams only between drains. This is the bookkeeping, apart from the
/// Bluetooth: what's wanted, what the band last answered, and the drain
/// held until streaming stops. `BandCentral` asks `next` what to do.
public struct LiveTurns<Reason: DrainKind>: Sendable {
    /// The session screen wants live heart rate.
    public var wanted = false
    /// The band streams it, as far as we know: the last toggle it answered.
    public var on = false
    /// A toggle written and not yet answered.
    public private(set) var sending: Bool?
    /// A toggle failed on this connection: don't try again until the next.
    public private(set) var failed = false
    /// A drain waiting for live heart rate to stop.
    public private(set) var held: Reason?

    public enum Step: Equatable, Sendable {
        /// Write a toggle, on or off; `sending` now holds it.
        case toggle(Bool)
        /// Run the drain that was held; it's no longer held.
        case drain(Reason)
    }

    public init() {}

    /// Wanted, and this band can give it: one that can't (a 5.0, or a
    /// toggle that failed) holds no drains.
    public func usable(_ gen: Gen?) -> Bool {
        guard wanted, !failed, let gen else { return false }
        return Realtime.layoutConfirmed(gen)
    }

    /// Whether a drain for `reason` must wait for live heart rate.
    public func holds(_ reason: Reason, gen: Gen?) -> Bool {
        on || sending != nil || (usable(gen) && !reason.isManual)
    }

    /// Keeps a drain for when live heart rate stops. A held manual drain
    /// isn't replaced. Returns whether `reason` is newly held.
    public mutating func hold(_ reason: Reason) -> Bool {
        guard held?.isManual != true, held != reason else { return false }
        held = reason
        return true
    }

    /// The next thing to do, between drains: one toggle at a time, then the
    /// drain that was waiting. Nil while a toggle is unanswered or nothing
    /// is due.
    public mutating func next(gen: Gen?) -> Step? {
        guard sending == nil else { return nil }
        let want = usable(gen) && held?.isManual != true
        if want != on {
            sending = want
            return .toggle(want)
        }
        if !on, let r = held, r.isManual || !usable(gen) {
            held = nil
            return .drain(r)
        }
        return nil
    }

    /// The band answered a toggle. A failed "on" isn't tried again on this
    /// connection; a failed "off" counts as off, so a waiting drain still
    /// runs.
    public mutating func answered(_ on: Bool, ok: Bool) {
        sending = nil
        if ok {
            self.on = on
        } else {
            if on { failed = true }
            self.on = false
        }
    }

    /// The link is gone, and with it the band's streaming, any toggle in
    /// flight and a drain held for live heart rate (its waiters are let go;
    /// the next connect decides afresh). What's wanted stays.
    public mutating func linkLost() {
        on = false
        sending = nil
        failed = false
        held = nil
    }
}
