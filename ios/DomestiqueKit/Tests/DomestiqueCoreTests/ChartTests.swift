import Foundation
import Testing

@testable import DomestiqueCore

// web/test/chart.test.ts, case for case, then ticks, niceMax and nearest.
@Suite struct ChartTests {
    @Test func dragPicksTheSlotUnderTheFingerClampedToTheEnds() {
        #expect(Chart.slotAt(0, 20, 14) == 0)
        #expect(Chart.slotAt(39.9, 20, 14) == 1)
        #expect(Chart.slotAt(40, 20, 14) == 2)
        #expect(Chart.slotAt(-30, 20, 14) == 0)
        #expect(Chart.slotAt(10_000, 20, 14) == 13)
        #expect(Chart.slotAt(50, 0, 14) == 0)
        #expect(Chart.slotAt(50, 20, 0) == 0)
    }

    @Test func ticksAreRound() {
        #expect(Chart.ticks(0, 100) == [0, 25, 50, 75, 100])
        #expect(Chart.ticks(0, 7) == [0, 2, 4, 6])
        #expect(Chart.ticks(13, 87) == [20, 40, 60, 80])
        #expect(Chart.ticks(0, 0.3) == [0, 0.1, 0.2, 0.3])
        #expect(Chart.ticks(5, 5) == [5])
        #expect(Chart.ticks(5, 1) == [5])
    }

    @Test func niceMaxIsTheNextRoundTick() {
        #expect(Chart.niceMax(0) == 1)
        #expect(Chart.niceMax(-3) == 1)
        #expect(Chart.niceMax(100) == 100)
        #expect(Chart.niceMax(7) == 8)
        #expect(Chart.niceMax(93) == 100)
    }

    @Test func nearestFindsTheClosestX() {
        let xs: [Double] = [0, 10, 20, 30]
        #expect(Chart.nearest(xs, -5) == 0)
        #expect(Chart.nearest(xs, 4) == 0)
        #expect(Chart.nearest(xs, 5) == 0, "a tie goes left")
        #expect(Chart.nearest(xs, 6) == 1)
        #expect(Chart.nearest(xs, 29) == 3)
        #expect(Chart.nearest(xs, 99) == 3)
        #expect(Chart.nearest([7], 99) == 0)
    }
}
