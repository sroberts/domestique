import Charts
import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Fitness, fatigue and form over time. Port of LoadChart.svelte.
///
/// Fitness and fatigue share a unit (TSS a day), so they share a chart; form
/// is a different quantity around zero, so it gets its own panel underneath
/// on the same time axis. One pick across both, read out above.
struct LoadChart: View {
    let days: [LoadDay]

    @State private var hover: Int?
    @State private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .caption) private var leadWidth: CGFloat = 28
    @ScaledMetric(relativeTo: .caption) private var trailWidth: CGFloat = 72

    private let fitnessHeight: CGFloat = 180
    private let formHeight: CGFloat = 96

    init(days: [LoadDay]) {
        self.days = days
    }

    /// Form bands as conventionally read.
    private static let bands: [(lo: Double, hi: Double, label: String, shaded: Bool)] = [
        (5, 100, "Fresh", true),
        (-10, 5, "Neutral", false),
        (-30, -10, "Building", true),
        (-100, -30, "Overreach", false),
    ]

    private var dates: [Date] { days.map { ChartFormat.date($0.date) } }
    private var top: Double { PlotMath.niceMax(max(10, days.map { max($0.ctl, $0.atl) }.max() ?? 0)) }
    private var tsbLo: Double { min(-35, ((days.map(\.tsb).min() ?? 0) / 10).rounded(.down) * 10) }
    private var tsbHi: Double { max(25, ((days.map(\.tsb).max() ?? 0) / 10).rounded(.up) * 10) }
    private var selected: Int { hover ?? days.count - 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            if days.indices.contains(selected) {
                readout(days[selected])
            }
            if days.count > 1 {
                let dates = dates
                VStack(spacing: 6) {
                    fitnessChart(dates)
                    formChart(dates)
                }
                .dynamicTypeSize(...ChartStyle.largestType)
                .onWidthChange { width = $0 }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary)
                .accessibilityValue(days.indices.contains(selected) ? spoken(days[selected]) : "")
                .accessibilityChartDescriptor(descriptor(dates))
                .chartStepping(count: days.count, selected: $hover)
            }
        }
    }

    // MARK: Readout

    private func readout(_ d: LoadDay) -> some View {
        ChartReadout(when: hover == nil ? "Today" : Format.day(ChartFormat.date(d.date))) {
            figure("Fitness", Int(d.ctl.rounded()).formatted(), .line(.fitness))
            figure("Fatigue", Int(d.atl.rounded()).formatted(), .line(.fatigue, dashed: true))
            figure("Form", ChartFormat.signed(d.tsb), nil)
            if hover != nil {
                Text("TSS \(Int(d.tss.rounded()))").foregroundStyle(.inkMuted)
            }
        }
    }

    private func figure(_ name: String, _ value: String, _ key: ChartSwatch.Mark?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
            Group {
                if let key {
                    ChartSwatch(key)
                } else {
                    // The form bands, as one swatch.
                    VStack(spacing: 0) {
                        Rectangle().fill(.recoveryGreen)
                        Rectangle().fill(.recoveryAmber)
                    }
                    .frame(width: 10, height: 10)
                    .clipShape(.rect(cornerRadius: 1))
                }
            }
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            .accessibilityHidden(true)
            Text(name)
            ReadoutFigure(value)
        }
    }

    // MARK: Fitness and fatigue

    private func fitnessChart(_ dates: [Date]) -> some View {
        let top = top
        let plotH = fitnessHeight - 14
        let unit = top / plotH
        let last = days[days.count - 1]
        // Direct end labels, nudged apart only if they'd touch: fatigue moves
        // off fitness, and toward the middle when the nudge would leave the panel.
        let gap = 14 * unit
        let away = last.atl <= last.ctl ? -gap : gap
        let fatigueY: Double = {
            guard abs(last.atl - last.ctl) < gap else { return last.atl }
            let moved = last.ctl + away
            return moved < 6 * unit || moved > top - 6 * unit ? last.ctl - away : moved
        }()
        let ticks = PlotMath.ticks(0, top, count: 4)

        return Chart {
            RuleMark(y: .value("Zero", 0))
                .foregroundStyle(.lineStrong)
                .lineStyle(ChartStyle.rule)
            ForEach(days.indices, id: \.self) { i in
                LineMark(x: .value("Day", dates[i]), y: .value("Fitness", days[i].ctl), series: .value("Series", "Fitness"))
                    .foregroundStyle(.fitness)
                    .lineStyle(StrokeStyle(lineWidth: 2.25, lineJoin: .round))
            }
            ForEach(days.indices, id: \.self) { i in
                LineMark(x: .value("Day", dates[i]), y: .value("Fatigue", days[i].atl), series: .value("Series", "Fatigue"))
                    .foregroundStyle(.fatigue)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round, dash: [4, 3]))
            }
            PointMark(x: .value("Day", dates[dates.count - 1]), y: .value("Fitness", last.ctl))
                .symbol {
                    Circle().fill(.fitness).frame(width: 8, height: 8)
                        .overlay(Circle().stroke(.bg, lineWidth: 2))
                }
            if let hover {
                RuleMark(x: .value("Day", dates[hover]))
                    .foregroundStyle(.inkMuted)
                    .lineStyle(ChartStyle.rule)
            }
        }
        .chartXScale(domain: dates[0]...dates[dates.count - 1])
        .chartYScale(domain: 0...top)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: ticks) { value in
                if let v = value.as(Double.self) {
                    if v > 0 {
                        AxisGridLine(stroke: ChartStyle.rule).foregroundStyle(.grid)
                    }
                    AxisValueLabel {
                        AxisText(String(Int(v))).frame(width: leadWidth, alignment: .trailing)
                    }
                }
            }
            AxisMarks(position: .trailing, values: [last.ctl, fatigueY]) { value in
                AxisValueLabel {
                    Group {
                        if value.index == 0 {
                            Text("Fitness").foregroundStyle(.ink)
                        } else {
                            Text("Fatigue").foregroundStyle(.inkMuted)
                        }
                    }
                    .font(.label)
                    .lineLimit(1)
                    .frame(width: trailWidth, alignment: .leading)
                }
            }
        }
        .chartLegend(.hidden)
        .chartXSelection(value: dateSelection(dates))
        .frame(height: fitnessHeight)
    }

    // MARK: Form

    private func formChart(_ dates: [Date]) -> some View {
        let lo = tsbLo, hi = tsbHi
        let unit = (hi - lo) / (formHeight - 16)
        let plotW = max(0, width - leadWidth - trailWidth - 16)
        let barW = max(1, min(6, plotW / CGFloat(max(1, days.count)) - 1))
        let shown = Self.bands.compactMap { b -> (lo: Double, hi: Double, label: String, shaded: Bool)? in
            let top = min(b.hi, hi), bottom = max(b.lo, lo)
            return top > bottom ? (bottom, top, b.label, b.shaded) : nil
        }
        // A sliver of band has no room for its name without overlapping the next.
        let named = shown.filter { ($0.hi - $0.lo) / unit >= 13 }
        let months = dates.enumerated().filter { days[$0.offset].date.hasSuffix("-01") }.map(\.element)
        let selected = selected

        return Chart {
            ForEach(shown.filter(\.shaded), id: \.label) { b in
                RectangleMark(yStart: .value("From", b.lo), yEnd: .value("To", b.hi))
                    .foregroundStyle(.band)
            }
            RuleMark(y: .value("Zero", 0))
                .foregroundStyle(.lineStrong)
                .lineStyle(ChartStyle.rule)
            ForEach(days.indices, id: \.self) { i in
                BarMark(x: .value("Day", dates[i]), yStart: .value("Zero", 0), yEnd: .value("Form", days[i].tsb), width: .fixed(barW))
                    .foregroundStyle(i == selected ? Color.ink : Self.formColor(days[i].tsb))
            }
            if let hover {
                RuleMark(x: .value("Day", dates[hover]))
                    .foregroundStyle(.inkMuted)
                    .lineStyle(ChartStyle.rule)
            }
        }
        .chartXScale(domain: dates[0]...dates[dates.count - 1])
        .chartYScale(domain: lo...hi)
        .chartXAxis {
            AxisMarks(values: months) { value in
                AxisValueLabel(anchor: .top) {
                    if let d = value.as(Date.self) { AxisText(ChartFormat.month(d)) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [0.0]) { _ in
                AxisValueLabel {
                    AxisText("0").frame(width: leadWidth, alignment: .trailing)
                }
            }
            AxisMarks(position: .trailing, values: named.map { ($0.lo + $0.hi) / 2 }) { value in
                AxisValueLabel {
                    AxisText(named[value.index].label).frame(width: trailWidth, alignment: .leading)
                }
            }
        }
        .chartLegend(.hidden)
        .chartXSelection(value: dateSelection(dates))
        .frame(height: formHeight + 20)
    }

    /// Form bars take the colour of their band, the same as Today's form tag.
    static func formColor(_ tsb: Double) -> Color {
        if tsb > 5 { return .recoveryGreen }
        if tsb >= -10 { return .zone1 }
        if tsb >= -30 { return .recoveryAmber }
        return .recoveryRed
    }

    private func dateSelection(_ dates: [Date]) -> Binding<Date?> {
        Binding {
            hover.map { dates[$0] }
        } set: { date in
            let xs = dates.map(\.timeIntervalSinceReferenceDate)
            hover = date.map { PlotMath.nearest(xs, $0.timeIntervalSinceReferenceDate) }
        }
    }

    // MARK: Accessibility

    private var summary: String {
        guard let last = days.last else { return "Training load" }
        return "Fitness \(Int(last.ctl.rounded())), fatigue \(Int(last.atl.rounded())), form \(Int(last.tsb.rounded())) today, over \(days.count) days."
    }

    private func spoken(_ d: LoadDay) -> String {
        let when = hover == nil ? "Today" : Format.day(ChartFormat.date(d.date))
        return "\(when): fitness \(Int(d.ctl.rounded())), fatigue \(Int(d.atl.rounded())), form \(ChartFormat.signed(d.tsb)), TSS \(Int(d.tss.rounded()))"
    }

    private func descriptor(_ dates: [Date]) -> ChartDescriptor {
        let names = days.map { Format.day(ChartFormat.date($0.date)) }
        func series(_ name: String, _ value: (LoadDay) -> Double) -> ChartDescriptor.Series {
            .init(name: name, continuous: true, points: days.indices.map { (Double($0), names[$0], value(days[$0])) })
        }
        let lo = min(tsbLo, 0)
        return ChartDescriptor(
            title: "Training load",
            summary: summary,
            x: .categories(title: "Day", names: names),
            yTitle: "TSS a day",
            yRange: lo...top,
            yFormat: { "\(Int($0.rounded()))" },
            series: [series("Fitness", \.ctl), series("Fatigue", \.atl), series("Form", \.tsb)])
    }
}

#Preview("Load") {
    let days = (0..<120).map { i -> String in
        let t = Double(i)
        let ctl = 40 + 18 * sin(t / 30) + t / 8
        let atl = ctl + 14 * sin(t / 6)
        let tss = max(0, 60 + 50 * sin(t / 2))
        return #"{"date":"\#(PreviewData.ymd(daysAgo: 119 - i))","tss":\#(tss),"ride_tss":\#(tss),"strength_tss":0,"other_tss":0,"ctl":\#(ctl),"atl":\#(atl),"tsb":\#(ctl - atl),"hours":1.5}"#
    }
    let decoded = PreviewData.decode([LoadDay].self, "[\(days.joined(separator: ","))]")
    ScrollView {
        LoadChart(days: decoded).padding(Space.gutter)
    }
    .background(.bg)
}
