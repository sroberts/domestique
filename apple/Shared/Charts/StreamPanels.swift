import Charts
import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Ride streams as stacked small multiples on one shared time axis: one
/// measure per panel (never two y-scales), one cursor across all of them.
/// The cursor is an index into the stream, so a route map can follow it.
/// Port of StreamPanels.svelte.
///
/// A 5-hour ride at 1 Hz is 18,000 samples a channel; each panel draws at
/// most ~1,000 min/max-bucketed points, built off the main actor once per
/// stream, and the readouts read the raw samples.
struct StreamPanels: View {
    let stream: ChartStream
    /// Lower bounds of Z1–Z5; colours the heart-rate line by zone.
    let hrZones: [Int]?
    @Binding var cursor: Int?

    @State private var built: Built?
    @State private var width: CGFloat = 0
    @CappedMetric private var captionHeight: CGFloat = 22

    private let plotHeight: CGFloat = 64

    init(stream: ChartStream, hrZones: [Int]? = nil, cursor: Binding<Int?>) {
        self.stream = stream
        self.hrZones = hrZones
        self._cursor = cursor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let built, built.key == Key(stream: stream, zones: hrZones) {
                ForEach(built.panels) { p in
                    panel(p, built: built, last: p.id == built.panels.last?.id)
                }
                cursorTime(built)
            } else {
                // Holds the space while the panels are built.
                Color.clear.frame(height: CGFloat(Self.channelCount(stream)) * (plotHeight + captionHeight))
            }
        }
        .dynamicTypeSize(...ChartStyle.largestType)
        .onWidthChange { width = $0 }
        .task(id: Key(stream: stream, zones: hrZones)) {
            built = await Self.build(stream, zones: hrZones)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ride streams over time")
        .focusable()
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .onKeyPress(.escape) {
            cursor = nil
            return .handled
        }
    }

    // MARK: A panel

    private func panel(_ p: Panel, built: Built, last: Bool) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(.line).frame(height: RuleWidth.hairline)
            HStack(alignment: .firstTextBaseline) {
                Text(p.label).dataLabel()
                Spacer(minLength: Space.s2)
                readout(p)
            }
            .frame(minHeight: captionHeight)
            chart(p, built: built, last: last)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(p.label)
        .accessibilityValue(spoken(p))
        .accessibilityAdjustableAction { direction in
            _ = step(direction == .increment ? 1 : -1)
        }
        .accessibilityChartDescriptor(descriptor(p))
    }

    @ViewBuilder private func readout(_ p: Panel) -> some View {
        if let v = value(p, at: cursor) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                Text(p.format(v)).font(.mono(14, relativeTo: .subheadline)).foregroundStyle(.ink)
                Text(p.unit)
            }
            .font(.monoSmall)
            .foregroundStyle(.inkMuted)
        } else {
            Text("avg \(p.format(p.avg)) · max \(p.format(p.max)) \(p.unit)")
                .font(.monoSmall)
                .foregroundStyle(.inkMuted)
        }
    }

    private func chart(_ p: Panel, built: Built, last: Bool) -> some View {
        let span = max(1, built.times.last ?? 1)
        return Chart {
            RuleMark(y: .value("Top", p.hi)).foregroundStyle(.grid).lineStyle(ChartStyle.rule)
            RuleMark(y: .value("Bottom", p.lo)).foregroundStyle(.grid).lineStyle(ChartStyle.rule)
            switch p.kind {
            case .area:
                AreaPlot(p.points, x: .value("Time", \.x), y: .value(p.label, \.y), series: .value("Run", \.run))
                    .foregroundStyle(Color.inkMuted.opacity(0.18))
                LinePlot(p.points, x: .value("Time", \.x), y: .value(p.label, \.y), series: .value("Run", \.run))
                    .foregroundStyle(.inkMuted)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            case .zoned:
                LinePlot(p.points, x: .value("Time", \.x), y: .value(p.label, \.y), series: .value("Run", \.run))
                    .foregroundStyle(\.zoneColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            case .power:
                // Power has its own colour wherever it's drawn; it's the
                // ride's hero channel, the area under it the same hue, faintly.
                AreaPlot(p.points, x: .value("Time", \.x), y: .value(p.label, \.y), series: .value("Run", \.run))
                    .foregroundStyle(Color.power.opacity(0.16))
                LinePlot(p.points, x: .value("Time", \.x), y: .value(p.label, \.y), series: .value("Run", \.run))
                    .foregroundStyle(.power)
                    .lineStyle(StrokeStyle(lineWidth: 1.75, lineJoin: .round))
            case .line:
                AreaPlot(p.points, x: .value("Time", \.x), y: .value(p.label, \.y), series: .value("Run", \.run))
                    .foregroundStyle(Color.ink.opacity(0.06))
                LinePlot(p.points, x: .value("Time", \.x), y: .value(p.label, \.y), series: .value("Run", \.run))
                    .foregroundStyle(.ink)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            if let cursor, built.times.indices.contains(cursor) {
                RuleMark(x: .value("Time", built.times[cursor]))
                    .foregroundStyle(.inkMuted)
                    .lineStyle(ChartStyle.rule)
                if let v = value(p, at: cursor) {
                    PointMark(x: .value("Time", built.times[cursor]), y: .value(p.label, v))
                        .symbol {
                            Circle().fill(.ink).frame(width: 8, height: 8)
                                .overlay(Circle().stroke(.bg, lineWidth: 2))
                        }
                }
            }
        }
        .chartXScale(domain: 0...span)
        .chartYScale(domain: p.lo...p.hi)
        .chartYAxis(.hidden)
        .chartXAxis {
            if last {
                let ticks = timeTicks(span).map { $0 * 60 }
                AxisMarks(values: ticks) { value in
                    let edge = value.as(Double.self).map { $0 >= span - 1 } ?? false
                    AxisValueLabel(anchor: value.index == 0 ? .topLeading : edge ? .topTrailing : .top) {
                        if let s = value.as(Double.self) { AxisText(Self.tickLabel(s / 60)) }
                    }
                }
            }
        }
        .chartLegend(.hidden)
        // Areas rise from zero; the plot cuts them at the panel's floor.
        .chartPlotStyle { $0.clipped() }
        .chartXSelection(value: Binding {
            cursor.flatMap { built.times.indices.contains($0) ? built.times[$0] : nil }
        } set: { x in
            cursor = x.map { DomestiqueCore.Chart.nearest(built.times, $0) }
        })
        .frame(height: plotHeight + (last ? 20 : 0))
    }

    @ViewBuilder private func cursorTime(_ built: Built) -> some View {
        if let cursor, built.times.indices.contains(cursor) {
            HStack {
                Spacer()
                Text(cursorText(cursor, built: built))
                    .font(.monoSmall)
                    .foregroundStyle(.ink)
            }
            .accessibilityHidden(true)
        }
    }

    private func cursorText(_ i: Int, built: Built) -> String {
        var s = Format.clock(built.times[i])
        if let d = stream.distance, d.indices.contains(i) {
            s += " · \(String(format: "%.1f", d[i])) km"
        }
        return s
    }

    private func timeTicks(_ span: Double) -> [Double] {
        DomestiqueCore.Chart.ticks(0, span / 60, count: width > 500 ? 8 : 4)
    }

    /// Minutes as the axis prints them: "0", "20", "1:30".
    static func tickLabel(_ m: Double) -> String {
        guard m > 0 else { return "0" }
        let c = Format.clock(m * 60)
        return c.hasSuffix(":00") ? String(c.dropLast(3)) : c
    }

    private func step(_ by: Int) -> KeyPress.Result {
        let n = stream.t.count
        guard n > 0 else { return .ignored }
        let size = max(1, n / 100)
        cursor = min(n - 1, max(0, (cursor ?? (by > 0 ? -size : n)) + by * size))
        return .handled
    }

    /// The raw sample at i, if this channel recorded one there.
    private func value(_ p: Panel, at i: Int?) -> Double? {
        guard let i else { return nil }
        let v: Double? = switch p.key {
        case .power: stream.power.flatMap { $0.indices.contains(i) ? Double($0[i]) : nil }
        case .hr: stream.hr.flatMap { $0.indices.contains(i) ? Double($0[i]) : nil }
        case .cadence: stream.cadence.flatMap { $0.indices.contains(i) ? Double($0[i]) : nil }
        case .speed: stream.speed.flatMap { $0.indices.contains(i) ? $0[i] : nil }
        case .altitude: stream.altitude.flatMap { $0.indices.contains(i) ? $0[i] : nil }
        }
        return v.flatMap { $0 >= 0 ? $0 : nil }
    }

    // MARK: Accessibility

    private func spoken(_ p: Panel) -> String {
        if let cursor, let v = value(p, at: cursor), stream.t.indices.contains(cursor) {
            let at = Format.clock(Double(stream.t[cursor] - (stream.t.first ?? 0)))
            return "\(p.format(v)) \(p.unit) at \(at)"
        }
        return "average \(p.format(p.avg)), maximum \(p.format(p.max)) \(p.unit)"
    }

    private func descriptor(_ p: Panel) -> ChartDescriptor {
        let span = max(1, Double((stream.t.last ?? 1) - (stream.t.first ?? 0)))
        let format = p.format
        let unit = p.unit
        return ChartDescriptor(
            title: p.label,
            summary: "Average \(p.format(p.avg)), maximum \(p.format(p.max)) \(p.unit)",
            x: .numeric(title: "Time", range: 0...span, format: { Format.clock($0) }),
            yTitle: "\(p.label), \(p.unit)",
            yRange: p.lo...p.hi,
            yFormat: { "\(format($0)) \(unit)" },
            series: [.init(name: p.label, continuous: true, points: p.points.map { ($0.x, nil, $0.y) })])
    }

    // MARK: Building

    enum Channel: String, Sendable {
        case power, hr, cadence, speed, altitude
    }

    struct Panel: Identifiable, Sendable {
        enum Kind: Sendable { case power, zoned, line, area }

        let key: Channel
        let label: String
        let unit: String
        let kind: Kind
        let decimals: Int
        let points: [PlotPoint]
        let lo: Double
        let hi: Double
        let avg: Double
        let max: Double
        var id: Channel { key }

        func format(_ v: Double) -> String {
            decimals == 0 ? "\(Int(v.rounded()))" : String(format: "%.\(decimals)f", v)
        }
    }

    /// What the panels are built from, compared cheaply on every render.
    struct Key: Equatable, Sendable {
        let count: Int
        let first: Int?
        let last: Int?
        let channels: [Int]
        let zones: [Int]?

        init(stream: ChartStream, zones: [Int]?) {
            count = stream.t.count
            first = stream.t.first
            last = stream.t.last
            channels = [stream.power?.count ?? -1, stream.hr?.count ?? -1, stream.cadence?.count ?? -1,
                        stream.speed?.count ?? -1, stream.altitude?.count ?? -1]
            self.zones = zones
        }
    }

    struct Built: Sendable {
        let key: Key
        /// Seconds from the first sample, one per sample.
        let times: [Double]
        let panels: [Panel]
    }

    private static func channelCount(_ s: ChartStream) -> Int {
        [s.power?.contains { $0 > 0 }, s.hr?.contains { $0 > 0 }, s.cadence?.contains { $0 > 0 },
         s.speed?.contains { $0 > 0 }, s.altitude?.contains { $0 != 0 }].filter { $0 == true }.count
    }

    static func build(_ stream: ChartStream, zones: [Int]?) async -> Built {
        await Task.detached(priority: .userInitiated) { makePanels(stream, zones: zones) }.value
    }

    /// The panels for a stream: only channels that recorded something, each
    /// with its own scale. Synchronous, for tests and the detached build.
    nonisolated static func makePanels(_ stream: ChartStream, zones: [Int]?) -> Built {
        let t0 = Double(stream.t.first ?? 0)
        let times = stream.t.map { Double($0) - t0 }
        var panels: [Panel] = []
        func add(_ key: Channel, _ label: String, _ unit: String, _ kind: Panel.Kind, _ decimals: Int, _ values: [Double]) {
            let valid = values.filter { $0 >= 0 }
            var lo = 0.0
            var hi = DomestiqueCore.Chart.niceMax(Swift.max(valid.max() ?? 1, 1))
            if key == .hr || key == .altitude {
                let mn = valid.min() ?? 0
                lo = Swift.max(0, (mn / 10).rounded(.down) * 10 - (key == .hr ? 10 : 0))
                hi = Swift.max(lo + 10, ((valid.max() ?? 0) / 10).rounded(.up) * 10)
            }
            var points = Downsample.minMax(xs: times, ys: values)
            if kind == .zoned, let zones { points = Downsample.zoned(points, floors: zones) }
            let avg = valid.isEmpty ? 0 : valid.reduce(0, +) / Double(valid.count)
            panels.append(Panel(key: key, label: label, unit: unit, kind: kind, decimals: decimals, points: points,
                                lo: lo, hi: hi, avg: avg, max: valid.max() ?? 0))
        }
        if let v = stream.power, v.contains(where: { $0 > 0 }) {
            add(.power, "Power", "W", .power, 0, v.map(Double.init))
        }
        if let v = stream.hr, v.contains(where: { $0 > 0 }) {
            add(.hr, "Heart rate", "bpm", zones == nil ? .line : .zoned, 0, v.map(Double.init))
        }
        if let v = stream.cadence, v.contains(where: { $0 > 0 }) {
            add(.cadence, "Cadence", "rpm", .line, 0, v.map(Double.init))
        }
        if let v = stream.speed, v.contains(where: { $0 > 0 }) {
            add(.speed, "Speed", "km/h", .line, 1, v)
        }
        if let v = stream.altitude, v.contains(where: { $0 != 0 }) {
            add(.altitude, "Elevation", "m", .area, 0, v)
        }
        return Built(key: Key(stream: stream, zones: zones), times: times, panels: panels)
    }
}

/// A ride stream for previews and the performance check: `seconds` at 1 Hz.
enum StreamPreview {
    static func stream(seconds n: Int) -> ChartStream {
        let t = (0..<n).map { 1_767_000_000 + $0 }
        func wave(_ i: Int, _ base: Double, _ amp: Double, _ period: Double) -> Double {
            base + amp * sin(Double(i) / period) + amp * 0.3 * sin(Double(i) / (period / 7))
        }
        let power = (0..<n).map { i in i % 1800 < 20 ? 900 : Int(max(0, wave(i, 210, 60, 240))) }
        let hr = (0..<n).map { i in Int(wave(i, 140, 18, 600)) }
        let cadence = (0..<n).map { i in (i / 600) % 7 == 3 ? 0 : Int(wave(i, 88, 6, 90)) }
        let speed = (0..<n).map { i in wave(i, 31, 6, 300) }
        let altitude = (0..<n).map { i in wave(i, 220, 120, 1500) }
        let distance = speed.reduce(into: [Double]()) { acc, v in acc.append((acc.last ?? 0) + v / 3600) }
        func list<T>(_ a: [T]) -> String { "[" + a.map { "\($0)" }.joined(separator: ",") + "]" }
        return PreviewData.decode(ChartStream.self, """
        {"t":\(list(t)),"power":\(list(power)),"hr":\(list(hr)),"cadence":\(list(cadence)),\
        "speed":\(list(speed)),"altitude":\(list(altitude)),"distance":\(list(distance))}
        """)
    }
}

#Preview("Streams, 5 h") {
    @Previewable @State var cursor: Int?
    let stream = StreamPreview.stream(seconds: 18_000)
    ScrollView {
        StreamPanels(stream: stream, hrZones: [110, 130, 145, 160, 172], cursor: $cursor)
            .padding(Space.gutter)
    }
    .background(.bg)
}
