import BandKit
import Foundation
import Testing

@testable import BandSync

private enum Reason: String, DrainKind {
    case connect, manual
    var isManual: Bool { self == .manual }
}

private typealias Turns = LiveTurns<Reason>

/// A band whose live packets are known, with live heart rate wanted and on.
private func streaming() -> Turns {
    var t = Turns()
    t.wanted = true
    _ = t.next(gen: .four)
    t.answered(true, ok: true)
    return t
}

@Suite struct LiveTurnsTests {
    @Test func aManualDrainTurnsLiveOffDrainsAndTurnsItBackOn() {
        var t = streaming()
        #expect(t.on)
        #expect(t.holds(.manual, gen: .four))
        let held = t.hold(.manual)
        let off = t.next(gen: .four)
        t.answered(false, ok: true)
        let drain = t.next(gen: .four)
        let heldAfter = t.held
        let back = t.next(gen: .four)
        #expect(held)
        #expect(off == .toggle(false))
        #expect(drain == .drain(.manual))
        #expect(heldAfter == nil)
        #expect(back == .toggle(true))
    }

    @Test func otherDrainsWaitWhileLiveIsWanted() {
        var t = streaming()
        let held = t.hold(.connect)
        let waiting = t.next(gen: .four)
        t.wanted = false
        let off = t.next(gen: .four)
        t.answered(false, ok: true)
        let drain = t.next(gen: .four)
        #expect(held)
        #expect(waiting == nil)
        #expect(off == .toggle(false))
        #expect(drain == .drain(.connect))
    }

    @Test func aHeldManualDrainIsNotReplaced() {
        var t = streaming()
        _ = t.hold(.manual)
        let replaced = t.hold(.connect)
        #expect(!replaced)
        #expect(t.held == .manual)
    }

    /// The link drops while a manual drain waits for live heart rate to go
    /// off. On reconnect live heart rate comes back on; the dead drain must
    /// not run in its place, nor keep live heart rate off.
    @Test func linkLostLetsGoOfAHeldDrain() {
        var t = streaming()
        _ = t.hold(.manual)
        _ = t.next(gen: .four) // "off" written; the link drops before the answer
        t.linkLost()
        #expect(t.held == nil)
        #expect(t.sending == nil)
        #expect(!t.on)
        let reconnect = t.next(gen: .four)
        #expect(reconnect == .toggle(true))
    }

    @Test func aFailedOnHoldsNoDrainsUntilTheNextLink() {
        var t = Turns()
        t.wanted = true
        _ = t.next(gen: .four)
        t.answered(true, ok: false)
        #expect(!t.on)
        #expect(!t.usable(.four))
        #expect(!t.holds(.connect, gen: .four))
        t.linkLost()
        #expect(t.usable(.four))
    }

    @Test func aBandWithoutKnownLivePacketsHoldsNothing() {
        var t = Turns()
        t.wanted = true
        #expect(!t.holds(.connect, gen: .five))
        let step = t.next(gen: .five)
        #expect(step == nil)
    }
}
