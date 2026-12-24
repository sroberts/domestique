import Charts
import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The Session Summary trace: heart rate over time with every set shaded as
/// a band, like a stage profile with its climbs marked. Lifts are labelled
/// along the foot like towns on the route. A circuit's rounds sit behind
/// their sets as wider, fainter bands, so a round reads as one climb with
/// its sets marked inside it. Port of HrTrace.svelte.
struct HrTrace: View {
    let summary: Summary
    let selected: String?
    let onSelect: (String) -> Void
    /// Opens Settings at heart rate for lifting, from the "no heart rate" note.
    let onSetUpHR: (() -> Void)?

    @State private var width: CGFloat = 0
    @State private var trace: [PlotPoint] = []
    /// Character width of a lift label, to fit names to the room they have.
    @ScaledMetric(relativeTo: .caption) private var charWidth: CGFloat = 6.6
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 16

    init(summary: Summary, selected: String?, onSelect: @escaping (String) -> Void, onSetUpHR: (() -> Void)? = nil) {
        self.summary = summary
        self.selected = selected
        self.onSelect = onSelect
        self.onSetUpHR = onSetUpHR
    }

    // Room around the plot: set numbers above, zone names right, lifts below.
    private let padTop: CGFloat = 22
    private let padRight: CGFloat = 28
    private var padBottom: CGFloat { 14 + rowHeight * 2 }
    /// Set numbers closer than this give way, so none overlap.
    private let labelGap: CGFloat = 18

    private var height: CGFloat { (width >= 640 ? 280 : 220) - 46 + padBottom }
    private var plotW: CGFloat { max(1, width - padRight) }
    private var plotH: CGFloat { height - padTop - padBottom }

    private var sets: [SetRecord] { summary.sets }
    private var start: Double { Double(summary.session.startedAt) }
    private var end: Double { Double(summary.session.finishedAt ?? sets.last?.endedAt ?? summary.session.startedAt) }
    private var t0: Double { start - 60_000 }
    private var t1: Double { max(end + 60_000, t0 + 1) }
    /// The five zone floors, with a fallback so a malformed answer still draws.
    private var zones: [Int] { summary.zones.count >= 5 ? summary.zones : [100, 120, 140, 160, 180] }

    private var bounds: (lo: Double, hi: Double) {
        let visible = summary.hr.filter { Double($0.t) >= t0 && Double($0.t) <= t1 }.map(\.bpm)
        let lo = (Double(min(visible.min() ?? zones[0], zones[0]) - 6) / 10).rounded(.down) * 10
        let hi = Double(max((visible.max() ?? zones[3]) + 8, zones[3] + 6))
        return (lo, max(hi, lo + 10))
    }

    private func x(_ t: Double) -> CGFloat { CGFloat((t - t0) / (t1 - t0)) * plotW }

    var body: some View {
        let circ = WorkoutPlan.roundsOf(summary.session.plan, sets)
        let (lo, hi) = bounds
        ZStack(alignment: .topLeading) {
            if width > 0 {
                plot(circ: circ, lo: lo, hi: hi)
                    .frame(width: plotW, height: plotH)
                    .offset(y: padTop)
                labels(circ: circ, lo: lo, hi: hi)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if summary.hrStatus != .ready {
                note
                    .frame(width: max(0, width), height: max(0, height - padBottom))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height)
        .onWidthChange { width = $0 }
        .dynamicTypeSize(...ChartStyle.largestType)
        .task(id: TraceKey(summary: summary)) {
            trace = await Self.build(summary.hr, t0: t0, t1: t1, floors: zones)
        }
        .accessibilityElement(children: summary.hrStatus == .none && onSetUpHR != nil ? .contain : .ignore)
        .accessibilityLabel(label(circ))
        .accessibilityValue(selectedText)
        .accessibilityChartDescriptor(descriptor(lo: lo, hi: hi))
        .chartStepping(count: sets.count, selected: Binding {
            selected.flatMap { id in sets.firstIndex { $0.id == id } }
        } set: { i in
            if let i, sets.indices.contains(i) { onSelect(sets[i].id) }
        })
    }

    // MARK: The plot

    private func plot(circ: (places: [String: CircuitPlace], rounds: [Round]), lo: Double, hi: Double) -> some View {
        let minW = 2 * (t1 - t0) / Double(plotW)
        let guides = zoneLines(lo: lo, hi: hi)
        return Chart {
            ForEach(guides, id: \.zone) { z in
                RuleMark(y: .value("Zone", z.bpm))
                    .foregroundStyle(.line)
                    .lineStyle(ChartStyle.guide)
            }
            ForEach(circ.rounds, id: \.self) { r in
                RectangleMark(xStart: .value("From", Double(r.from)), xEnd: .value("To", max(Double(r.to), Double(r.from) + minW)),
                              yStart: .value("Low", lo), yEnd: .value("High", hi))
                    .foregroundStyle(.roundBand)
            }
            ForEach(sets) { s in
                RectangleMark(xStart: .value("From", Double(s.startedAt)), xEnd: .value("To", max(Double(s.endedAt), Double(s.startedAt) + minW)),
                              yStart: .value("Low", lo), yEnd: .value("High", hi))
                    .foregroundStyle(s.id == selected ? Color.setBandActive : .setBand)
            }
            LinePlot(trace, x: .value("Time", \.x), y: .value("Heart rate", \.y), series: .value("Run", \.run))
                .foregroundStyle(\.zoneColor)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .chartXScale(domain: t0...t1)
        .chartYScale(domain: lo...hi)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartXSelection(value: Binding<Double?> { nil } set: { t in
            if let t { pick(t) }
        })
        .stateAnimation(value: selected)
    }

    private func zoneLines(lo: Double, hi: Double) -> [(zone: Int, bpm: Double)] {
        zones.prefix(5).enumerated()
            .map { (zone: $0.offset + 1, bpm: Double($0.element)) }
            .filter { $0.bpm > lo + 4 && $0.bpm < hi - 2 }
    }

    /// A set owns its band plus the rest after it.
    private func pick(_ t: Double) {
        var best: String?
        for (i, s) in sets.enumerated() {
            let until = i + 1 < sets.count ? Double(sets[i + 1].startedAt) : t1
            if t >= Double(s.startedAt) - 20_000, t < until - 20_000 { best = s.id }
        }
        if best == nil { best = sets.first?.id }
        if let best, best != selected { onSelect(best) }
    }

    // MARK: Labels

    /// Everything outside the plot, and the caps along its top edge: zone
    /// names, round and set numbers, the foot with its lift names.
    private func labels(circ: (places: [String: CircuitPlace], rounds: [Round]), lo: Double, hi: Double) -> some View {
        let y = { (bpm: Double) in padTop + CGFloat(1 - (bpm - lo) / (hi - lo)) * plotH }
        let guides = zoneLines(lo: lo, hi: hi)
        let selRound = circ.rounds.first { r in selected.map { r.ids.contains($0) } ?? false }
        let setNumbers = setLabels(circ)
        let lifts = liftLabels(circ)
        let foot = padTop + plotH
        return Canvas { ctx, _ in
            for z in guides {
                ctx.draw(Text("Z\(z.zone)").font(.monoSmall).foregroundStyle(.inkMuted),
                         at: CGPoint(x: plotW + 6, y: y(z.bpm)), anchor: .leading)
            }
            for (i, r) in circ.rounds.enumerated() {
                let rx = x(Double(r.from)), rw = max(2, x(Double(r.to)) - rx)
                let active = r == selRound
                ctx.fill(Path(CGRect(x: rx, y: padTop - 1, width: rw, height: 1)), with: .color(active ? .inkMuted : .lineStrong))
                let prev = i > 0 ? circ.rounds[i - 1] : nil
                let room = prev.map { rx + rw / 2 - (x(Double($0.from)) + x(Double($0.to))) / 2 >= 24 } ?? true
                if room || active {
                    ctx.draw(number("R\(r.round)", active: active), at: CGPoint(x: rx + rw / 2, y: padTop - 8), anchor: .bottom)
                }
            }
            if let s = sets.first(where: { $0.id == selected }) {
                let bx = x(Double(s.startedAt)), bw = max(2, x(Double(s.endedAt)) - bx)
                ctx.fill(Path(CGRect(x: bx, y: padTop - 3, width: bw, height: 3)), with: .color(.ink))
            }
            for l in setNumbers {
                ctx.draw(number("\(l.n)", active: l.id == selected), at: CGPoint(x: l.cx, y: padTop - 8), anchor: .bottom)
            }
            ctx.fill(Path(CGRect(x: 0, y: foot, width: plotW, height: 1)), with: .color(.lineStrong))
            for l in lifts {
                ctx.fill(Path(CGRect(x: l.left, y: foot, width: 1, height: 6)), with: .color(.lineStrong))
                if !l.label.isEmpty {
                    ctx.draw(Text(l.label).font(.label).foregroundStyle(.inkMuted),
                             at: CGPoint(x: l.left + 3, y: foot + 8 + CGFloat(l.row) * rowHeight), anchor: .topLeading)
                }
            }
        }
        .frame(width: width, height: height)
    }

    private func number(_ s: String, active: Bool) -> Text {
        Text(s).font(.monoSmall).foregroundStyle(active ? Color.ink : .inkMuted)
    }

    /// Set numbers over the bands, thinned so none overlap: each sits at its
    /// band's centre at least `labelGap` from the last one drawn, and the
    /// selected set's always shows, its close neighbours making way.
    private func setLabels(_ circ: (places: [String: CircuitPlace], rounds: [Round])) -> [(id: String, n: Int, cx: CGFloat)] {
        let all = sets.filter { circ.places[$0.id] == nil }.map { s in
            (id: s.id, n: s.setIndex + 1, cx: x(Double(s.startedAt)) + max(2, x(Double(s.endedAt)) - x(Double(s.startedAt))) / 2)
        }
        let sel = all.first { $0.id == selected }
        var out: [(id: String, n: Int, cx: CGFloat)] = []
        var last = -CGFloat.infinity
        for l in all {
            let isSel = l.id == sel?.id
            if !isSel, l.cx - last < labelGap || (sel.map { abs(l.cx - $0.cx) < labelGap } ?? false) { continue }
            out.append(l)
            last = l.cx
        }
        return out
    }

    /// Lift names along the foot, on two rows so a short lift doesn't cut off
    /// its neighbour's name. A name shortens only at the chart's edge; where
    /// both rows are taken it's left to the table below.
    private func liftLabels(_ circ: (places: [String: CircuitPlace], rounds: [Round])) -> [(left: CGFloat, label: String, row: Int)] {
        var groups: [(name: String, from: Double)] = []
        for s in sets {
            // A circuit is one stretch of the route, however many lifts it rotates.
            let name = circ.places[s.id].map { "Circuit \($0.letter)" } ?? s.exerciseName
            if groups.last?.name != name { groups.append((name, Double(s.startedAt))) }
        }
        var free: [CGFloat] = [-.infinity, -.infinity]
        return groups.map { g in
            let left = x(g.from)
            guard let row = free.firstIndex(where: { $0 <= left }) else {
                return (left, "", 0) // both rows busy here: tick only
            }
            let room = plotW + padRight - left
            let maxChars = Int(((room - 10) / charWidth).rounded(.down))
            let label: String
            if g.name.count <= maxChars {
                label = g.name
            } else if maxChars >= 4 {
                label = g.name.prefix(maxChars - 1).trimmingCharacters(in: .whitespaces) + "…"
            } else {
                label = ""
            }
            if !label.isEmpty { free[row] = left + CGFloat(label.count) * charWidth + 10 }
            return (left, label, row)
        }
    }

    // MARK: No heart rate

    @ViewBuilder private var note: some View {
        let pending = summary.hrStatus == .pending
        VStack(spacing: Space.s1) {
            Text(pending ? "Heart rate arrives when your watch syncs." : "No heart rate for this session.")
                .font(.bodyStrong)
            if pending {
                Text("This page checks every 10 seconds.").font(.smallText).foregroundStyle(.inkMuted)
            } else if let onSetUpHR {
                Button("Set up heart rate for lifting", action: onSetUpHR)
                    .buttonStyle(.plain)
                    .font(.smallText)
                    .underline()
                    .foregroundStyle(.inkMuted)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.ink)
        .padding(.vertical, Space.s3)
        .padding(.horizontal, Space.s4)
        .background(.bg, in: .rect(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.line, lineWidth: RuleWidth.hairline))
        .padding(Space.s4)
    }

    // MARK: Trace

    /// What the trace depends on, so it's rebuilt only when that changes.
    private struct TraceKey: Equatable {
        let count: Int
        let first: Int64?
        let last: Int64?
        let start: Int64
        let end: Int64?
        let zones: [Int]

        init(summary: Summary) {
            count = summary.hr.count
            first = summary.hr.first?.t
            last = summary.hr.last?.t
            start = summary.session.startedAt
            end = summary.session.finishedAt
            zones = summary.zones
        }
    }

    /// Downsampled and split into runs of one zone, off the main actor, so
    /// colour follows effort and a long session stays light to draw.
    private static func build(_ hr: [HRSample], t0: Double, t1: Double, floors: [Int]) async -> [PlotPoint] {
        await Task.detached(priority: .userInitiated) {
            let visible = hr.filter { Double($0.t) >= t0 && Double($0.t) <= t1 }
            let points = Downsample.minMax(xs: visible.map { Double($0.t) }, ys: visible.map { Double($0.bpm) })
            return Downsample.zoned(points, floors: floors, floorZone: 0)
        }.value
    }

    // MARK: Accessibility

    private func label(_ circ: (places: [String: CircuitPlace], rounds: [Round])) -> String {
        var bands = "\(sets.count) sets shown as shaded bands"
        if !circ.rounds.isEmpty {
            bands += ", with \(circ.rounds.count) circuit \(circ.rounds.count == 1 ? "round" : "rounds") shaded behind them"
        }
        switch summary.hrStatus {
        case .ready: return "Heart rate across the session, peaking at \(summary.peakBPM) bpm. \(bands). The table below lists each set."
        case .pending: return "\(bands). Heart rate not available yet."
        default: return "\(bands). No heart rate was recorded."
        }
    }

    private var selectedText: String {
        guard let i = sets.firstIndex(where: { $0.id == selected }) else { return "" }
        let s = sets[i]
        var text = "Set \(i + 1) of \(sets.count), \(s.exerciseName)"
        if let stat = summary.setStats.first(where: { $0.setID == s.id }), stat.hasHR {
            text += ", peak \(stat.peakBPM) bpm"
        }
        return text
    }

    private func descriptor(lo: Double, hi: Double) -> ChartDescriptor {
        let start = start
        return ChartDescriptor(
            title: "Heart rate across the session",
            summary: summary.hrStatus == .ready ? "Peaking at \(summary.peakBPM) bpm" : nil,
            x: .numeric(title: "Time", range: 0...max(1, (t1 - start) / 1000), format: { Format.clock($0) }),
            yTitle: "Heart rate",
            yRange: lo...hi,
            yFormat: { "\(Int($0.rounded())) bpm" },
            series: [.init(name: "Heart rate", continuous: true, points: trace.map { (($0.x - start) / 1000, nil, $0.y) })])
    }
}

/// A strength session for previews: three lifts, eight sets, a trace.
enum HrTracePreview {
    static func summary() -> Summary {
        let start: Int64 = 1_767_000_000_000
        var sets: [String] = []
        var t = start + 120_000
        let lifts = ["Back squat", "Back squat", "Back squat", "Bench press", "Bench press", "Bench press", "Row", "Row"]
        for (i, name) in lifts.enumerated() {
            let idx = i < 3 ? 0 : i < 6 ? 1 : 2
            let set = i < 3 ? i : i < 6 ? i - 3 : i - 6
            sets.append(#"{"id":"s\#(i)","session_id":"p","exercise_index":\#(idx),"exercise_name":"\#(name)","set_index":\#(set),"target_reps":5,"target_weight_kg":80,"reps":5,"weight_kg":80,"started_at":\#(t),"ended_at":\#(t + 45_000),"updated_at":\#(t)}"#)
            t += 45_000 + 150_000
        }
        let end = t
        let hr = stride(from: start, to: end + 60_000, by: 5_000).map { ms -> String in
            let s = Double(ms - start) / 1000
            let bpm = 105 + 40 * max(0, sin(s / 31)) + 10 * sin(s / 7)
            return #"{"t":\#(ms),"bpm":\#(Int(bpm))}"#
        }
        let json = #"""
        {"session":{"id":"p","template_id":"t","name":"Lower A","plan":[{"name":"Back squat","sets":[],"rest_seconds":150},{"name":"Bench press","sets":[],"rest_seconds":150},{"name":"Row","sets":[],"rest_seconds":90}],"started_at":\#(start),"finished_at":\#(end),"updated_at":\#(end),"clock_offset_ms":0},
         "sets":[\#(sets.joined(separator: ","))],"hr":[\#(hr.joined(separator: ","))],"hr_status":"ready","max_hr":190,"zones":[100,120,135,150,165],
         "duration_s":1800,"volume_kg":3200,"total_reps":40,"peak_bpm":152,"avg_bpm":120,"zone_seconds":[60,300,600,500,200,0],"set_stats":[],
         "progress":{"done":8,"short":0,"planned":8}}
        """#
        return PreviewData.decode(Summary.self, json)
    }
}

#Preview("HR trace") {
    @Previewable @State var selected: String? = "s4"
    let summary = HrTracePreview.summary()
    ScrollView {
        VStack(alignment: .leading, spacing: Space.s6) {
            HrTrace(summary: summary, selected: selected) { selected = $0 }
            ZoneBarView(seconds: summary.zoneSeconds.map(Double.init))
        }
        .padding(Space.gutter)
    }
    .background(.bg)
}
