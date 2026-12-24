import Charts
import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// When each night was spent in bed: a bar from bedtime down to waking, so
/// a regular week reads as a level band and a late night sticks out. Times
/// count from noon, so a bar can cross midnight. Port of SleepWindow.svelte.
///
/// `selected` is shared with SleepNightsChart on the Sleep screen: picking a
/// night on one picks it on both. `nil` is last night.
struct SleepWindowChart: View {
    let nights: [SleepNight]
    /// The usual bedtime and waking, "23:10", shaded behind the nights.
    let bed: String
    let wake: String
    @Binding var selected: Int?

    @State private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .caption) private var leadWidth: CGFloat = 36

    private let height: CGFloat = 176

    init(nights: [SleepNight], bed: String, wake: String, selected: Binding<Int?>) {
        self.nights = nights
        self.bed = bed
        self.wake = wake
        self._selected = selected
    }

    /// Minutes after noon: a bedtime before noon is the small hours, and a
    /// waking before 18:00 is the next morning.
    static func fromNoon(_ t: String, wake: Bool) -> Double {
        let parts = t.split(separator: ":").compactMap { Double($0) }
        guard parts.count == 2 else { return 0 }
        let (h, m) = (parts[0], parts[1])
        let min = h * 60 + m
        return h < (wake ? 18 : 12) ? min + 720 : min - 720
    }

    private var rows: [(from: Double, to: Double)] {
        nights.map { (Self.fromNoon($0.bed, wake: false), Self.fromNoon($0.wake, wake: true)) }
    }

    private var current: Int { selected ?? nights.count - 1 }
    private var typical: (from: Double, to: Double)? {
        bed.isEmpty || wake.isEmpty ? nil : (Self.fromNoon(bed, wake: false), Self.fromNoon(wake, wake: true))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            if nights.indices.contains(current) {
                let n = nights[current]
                ChartReadout(when: selected == nil ? "Last night" : Format.day(ChartFormat.date(n.date))) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                        ReadoutFigure(n.bed)
                        Text("to")
                        ReadoutFigure(n.wake)
                    }
                }
            }
            if !nights.isEmpty {
                chart
                    .dynamicTypeSize(...ChartStyle.largestType)
                    .onWidthChange { width = $0 }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Bed and wake times for \(nights.count) nights; usually \(bed) to \(wake)")
                    .accessibilityValue(spoken)
                    .accessibilityChartDescriptor(descriptor)
                    .chartStepping(count: nights.count, selected: $selected)
                if typical != nil {
                    HStack(spacing: Space.s2) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(.bandActive)
                            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
                            .frame(width: 14, height: 10)
                            .accessibilityHidden(true)
                        Text("Shaded: your usual bed to wake, \(bed)–\(wake)")
                            .font(.smallText)
                            .foregroundStyle(.inkMuted)
                    }
                }
            }
        }
    }

    private var chart: some View {
        let rows = rows
        let n = nights.count
        let lo = ((rows.map(\.from).min() ?? 0) - 30) / 60
        let hi = ((rows.map(\.to).max() ?? 0) + 30) / 60
        let (top, bottom) = (lo.rounded(.down) * 60, max(hi.rounded(.up) * 60, lo.rounded(.down) * 60 + 60))
        let step: Double = bottom - top > 600 ? 180 : 120
        let hours = stride(from: (top / step).rounded(.up) * step, through: bottom, by: step).map { $0 }
        let slot = max(1, (width - leadWidth - 32) / CGFloat(max(1, n)))
        let bw = min(14, max(2, slot - 2))
        let every = max(1, Int((Double(n) / 6).rounded(.up)))
        let labelled = (0..<n).filter { (n - 1 - $0) % every == 0 }.map(Double.init)
        // Minutes are negated so bedtime sits above waking, like a clock read down.
        return Chart {
            if let typical {
                RectangleMark(yStart: .value("Bed", -typical.from), yEnd: .value("Wake", -typical.to))
                    .foregroundStyle(.bandActive)
            }
            ForEach(rows.indices, id: \.self) { i in
                BarMark(x: .value("Night", Double(i)), yStart: .value("Bed", -rows[i].from),
                        yEnd: .value("Wake", -max(rows[i].to, rows[i].from + 2)), width: .fixed(bw))
                    .foregroundStyle(.sleepDeep)
                    .clipShape(RoundedRectangle(cornerRadius: min(3, bw / 2)))
                    .opacity(selected != nil && selected != i ? ChartStyle.dimmed : 1)
            }
        }
        .chartXScale(domain: -0.5...(Double(n) - 0.5))
        .chartYScale(domain: -bottom...(-top))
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
            AxisMarks(position: .leading, values: hours.map { -$0 }) { value in
                AxisGridLine(stroke: ChartStyle.rule).foregroundStyle(.grid)
                AxisValueLabel {
                    if let m = value.as(Double.self) {
                        AxisText(Self.clockOf(-m)).frame(width: leadWidth, alignment: .trailing)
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

    /// "23:00" for minutes after noon.
    static func clockOf(_ m: Double) -> String {
        let h = (Int((m / 60).rounded(.down)) + 12) % 24
        return String(format: "%02d:00", (h + 24) % 24)
    }

    // MARK: Accessibility

    private var spoken: String {
        guard nights.indices.contains(current) else { return "" }
        let n = nights[current]
        return "\(Format.day(ChartFormat.date(n.date))): bed \(n.bed), up \(n.wake)"
    }

    private var descriptor: ChartDescriptor {
        let names = nights.map { Format.day(ChartFormat.date($0.date)) }
        let rows = rows
        return ChartDescriptor(
            title: "Bed and wake times",
            summary: "Usually \(bed) to \(wake)",
            x: .categories(title: "Night", names: names),
            yTitle: "Time",
            yRange: (rows.map(\.from).min() ?? 0)...(rows.map(\.to).max() ?? 1440),
            yFormat: { m in
                let total = (Int(m.rounded()) + 720) % 1440
                return String(format: "%02d:%02d", total / 60, total % 60)
            },
            series: [
                .init(name: "Bedtime", continuous: false, points: rows.indices.map { (Double($0), names[$0], rows[$0].from) }),
                .init(name: "Waking", continuous: false, points: rows.indices.map { (Double($0), names[$0], rows[$0].to) }),
            ])
    }
}

/// The night under a finger or pointer, for the two sleep charts. A touch
/// keeps the last night it was on; only a pointer moving away on the Mac
/// lets go, as the PWA does with a mouse.
func nightSelection(count n: Int, selected: Binding<Int?>) -> Binding<Double?> {
    Binding {
        selected.wrappedValue.map(Double.init)
    } set: { x in
        if let x {
            selected.wrappedValue = PlotMath.slot(at: x, count: n)
        } else {
            #if os(macOS)
            selected.wrappedValue = nil
            #endif
        }
    }
}

/// Twelve weeks of nights for previews: a regular week with a late one.
enum SleepPreview {
    static func nights(_ count: Int = 28) -> [SleepNight] {
        let rows = (0..<count).map { i -> String in
            let late = i % 7 == 5
            let bed = late ? "00:40" : ["22:55", "23:10", "23:25", "23:05"][i % 4]
            let wake = late ? "08:10" : ["06:50", "07:05", "06:40", "07:15"][i % 4]
            let asleep = late ? 23_400 : 25_200 + (i % 5) * 900
            return #"{"date":"\#(PreviewData.ymd(daysAgo: count - 1 - i))","asleep_s":\#(asleep),"need_s":29000,"baseline_s":27000,"bed":"\#(bed)","wake":"\#(wake)","efficiency":91}"#
        }
        return PreviewData.decode([SleepNight].self, "[\(rows.joined(separator: ","))]")
    }
}

#Preview("Sleep window") {
    @Previewable @State var selected: Int?
    ScrollView {
        VStack(spacing: Space.s6) {
            SleepWindowChart(nights: SleepPreview.nights(), bed: "23:10", wake: "07:00", selected: $selected)
            SleepNightsChart(nights: SleepPreview.nights(), selected: $selected)
        }
        .padding(Space.gutter)
    }
    .background(.bg)
}
