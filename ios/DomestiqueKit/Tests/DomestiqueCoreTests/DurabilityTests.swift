import Foundation
import Testing

@testable import DomestiqueCore

// web/test/durability.test.ts, case for case.
@Suite struct DurabilityTests {
    func d(_ pct: Double) -> Durability { Durability(ef: 1.6, decouplingPct: pct, seconds: 4000) }

    @Test func ridesDriftReadsInWordsByHowFarItMoved() {
        #expect(DurabilityText.driftLine(d(0)) == "Power per beat held level from the first half to the second.")
        #expect(DurabilityText.driftLine(d(-1.2)) == "Power per beat rose 1.2% from the first half to the second.")
        #expect(DurabilityText.driftLine(d(3)) == "Heart rate held to power: power per beat fell 3.0% from the first half to the second.")
        let far = DurabilityText.driftLine(d(7.4))
        #expect(far.hasPrefix("Heart rate drifted up against power: power per beat fell 7.4% "))
        #expect(far.hasSuffix(" Under 5% reads as durable."))
    }

    func span(_ rides: Int, _ ef: Double? = nil, _ pct: Double? = nil) -> DurabilitySpan {
        DurabilitySpan(rides: rides, ef: ef, decouplingPct: pct)
    }

    func trend(_ a: DurabilitySpan, _ b: DurabilitySpan) -> DurabilityTrend {
        DurabilityTrend(rides: [], last4Weeks: a, weeks5To12: b)
    }

    @Test func spansAreComparedOnlyOnceEachHasThreeRides() {
        #expect(DurabilityText.compareLine(trend(span(2, 1.6, 3), span(5, 1.4, 7))) == "")
        #expect(DurabilityText.compareLine(trend(span(4, 1.6, 3), span(0))) == "")
        #expect(DurabilityText.compareLine(trend(span(3, 1.6, 3), span(5, 1.42, 7)))
            == "Last 4 weeks against weeks 5 to 12: efficiency 1.60, from 1.42; drift 3.0%, from 7.0%. Medians of 3 and 5 rides.")
    }
}
