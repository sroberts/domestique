import Foundation

// Aerobic durability, said plainly (durability.ts): how well heart rate held
// to power on a long steady ride, and how that has moved over 12 weeks.
// Named apart from the Durability model.
public enum DurabilityText {
    /// Drift under this reads as durable (the usual line for Pw:HR).
    public static let durablePct = 5

    /// The fewest rides on each side before the two spans are set side by side.
    public static let compareMin = 3

    static func pct(_ v: Double) -> String { "\(Format.fixed(abs(v), 1))%" }

    /// One line on a ride's drift, from the first half to the second.
    public static func driftLine(_ d: Durability) -> String {
        let v = d.decouplingPct
        if v == 0 { return "Power per beat held level from the first half to the second." }
        if v < 0 { return "Power per beat rose \(pct(v)) from the first half to the second." }
        if v < Double(durablePct) {
            return "Heart rate held to power: power per beat fell \(pct(v)) from the first half to the second."
        }
        return "Heart rate drifted up against power: power per beat fell \(pct(v)) from the first half to the second. Under \(durablePct)% reads as durable."
    }

    /// The last four weeks against the eight before, or "" until each side
    /// has enough rides to say anything.
    public static func compareLine(_ t: DurabilityTrend) -> String {
        let a = t.last4Weeks
        let b = t.weeks5To12
        guard a.rides >= compareMin, b.rides >= compareMin, let aEF = a.ef, let bEF = b.ef else { return "" }
        let ef = "efficiency \(Format.fixed(aEF, 2)), from \(Format.fixed(bEF, 2))"
        var drift = ""
        if let ad = a.decouplingPct, let bd = b.decouplingPct { drift = "; drift \(pct(ad)), from \(pct(bd))" }
        return "Last 4 weeks against weeks 5 to 12: \(ef)\(drift). Medians of \(a.rides) and \(b.rides) rides."
    }
}
