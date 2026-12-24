import Foundation

// Chart arithmetic (chart.ts): round ticks, a round top for an axis, and
// which point or bar is under a finger. The SVG path builders stay behind;
// Swift Charts draws the lines.
public enum Chart {
    /// Round tick values spanning [lo, hi], about `count` of them.
    public static func ticks(_ lo: Double, _ hi: Double, count: Int = 4) -> [Double] {
        if !(hi > lo) { return [lo] }
        let raw = (hi - lo) / Double(count)
        let mag = pow(10, (log10(raw)).rounded(.down))
        let step = [1, 2, 2.5, 5, 10].map { $0 * mag }.first { $0 >= raw } ?? raw
        var out: [Double] = []
        var v = (lo / step).rounded(.up) * step
        while v <= hi + 1e-9 {
            out.append(Format.jsRound(v * 1000) / 1000)
            v += step
        }
        return out
    }

    /// A round number at or above v, for the top of an axis; 1 for nothing.
    public static func niceMax(_ v: Double) -> Double {
        if v <= 0 { return 1 }
        let t = ticks(0, v, count: 4)
        let last = t.last ?? v
        if last >= v { return last }
        return last + (t.count > 1 ? t[1] : v) - (t.first ?? 0)
    }

    /// Index of the nearest x, in sorted xs; 0 for none.
    public static func nearest(_ xs: [Double], _ x: Double) -> Int {
        guard !xs.isEmpty else { return 0 }
        var lo = 0
        var hi = xs.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) >> 1
            if xs[mid] < x { lo = mid } else { hi = mid }
        }
        return abs(xs[lo] - x) <= abs(xs[hi] - x) ? lo : hi
    }

    /// The slot under x (from the plot's left edge), clamped to the ends, so
    /// a finger dragged past either end of a bar chart keeps the first or last.
    public static func slotAt(_ x: Double, _ slot: Double, _ n: Int) -> Int {
        if n <= 0 || !(slot > 0) { return 0 }
        let i = (x / slot).rounded(.down)
        return min(n - 1, max(0, i.isFinite ? Int(max(-1, min(Double(n), i))) : 0))
    }
}
