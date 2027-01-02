import Foundation
import Testing
@testable import BandSync

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@Test func backoffDoublesToCap() {
    #expect((0...8).map { Backoff.delay(failures: $0, base: 30, cap: 1800) }
        == [0, 30, 60, 120, 240, 480, 960, 1800, 1800])
    #expect(Backoff.delay(failures: 10_000, base: 30, cap: 1800) == 1800)
}

@Test func backoffHoldsOffUntilDue() {
    var b = Backoff()
    #expect(b.allows(t0) && b.until == nil)
    #expect(b.fail(now: t0) == t0 + 30)
    #expect(!b.allows(t0 + 29) && b.allows(t0 + 30))
    #expect(b.fail(now: t0 + 30) == t0 + 90)
    #expect(b.failures == 2 && !b.allows(t0 + 89))
}

@Test func backoffResetsOnSuccess() {
    var b = Backoff()
    for _ in 0..<10 { b.fail(now: t0) }
    #expect(b.until == t0 + 1800)
    b.reset()
    #expect(b.failures == 0 && b.until == nil && b.allows(t0))
    #expect(b.fail(now: t0) == t0 + 30)
}
