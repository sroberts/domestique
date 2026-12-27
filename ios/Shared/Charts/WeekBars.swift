import Charts
import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Weekly load stacked by sport: rides, strength, other. The legend always
/// shows; picking a week reads out its parts. Port of WeekBars.svelte.
struct WeekBars: View {
    let weeks: [Week]

    @State private var hover: Int?
    @State private var width: CGFloat = 0
    @CappedMetric private var leadWidth: CGFloat = 28

    private let height: CGFloat = 160
    /// A surface gap between a week's sports.
    private let gap: CGFloat = 2

    init(weeks: [Week]) {
        self.weeks = weeks
    }

    private struct Part {
        let label: String
        let color: Color
        let value: (Week) -> Double
    }

    private static let parts = [
        Part(label: "Rides", color: .sportRide, value: \.rideTSS),
        Part(label: "Strength", color: .sportStrength, value: \.strengthTSS),
        Part(label: "Other", color: .sportOther, value: \.otherTSS),
    ]

    private static func total(_ w: Week) -> Double { w.rideTSS + w.strengthTSS + w.otherTSS }

    private var top: Double { DomestiqueCore.Chart.niceMax(max(50, weeks.map(Self.total).max() ?? 0)) }
    private var selected: Int { hover ?? weeks.count - 1 }

    /// One drawn piece of a week's stack.
    private struct Segment: Identifiable {
        let week: Int
        let part: Int
        let from: Double
        let to: Double
        let top: Bool
        var id: Int { week * 4 + part }
    }

    private func segments(top: Double) -> [Segment] {
        let unit = top / Double(height - 30)
        var out: [Segment] = []
        for (w, week) in weeks.enumerated() {
            let nonzero = Self.parts.indices.filter { Self.parts[$0].value(week) > 0 }
            var base = 0.0
            for (k, p) in nonzero.enumerated() {
                let v = Self.parts[p].value(week)
                // Each sport above the first gives up a sliver to the gap.
                let from = k > 0 ? min(base + v, base + Double(gap) * unit) : base
                out.append(Segment(week: w, part: p, from: from, to: max(from + unit, base + v), top: k == nonzero.count - 1))
                base += v
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s4) {
                ForEach(Self.parts, id: \.label) { p in
                    ChartKey(p.label, .square(p.color))
                }
            }
            if weeks.indices.contains(selected) {
                readout(weeks[selected])
            }
            if !weeks.isEmpty {
                chart
                    .dynamicTypeSize(...ChartStyle.largestType)
                    .onWidthChange { width = $0 }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Weekly training load for \(weeks.count) weeks")
                    .accessibilityValue(weeks.indices.contains(selected) ? spoken(weeks[selected]) : "")
                    .accessibilityChartDescriptor(descriptor)
                    .chartStepping(count: weeks.count, selected: $hover)
            }
        }
    }

    private func readout(_ w: Week) -> some View {
        ChartReadout(when: hover == nil ? "This week" : "Week of \(Format.day(ChartFormat.date(w.start)))") {
            HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                ReadoutFigure(Int(Self.total(w).rounded()).formatted())
                Text(facts(w))
            }
            if let split = split(w) {
                Text("(\(split))").foregroundStyle(.inkMuted)
            }
        }
    }

    private func facts(_ w: Week) -> String {
        var s = "TSS · \(Self.number(w.hours)) h"
        if w.rideKm > 0 { s += " · \(Self.number(w.rideKm)) km" }
        return s
    }

    /// Only the sports that happened, named as load: "ride 120, strength 30".
    private func split(_ w: Week) -> String? {
        let parts = [("ride", w.rideTSS), ("strength", w.strengthTSS), ("other", w.otherTSS)]
            .filter { $0.1.rounded() > 0 }
            .map { "\($0.0) \(Int($0.1.rounded()))" }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The server's rounded figure, without a trailing ".0".
    private static func number(_ v: Double) -> String {
        v == v.rounded() ? "\(Int(v))" : "\(v)"
    }

    private var chart: some View {
        let top = top
        let n = weeks.count
        let slot = max(1, (width - leadWidth - 28) / CGFloat(max(1, n)))
        let bw = min(24, max(4, slot - 4))
        let radius = min(4, bw / 2)
        return Chart {
            ForEach(segments(top: top)) { s in
                BarMark(x: .value("Week", Double(s.week)), yStart: .value("From", s.from), yEnd: .value("To", s.to), width: .fixed(bw))
                    .foregroundStyle(Self.parts[s.part].color)
                    .clipShape(s.top ? AnyShape(UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius)) : AnyShape(Rectangle()))
                    .opacity(hover != nil && hover != s.week ? ChartStyle.dimmed : 1)
            }
        }
        .chartXScale(domain: -0.5...(Double(n) - 0.5))
        .chartYScale(domain: 0...top)
        .chartXAxis {
            AxisMarks(values: stride(from: 0, to: n, by: 4).map(Double.init)) { value in
                // A date near the right edge hangs left of its bar, so it
                // stays inside the plot at large text sizes.
                AxisValueLabel(anchor: Self.labelAnchor(value.as(Double.self) ?? 0, count: n)) {
                    if let i = value.as(Double.self), weeks.indices.contains(Int(i)) {
                        AxisText(ChartFormat.dayMonth(ChartFormat.date(weeks[Int(i)].start)))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: DomestiqueCore.Chart.ticks(0, top, count: 3)) { value in
                AxisGridLine(stroke: ChartStyle.rule).foregroundStyle(.grid)
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        AxisText(String(Int(v))).frame(width: leadWidth, alignment: .trailing)
                    }
                }
            }
        }
        .chartLegend(.hidden)
        // Every week owns its whole slot, a generous target.
        .chartXSelection(value: Binding {
            hover.map(Double.init)
        } set: { x in
            hover = x.map { DomestiqueCore.Chart.slotAt($0 + 0.5, 1, n) }
        })
        .stateAnimation(value: hover)
        .frame(height: height)
        // Room for the top tick's label, and the last date under the last bar.
        .padding(.top, Space.s2)
        .padding(.trailing, Space.s4)
    }

    /// Centred under its week, except within two weeks of the right edge,
    /// where a centred date would run past the plot.
    static func labelAnchor(_ i: Double, count n: Int) -> UnitPoint {
        Int(i) >= n - 2 ? .topTrailing : .top
    }

    // MARK: Accessibility

    private func spoken(_ w: Week) -> String {
        let when = hover == nil ? "This week" : "Week of \(Format.day(ChartFormat.date(w.start)))"
        var s = "\(when): \(Int(Self.total(w).rounded())) TSS, \(Self.number(w.hours)) hours"
        if w.rideKm > 0 { s += ", \(Self.number(w.rideKm)) kilometres" }
        if let split = split(w) { s += "; \(split)" }
        return s
    }

    private var descriptor: ChartDescriptor {
        let names = weeks.map { "Week of \(Format.day(ChartFormat.date($0.start)))" }
        return ChartDescriptor(
            title: "Weekly training load",
            summary: "Training load each week, stacked by sport",
            x: .categories(title: "Week", names: names),
            yTitle: "TSS",
            yRange: 0...top,
            yFormat: { "\(Int($0.rounded())) TSS" },
            series: Self.parts.map { p in
                .init(name: p.label, continuous: false, points: weeks.indices.map { (Double($0), names[$0], p.value(weeks[$0])) })
            })
    }
}

#Preview("Weeks") {
    let weeks = (0..<12).map { i -> String in
        let monday = PreviewData.ymd(daysAgo: (11 - i) * 7)
        let ride = Double([320, 410, 280, 0, 360, 450, 390, 300, 420, 500, 380, 210][i])
        let lift = Double([60, 80, 75, 90, 70, 0, 85, 80, 60, 75, 90, 40][i])
        return #"{"start":"\#(monday)","ride_tss":\#(ride),"strength_tss":\#(lift),"other_tss":\#(i % 3 == 0 ? 30 : 0),"hours":\#(6 + Double(i % 4) * 1.5),"ride_km":\#(ride / 2),"count":5}"#
    }
    ScrollView {
        WeekBars(weeks: PreviewData.decode([Week].self, "[\(weeks.joined(separator: ","))]"))
            .padding(Space.gutter)
    }
    .background(.bg)
}
