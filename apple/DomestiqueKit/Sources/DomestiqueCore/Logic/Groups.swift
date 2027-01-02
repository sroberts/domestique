import Foundation

// Muscle groups (groups.ts): the words Trends and Ride Detail show.
public enum Groups {
    /// A group's sets a week over the last n weeks, to one decimal.
    public static func weeklyAvg(_ t: MuscleTrend, _ key: String, _ n: Int = 4) -> Double {
        let ws = t.weeks.suffix(max(0, n))
        if ws.isEmpty { return 0 }
        let sum = ws.reduce(0) { $0 + ($1.sets[key] ?? 0) }
        return Format.jsRound(Double(sum) / Double(ws.count) * 10) / 10
    }

    /// "Legs 7 · Pull 1", in the groups' order, leaving out the empty ones.
    public static func groupLine(_ sets: [String: Int], _ groups: [GroupLabel]) -> String {
        groups
            .filter { (sets[$0.key.rawValue] ?? 0) > 0 }
            .map { "\($0.label) \(sets[$0.key.rawValue]!)" }
            .joined(separator: " · ")
    }

    /// Every group's sets summed over the weeks.
    public static func groupTotals(_ t: MuscleTrend) -> [String: Int] {
        var out: [String: Int] = [:]
        for w in t.weeks {
            for (k, n) in w.sets { out[k, default: 0] += n }
        }
        return out
    }

    /// The key rides after a leg day against the rest, once both have one.
    public static func keyLine(_ t: MuscleTrend) -> String {
        let a = t.keyRides.afterLegDay
        let o = t.keyRides.other
        guard a.rides != 0, o.rides != 0, let aIF = a.medianIF, let oIF = o.medianIF else { return "" }
        let n = { (k: Int) in "\(k) \(k == 1 ? "ride" : "rides")" }
        return "Threshold and VO2 max rides the day after a leg day: median IF \(Format.fixed(aIF, 2)) over \(n(a.rides)), against \(Format.fixed(oIF, 2)) over \(n(o.rides)) otherwise."
    }
}
