import Testing

@testable import DomestiqueCore

@Suite struct ForegroundWorkTests {
    /// The band drains to the phone before any server is saved.
    @Test func bandSyncsWithoutAServer() {
        let w = ForegroundWork.becameActive(hasBand: true, configured: false, haveMe: false)
        #expect(w == ForegroundWork(syncBand: true))
    }

    @Test func configuredDrainsAndLoadsMeOnce() {
        #expect(ForegroundWork.becameActive(hasBand: true, configured: true, haveMe: false)
            == ForegroundWork(syncBand: true, drainQueue: true, loadMe: true))
        #expect(ForegroundWork.becameActive(hasBand: false, configured: true, haveMe: true)
            == ForegroundWork(drainQueue: true))
    }

    @Test func iPadWithoutServerDoesNothing() {
        #expect(ForegroundWork.becameActive(hasBand: false, configured: false, haveMe: false) == ForegroundWork())
    }
}
