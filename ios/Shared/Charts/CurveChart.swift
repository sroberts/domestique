import Charts
import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// One line on a power curve.
struct CurveSeries: Hashable, Sendable {
    enum Style: Hashable, Sendable {
        /// Solid, in ink: this ride, or all time.
        case primary
        /// Dashed, in dust: what it's compared with.
        case compare
    }

    var label: String
    /// Watts, aligned with the chart's durations; 0 is no data.
    var values: [Int]
    var style: Style

    init(label: String, values: [Int], style: Style) {
        self.label = label
        self.values = values
        self.style = style
    }
}

/// Mean-maximal power on a log time axis. Two series at most, with a legend;
/// where the primary series meets or beats the comparison is a personal best.
/// Port of CurveChart.svelte.
struct CurveChart: View {
    let durations: [Int]
    let series: [CurveSeries]
    let markPRs: Bool

    @State private var hover: Int?
    @State private var width: CGFloat = 0
    @CappedMetric private var leadWidth: CGFloat = 30
    /// Room between two duration labels' centres: grows with the labels.
    @CappedMetric private var labelGap: CGFloat = 40

    private let height: CGFloat = 200

    init(durations: [Int], series: [CurveSeries], markPRs: Bool = false) {
        self.durations = durations
        self.series = series
        self.markPRs = markPRs
    }

    /// The last duration any series has a value for.
    private var lastIdx: Int {
        var last = 0
        for s in series {
            for (i, v) in s.values.enumerated() where v > 0 { last = max(last, i) }
        }
        return max(1, min(last, durations.count - 1))
    }

    private var primary: CurveSeries? { series.first { $0.style == .primary } }
    private var compare: CurveSeries? { series.first { $0.style == .compare } }

    private var vmax: Double { Double(max(100, series.flatMap(\.values).max() ?? 0)) * 1.08 }
    private var vmin: Double {
        let vs = series.flatMap { $0.values.prefix(lastIdx + 1) }.filter { $0 > 0 }
        guard let lo = vs.min() else { return 0 }
        return max(0, (Double(lo) * 0.85 / 50).rounded(.down) * 50)
    }

    private var prs: [Int] {
        guard markPRs, let primary, let compare else { return [] }
        return primary.values.indices.filter { i in
            let v = primary.values[i]
            return i <= lastIdx && v > 0 && v >= (compare.values[safe: i] ?? 0)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            FlowRow(spacing: Space.s4, lineSpacing: Space.s1) {
                ForEach(series, id: \.label) { s in
                    ChartKey(s.label, s.style == .primary ? .line(.ink) : .line(.inkMuted, dashed: true))
                }
                if !prs.isEmpty {
                    ChartKey("Personal best", .dot(.pr))
                }
            }
            readout
            if durations.count > 1 {
                chart
                    .dynamicTypeSize(...ChartStyle.largestType)
                    .onWidthChange { width = $0 }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(summary)
                    .accessibilityValue(hover.map(spoken) ?? "")
                    .accessibilityChartDescriptor(descriptor)
                    .chartStepping(count: lastIdx + 1, selected: $hover)
            }
        }
    }

    private var readout: some View {
        Group {
            if let hover {
                FlowRow(spacing: Space.s1, lineSpacing: 0) {
                    Text(Format.dur(durations[hover])).foregroundStyle(.ink)
                    ForEach(series, id: \.label) { s in
                        let v = s.values[safe: hover] ?? 0
                        Text("· \(s.label)")
                        Text(v > 0 ? "\(v) W" : "–").foregroundStyle(.ink)
                    }
                }
            } else {
                Text("Touch the chart to read a duration.")
            }
        }
        .font(.monoSmall)
        .foregroundStyle(.inkMuted)
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var chart: some View {
        let last = lastIdx
        let lo = vmin, hi = vmax
        let xs = durations.prefix(last + 1).map { Double(max(1, $0)) }
        let prs = prs
        return Chart {
            if let compare {
                ForEach(runs(compare, last: last), id: \.self) { run in
                    ForEach(run, id: \.self) { i in
                        LineMark(x: .value("Duration", xs[i]), y: .value("Watts", compare.values[i]), series: .value("Run", "c\(run[0])"))
                            .foregroundStyle(.inkMuted)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [5, 4]))
                    }
                }
            }
            if let primary {
                ForEach(runs(primary, last: last), id: \.self) { run in
                    ForEach(run, id: \.self) { i in
                        LineMark(x: .value("Duration", xs[i]), y: .value("Watts", primary.values[i]), series: .value("Run", "p\(run[0])"))
                            .foregroundStyle(.ink)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                }
                ForEach(prs, id: \.self) { i in
                    PointMark(x: .value("Duration", xs[i]), y: .value("Watts", primary.values[i]))
                        .symbol {
                            Circle().fill(.pr).frame(width: 8, height: 8)
                                .overlay(Circle().stroke(.bg, lineWidth: 2))
                        }
                }
            }
            if let hover, hover < xs.count {
                RuleMark(x: .value("Duration", xs[hover]))
                    .foregroundStyle(.inkMuted)
                    .lineStyle(ChartStyle.rule)
            }
        }
        .chartXScale(domain: xs[0]...xs[last], type: .log)
        .chartYScale(domain: lo...hi)
        .chartXAxis {
            let labelled = labelIdx(xs).map { xs[$0] }
            AxisMarks(values: labelled) { value in
                // The ends hang inward, so the first and last durations show.
                AxisValueLabel(anchor: value.index == 0 ? .topLeading : value.as(Double.self) == xs[last] ? .topTrailing : .top) {
                    if let d = value.as(Double.self) {
                        AxisText(Format.dur(Int(d.rounded())).replacingOccurrences(of: " ", with: ""))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: DomestiqueCore.Chart.ticks(lo, hi, count: 4)) { value in
                AxisGridLine(stroke: ChartStyle.rule).foregroundStyle(.grid)
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        AxisText(String(Int(v))).frame(width: leadWidth, alignment: .trailing)
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartXSelection(value: Binding {
            hover.map { xs[min($0, xs.count - 1)] }
        } set: { x in
            // Nearest on the log scale, as the finger sees it.
            hover = x.map { DomestiqueCore.Chart.nearest(xs.map(log), log(max(1, $0))) }
        })
        .frame(height: height)
        // Room for the top tick's label, and the last date under the last bar.
        .padding(.top, Space.s2)
        .padding(.trailing, Space.s4)
    }

    /// Unbroken stretches of a series: a 0 is no data and breaks the line.
    private func runs(_ s: CurveSeries, last: Int) -> [[Int]] {
        var out: [[Int]] = []
        var cur: [Int] = []
        for i in 0...last {
            if (s.values[safe: i] ?? 0) > 0 {
                cur.append(i)
            } else if !cur.isEmpty {
                out.append(cur)
                cur = []
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// Durations people think in, skipping any that would collide.
    private func labelIdx(_ xs: [Double]) -> [Int] {
        let plotW = max(1, width - leadWidth - 24)
        let (a, b) = (log(xs[0]), log(xs[xs.count - 1]))
        func x(_ i: Int) -> Double { b > a ? (log(xs[i]) - a) / (b - a) * plotW : 0 }
        var out: [Int] = []
        for i in [0, 2, 5, 8, 11, 14, 16] where i < xs.count {
            if let prev = out.last, x(i) - x(prev) < labelGap { continue }
            // Centred this near the right edge, it would hang off the plot;
            // only the last duration, which hangs inward, goes there.
            if i != xs.count - 1, plotW - x(i) < labelGap / 2 { continue }
            out.append(i)
        }
        return out
    }

    // MARK: Accessibility

    private var summary: String {
        let parts = series.map { s in
            "\(s.label) \(s.values[safe: 0] ?? 0) W at 1 s, \(s.values[safe: 11] ?? 0) W at 20 min"
        }
        return "Power curve: " + parts.joined(separator: "; ")
    }

    private func spoken(_ i: Int) -> String {
        let parts = series.map { s in
            let v = s.values[safe: i] ?? 0
            return "\(s.label) \(v > 0 ? "\(v) watts" : "no data")"
        }
        return "\(Format.dur(durations[i])): " + parts.joined(separator: ", ")
    }

    private var descriptor: ChartDescriptor {
        let last = lastIdx
        let names = durations.prefix(last + 1).map { Format.dur($0) }
        return ChartDescriptor(
            title: "Power curve",
            summary: summary,
            x: .categories(title: "Duration", names: names),
            yTitle: "Watts",
            yRange: vmin...vmax,
            yFormat: { "\(Int($0.rounded())) W" },
            series: series.map { s in
                .init(name: s.label, continuous: true, points: (0...last).compactMap { i in
                    let v = s.values[safe: i] ?? 0
                    return v > 0 ? (Double(i), names[i], Double(v)) : nil
                })
            })
    }
}

private extension Array {
    /// The element at i, or nil past either end.
    subscript(safe i: Int) -> Element? {
        indices.contains(i) ? self[i] : nil
    }
}

#Preview("Power curve") {
    let durations = [1, 2, 5, 10, 15, 30, 60, 120, 180, 300, 600, 1200, 1800, 2700, 3600, 5400, 7200]
    let ride = [980, 940, 820, 700, 610, 480, 390, 330, 310, 290, 270, 255, 248, 0, 0, 0, 0]
    let best = [1050, 990, 860, 690, 600, 470, 400, 340, 315, 300, 285, 268, 258, 245, 236, 220, 205]
    ScrollView {
        CurveChart(durations: durations, series: [
            CurveSeries(label: "This ride", values: ride, style: .primary),
            CurveSeries(label: "90 days", values: best, style: .compare),
        ], markPRs: true)
        .padding(Space.gutter)
    }
    .background(.bg)
}
