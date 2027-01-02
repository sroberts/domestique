import Foundation
import Testing

@testable import DomestiqueCore

// web/test/pending.test.ts, case for case.
@Suite struct PendingTests {
    let sessionOf = { (id: String) -> String? in ["s1": "A", "s2": "A", "s3": "B"][id] }

    @Test func oneSetOfflineReadsAsOneSetNotTwo() {
        let w = Pending.countWaiting([(kind: "session", id: "A"), (kind: "set", id: "s1")], sessionOf: sessionOf)
        #expect(w == Pending.Waiting(sets: 1, others: 0))
        #expect(Pending.waitingNoun(w.sets, w.others) == "1 set")
    }

    @Test func deleteWaitingBesideSetsIsStillNamed() {
        // Discarded session X offline, then logged two sets in session A.
        let w = Pending.countWaiting(
            [(kind: "session-delete", id: "X"), (kind: "session", id: "A"), (kind: "set", id: "s1"), (kind: "set", id: "s2")],
            sessionOf: sessionOf
        )
        #expect(w == Pending.Waiting(sets: 2, others: 1))
        #expect(Pending.waitingNoun(w.sets, w.others) == "2 sets, 1 change")
    }

    @Test func editToSessionWithNoSetsWaitingIsAChange() {
        let w = Pending.countWaiting([(kind: "session", id: "C"), (kind: "session", id: "B"), (kind: "set", id: "s3")], sessionOf: sessionOf)
        #expect(w == Pending.Waiting(sets: 1, others: 1))
        #expect(Pending.waitingNoun(0, 1) == "1 change")
        #expect(Pending.waitingNoun(0, 2) == "2 changes")
        #expect(Pending.waitingNoun(3, 2) == "3 sets, 2 changes")
        #expect(Pending.waitingNoun(0, 0) == "")
    }
}
