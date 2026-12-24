import Accessibility
import Charts
import DomestiqueDesign
import Foundation
import SwiftUI

// What every chart shares: the scale maths from web/src/lib/chart.ts, the
// format.ts helpers the charts print with, min/max downsampling for long
// streams, DESIGN.md's axis style, and an audio-graph descriptor.
//
// `PlotMath` stands in for DomestiqueCore's Logic/Chart.swift port of
// chart.ts until it lands; swap the call sites then.

// MARK: - Scale maths (chart.ts)

enum PlotMath {
    /// Round tick values spanning lo...hi, about `count` of them.
    static func ticks(_ lo: Double, _ hi: Double, count: Int = 4) -> [Double] {
        guard hi > lo else { return [lo] }
        let raw = (hi - lo) / Double(count)
        let mag = pow(10, floor(log10(raw)))
        let step = [1, 2, 2.5, 5, 10].map { $0 * mag }.first { $0 >= raw } ?? raw
        var out: [Double] = []
        var v = (lo / step).rounded(.up) * step
        while v <= hi + 1e-9 {
            out.append((v * 1000).rounded() / 1000)
            v += step
        }
        return out
    }

    /// The tick at or just above v, so a scale ends on a round number.
    static func niceMax(_ v: Double) -> Double {
        guard v > 0 else { return 1 }
        let t = ticks(0, v, count: 4)
        let last = t.last ?? v
        if last >= v { return last }
        let step = t.count > 1 ? t[1] - t[0] : v
        return last + step
    }

    /// Index of the value in sorted `xs` nearest x.
    static func nearest(_ xs: [Double], _ x: Double) -> Int {
        guard !xs.isEmpty else { return 0 }
        var lo = 0
        var hi = xs.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) >> 1
            if xs[mid] < x { lo = mid } else { hi = mid }
        }
        return abs(xs[lo] - x) <= abs(xs[hi] - x) ? lo : hi
    }

    /// The bar slot under x, clamped to the ends, so a finger dragged past
    /// either end keeps the first or last.
    static func slot(at x: Double, count n: Int) -> Int {
        guard n > 0 else { return 0 }
        return min(n - 1, max(0, Int(x.rounded())))
    }
}

// MARK: - Formats

/// Chart-only formats; the rest come from DomestiqueCore's `Format`.
enum ChartFormat {
    private static let gb = Locale(identifier: "en_GB")

    /// "3 Nov", under a bar.
    static func dayMonth(_ date: Date) -> String {
        date.formatted(Date.VerbatimFormatStyle(
            format: "\(day: .defaultDigits) \(month: .abbreviated)",
            locale: gb, timeZone: .current, calendar: .current))
    }

    /// "Nov", at the first of a month.
    static func month(_ date: Date) -> String {
        date.formatted(Date.VerbatimFormatStyle(format: "\(month: .abbreviated)", locale: gb, timeZone: .current, calendar: .current))
    }

    /// Midday on a "YYYY-MM-DD", local, as the PWA reads its dates.
    static func date(_ ymd: String) -> Date {
        let parts = ymd.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return .distantPast }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .distantPast
    }

    /// "+5", "0", "-12": form always carries its sign.
    static func signed(_ v: Double) -> String {
        let r = Int(v.rounded())
        return r > 0 ? "+\(r)" : "\(r)"
    }

    /// A duration as VoiceOver should say it: "1 hour, 2 minutes".
    static func spoken(_ seconds: Double) -> String {
        Duration.seconds(max(0, seconds.rounded(.down)))
            .formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }
}

// MARK: - Downsampling

/// One drawn point of a long stream: a real sample's time and value, the
/// unbroken run it belongs to, and its heart-rate zone where that matters.
struct PlotPoint: Sendable, Hashable {
    var x: Double
    var y: Double
    /// Runs break at gaps in the recording and, for heart rate, at zone changes.
    var run: Int
    /// 1–5, or 0 when the line isn't coloured by zone.
    var zone: Int = 0
}

enum Downsample {
    /// The most points one panel draws: past this a noisy channel paints a
    /// solid band and the chart gets slow to lay out.
    static let target = 1000

    /// Min/max bucketing: each bucket keeps its lowest and highest sample in
    /// time order, so peaks survive (a 1,200 W sprint stays a spike) where a
    /// mean would flatten them. Negative values are gaps and break the run.
    static func minMax(xs: [Double], ys: [Double], target: Int = Downsample.target) -> [PlotPoint] {
        let n = min(xs.count, ys.count)
        guard n > 0 else { return [] }
        var out: [PlotPoint] = []
        out.reserveCapacity(min(n, target + 2))
        var run = 0
        var broken = false
        func emit(_ i: Int) {
            if broken, !out.isEmpty { run += 1 }
            broken = false
            out.append(PlotPoint(x: xs[i], y: ys[i], run: run))
        }
        if n <= target {
            for i in 0..<n {
                if ys[i] >= 0 { emit(i) } else { broken = true }
            }
            return out
        }
        let size = Int((Double(n) / Double(max(1, target / 2))).rounded(.up))
        var start = 0
        while start < n {
            let end = min(n, start + size)
            var lo = -1, hi = -1
            for i in start..<end where ys[i] >= 0 {
                if lo < 0 || ys[i] < ys[lo] { lo = i }
                if hi < 0 || ys[i] > ys[hi] { hi = i }
            }
            if lo < 0 {
                broken = true
            } else if lo == hi {
                emit(lo)
            } else {
                emit(min(lo, hi))
                emit(max(lo, hi))
            }
            start = end
        }
        return out
    }

    /// Splits points into runs of one zone so colour follows effort. Each
    /// new run starts on the last point of the one before, keeping the line whole.
    static func zoned(_ points: [PlotPoint], floors: [Int], floorZone: Int = 1) -> [PlotPoint] {
        guard !points.isEmpty else { return [] }
        func zone(_ v: Double) -> Int {
            for i in stride(from: min(4, floors.count - 1), through: 0, by: -1) where v >= Double(floors[i]) {
                return i + 1
            }
            return floorZone
        }
        var out: [PlotPoint] = []
        out.reserveCapacity(points.count + 32)
        var run = 0
        var last: (gap: Int, zone: Int)?
        for p in points {
            let z = zone(p.y)
            if let last {
                if last.gap != p.run {
                    run += 1
                } else if last.zone != z {
                    // The old run reaches this point in its own colour.
                    out.append(PlotPoint(x: p.x, y: p.y, run: run, zone: last.zone))
                    run += 1
                }
            }
            out.append(PlotPoint(x: p.x, y: p.y, run: run, zone: z))
            last = (p.run, z)
        }
        return out
    }
}

extension PlotPoint {
    /// The zone's colour, for a vectorized plot's per-run style.
    var zoneColor: Color { Color.zone(max(1, zone)) }
}

// MARK: - Style

/// DESIGN.md for charts: 1 px rules in the grid colour, mono 11–12 pt axis
/// labels in dust, plots flat on the page.
enum ChartStyle {
    static let rule = StrokeStyle(lineWidth: 1)
    static let guide = StrokeStyle(lineWidth: 1, dash: [2, 4])
    /// Axis labels scale with Dynamic Type, but not past the point where a
    /// chart's labels collide with each other.
    static let largestType = DynamicTypeSize.accessibility2
    /// Others fade to this when one bar or night is picked.
    static let dimmed = 0.45
}

/// An axis or tick label: mono, dust.
struct AxisText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.monoSmall)
            .foregroundStyle(.inkMuted)
            .lineLimit(1)
            .fixedSize()
    }
}

/// A legend mark: a short line (solid or dashed), a square, a dot or a tick.
struct ChartSwatch: View {
    enum Mark {
        case line(Color, dashed: Bool = false)
        case square(Color)
        case dot(Color)
        case tick(Color)
    }

    let mark: Mark

    init(_ mark: Mark) {
        self.mark = mark
    }

    var body: some View {
        Group {
            switch mark {
            case let .line(color, dashed):
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 1))
                    p.addLine(to: CGPoint(x: 20, y: 1))
                }
                .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dashed ? [4, 3] : []))
                .frame(width: 20, height: 2)
            case let .square(color):
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            case let .dot(color):
                Circle().fill(color).frame(width: 8, height: 8)
            case let .tick(color):
                Rectangle().fill(color).frame(width: 14, height: 2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A legend key: its mark and its name, so colour is never the only key.
struct ChartKey: View {
    let mark: ChartSwatch.Mark
    let label: String

    init(_ label: String, _ mark: ChartSwatch.Mark) {
        self.label = label
        self.mark = mark
    }

    var body: some View {
        HStack(spacing: Space.s2) {
            ChartSwatch(mark)
            Text(label).font(.smallText).foregroundStyle(.ink)
        }
    }
}

/// The readout line above a chart: a mono "when" and then the figures,
/// wrapping onto a second line at large type rather than truncating.
struct ChartReadout<Content: View>: View {
    let when: String
    @ViewBuilder let content: Content

    var body: some View {
        FlowRow(spacing: Space.s4, lineSpacing: Space.s1) {
            Text(when)
                .font(.monoSmall)
                .foregroundStyle(.inkMuted)
            content
        }
        .font(.smallText)
        .foregroundStyle(.ink)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A figure in a readout: the number in Barlow, at the lead size.
struct ReadoutFigure: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text).font(.numeral(18, relativeTo: .title3)).foregroundStyle(.ink)
    }
}

/// Lays its children out left to right, wrapping like words.
struct FlowRow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * lineSpacing
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for (i, size) in zip(row.items, row.sizes) {
                let d = subviews[i].dimensions(in: .unspecified)
                // Baselines line up across a row, as text would.
                let top = y + (row.baseline - d[VerticalAlignment.firstTextBaseline])
                subviews[i].place(at: CGPoint(x: x, y: top), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var items: [Int] = []
        var sizes: [CGSize] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
        var baseline: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            let d = view.dimensions(in: .unspecified)
            let fits = row.items.isEmpty || row.width + spacing + size.width <= width
            if !fits {
                rows.append(row)
                row = Row()
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            let base = d[VerticalAlignment.firstTextBaseline]
            let below = size.height - base
            let oldBelow = row.height - row.baseline
            row.baseline = max(row.baseline, base)
            row.height = row.baseline + max(below, oldBelow)
            row.items.append(i)
            row.sizes.append(size)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: - Accessibility

/// An audio graph for VoiceOver's chart rotor: a titled x axis (numbers or
/// categories), a y axis, and one or more series.
struct ChartDescriptor: AXChartDescriptorRepresentable {
    enum XAxis {
        case numeric(title: String, range: ClosedRange<Double>, format: @Sendable (Double) -> String)
        case categories(title: String, names: [String])
    }

    struct Series {
        var name: String
        var continuous: Bool
        /// x as a number for a numeric axis; `category` for a categorical one.
        var points: [(x: Double, category: String?, y: Double)]
    }

    var title: String
    var summary: String?
    var x: XAxis
    var yTitle: String
    var yRange: ClosedRange<Double>
    var yFormat: @Sendable (Double) -> String
    var series: [Series]

    func makeChartDescriptor() -> AXChartDescriptor {
        let xAxis: any AXDataAxisDescriptor
        switch x {
        case let .numeric(title, range, format):
            xAxis = AXNumericDataAxisDescriptor(title: title, range: range, gridlinePositions: [], valueDescriptionProvider: format)
        case let .categories(title, names):
            xAxis = AXCategoricalDataAxisDescriptor(title: title, categoryOrder: names)
        }
        let yAxis = AXNumericDataAxisDescriptor(title: yTitle, range: yRange, gridlinePositions: [], valueDescriptionProvider: yFormat)
        let all = series.map { s in
            AXDataSeriesDescriptor(name: s.name, isContinuous: s.continuous, dataPoints: s.points.map { p in
                if let c = p.category { AXDataPoint(x: c, y: p.y) } else { AXDataPoint(x: p.x, y: p.y) }
            })
        }
        return AXChartDescriptor(title: title, summary: summary, xAxis: xAxis, yAxis: yAxis, additionalAxes: [], series: all)
    }

    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {}
}

// MARK: - Stepping

/// Steps a chart's pick one bar or day at a time, with the arrow keys on a
/// keyboard and VoiceOver's swipe up and down. `nil` is the latest; Home
/// goes to the first, End or Escape back to the latest. The PWA's
/// SleepWindow and SleepNights keyboard handling, for every chart.
private struct ChartStepping: ViewModifier {
    let count: Int
    @Binding var selected: Int?

    func body(content: Content) -> some View {
        content
            .focusable()
            .onKeyPress(.leftArrow) { step(-1) }
            .onKeyPress(.rightArrow) { step(1) }
            .onKeyPress(.home) {
                guard count > 0 else { return .ignored }
                selected = 0
                return .handled
            }
            .onKeyPress(keys: [.end, .escape]) { _ in
                selected = nil
                return .handled
            }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: _ = step(1)
                case .decrement: _ = step(-1)
                @unknown default: break
                }
            }
    }

    private func step(_ by: Int) -> KeyPress.Result {
        guard count > 0 else { return .ignored }
        let cur = selected ?? count - 1
        selected = min(count - 1, max(0, cur + by))
        return .handled
    }
}

extension View {
    func chartStepping(count: Int, selected: Binding<Int?>) -> some View {
        modifier(ChartStepping(count: count, selected: selected))
    }
}

// MARK: - Width

extension View {
    /// Reports this view's width, for charts whose marks size to the plot.
    func onWidthChange(_ action: @escaping (CGFloat) -> Void) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.size.width } action: { action($0) }
    }
}

// MARK: - Preview data

enum PreviewData {
    /// Decodes JSON the way the API client does, for previews.
    static func decode<T: Decodable>(_ type: T.Type = T.self, _ json: String) -> T {
        do {
            return try JSONDecoder().decode(T.self, from: Data(json.utf8))
        } catch {
            fatalError("Preview JSON doesn't decode as \(T.self): \(error)")
        }
    }

    /// A date string `n` days before today, "YYYY-MM-DD".
    static func ymd(daysAgo n: Int) -> String {
        let d = Calendar.current.date(byAdding: .day, value: -n, to: .now) ?? .now
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }
}
