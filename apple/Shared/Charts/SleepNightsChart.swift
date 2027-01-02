import Charts
import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Each night's time asleep as a bar, with a tick for the usual need
/// (Whoop's baseline). One series, so no legend box: the key names the bar
/// and the tick. Port of SleepNights.svelte.
///
/// `selected` is shared with SleepWindowChart; `nil` is last night.
struct SleepNightsChart: View {
    let nights: [SleepNight]
    @Binding var selected: Int?

    @State private var width: CGFloat = 0
    @CappedMetric private var leadWidth: CGFloat = 24

    private let height: CGFloat = 168

    init(nights: [SleepNight], selected: Binding<Int?>) {
        self.nights = nights
        self._selected = selected
    }

    private var current: Int { selected ?? nights.count - 1 }

    /// Measured against the usual need, as the rest of the screen is.
    private var top: Double {
        DomestiqueCore.Chart.niceMax(max(8, nights.map { Double(max($0.asleepS, $0.baselineS ?? 0)) / 3600 }.max() ?? 0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s4) {
                ChartKey("Asleep", .square(.sleepDeep))
                ChartKey("Your usual need", .tick(.ink))
            }
            .accessibilityHidden(true)
            if nights.indices.contains(current) {
                let n = nights[current]
                ChartReadout(when: selected == nil ? "Last night" : Format.day(ChartFormat.date(n.date))) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                        ReadoutFigure(Format.hm(n.asleepS))
                        Text(n.baselineS.map { "asleep · your usual need \(Format.hm($0))" } ?? "asleep")
                    }
                }
            }
            if !nights.isEmpty {
                chart
                    .dynamicTypeSize(...ChartStyle.largestType)
                    .onWidthChange { width = $0 }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Hours asleep each night for \(nights.count) nights, against your usual need")
                    .accessibilityValue(spoken)
                    .accessibilityChartDescriptor(descriptor)
                    .chartStepping(count: nights.count, selected: $selected)
            }
        }
    }

    private var chart: some View {
        let top = top
        let n = nights.count
        let slot = max(1, (width - leadWidth - 32) / CGFloat(max(1, n)))
        let bw = min(18, max(2, slot - 2))
        let radius = min(4, bw / 2)
        // The need tick overhangs its bar by 2 pt a side, in slot units.
        let overhang = Double((bw / 2 + 2) / slot)
        let every = max(1, Int((Double(n) / 6).rounded(.up)))
        let labelled = (0..<n).filter { (n - 1 - $0) % every == 0 }.map(Double.init)
        return Chart {
            ForEach(nights.indices, id: \.self) { i in
                let night = nights[i]
                let dim = selected != nil && selected != i ? ChartStyle.dimmed : 1
                BarMark(x: .value("Night", Double(i)), yStart: .value("Zero", 0), yEnd: .value("Asleep", Double(night.asleepS) / 3600), width: .fixed(bw))
                    .foregroundStyle(.sleepDeep)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius))
                    .opacity(dim)
                if let need = night.baselineS, need > 0 {
                    RuleMark(xStart: .value("From", Double(i) - overhang), xEnd: .value("To", Double(i) + overhang),
                             y: .value("Usual need", Double(need) / 3600))
                        .foregroundStyle(.ink)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        .opacity(dim)
                }
            }
        }
        .chartXScale(domain: -0.5...(Double(n) - 0.5))
        .chartYScale(domain: 0...top)
        .chartXAxis {
            AxisMarks(values: labelled) { value in
                AxisValueLabel(anchor: .top) {
                    if let i = value.as(Double.self), nights.indices.contains(Int(i)) {
                        AxisText(ChartFormat.dayMonth(ChartFormat.date(nights[Int(i)].date)))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: DomestiqueCore.Chart.ticks(0, top, count: 4)) { value in
                AxisGridLine(stroke: ChartStyle.rule).foregroundStyle(.grid)
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        AxisText("\(Int(v))h").frame(width: leadWidth, alignment: .trailing)
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartXSelection(value: nightSelection(count: n, selected: $selected))
        .stateAnimation(value: selected)
        .frame(height: height)
        // Room for the top tick's label, and the last date under the last bar.
        .padding(.top, Space.s2)
        .padding(.trailing, Space.s4)
    }

    // MARK: Accessibility

    private var spoken: String {
        guard nights.indices.contains(current) else { return "" }
        let n = nights[current]
        var s = "\(Format.day(ChartFormat.date(n.date))): \(Format.hm(n.asleepS)) asleep"
        if let need = n.baselineS { s += ", your usual need \(Format.hm(need))" }
        return s
    }

    private var descriptor: ChartDescriptor {
        let names = nights.map { Format.day(ChartFormat.date($0.date)) }
        return ChartDescriptor(
            title: "Hours asleep",
            summary: "Each night's time asleep against your usual need",
            x: .categories(title: "Night", names: names),
            yTitle: "Hours",
            yRange: 0...top,
            yFormat: { Format.hm($0 * 3600) },
            series: [
                .init(name: "Asleep", continuous: false, points: nights.indices.map { (Double($0), names[$0], Double(nights[$0].asleepS) / 3600) }),
                .init(name: "Your usual need", continuous: false, points: nights.indices.compactMap { i in
                    nights[i].baselineS.map { (Double(i), names[i], Double($0) / 3600) }
                }),
            ])
    }
}

#Preview("Sleep nights") {
    @Previewable @State var selected: Int?
    SleepNightsChart(nights: SleepPreview.nights(84), selected: $selected)
        .padding(Space.gutter)
        .background(.bg)
}
