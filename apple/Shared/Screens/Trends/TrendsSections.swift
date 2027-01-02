import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Everything Trends draws from /v1/trends, in the PWA's order.
struct TrendsSections: View {
    let trends: Trends
    /// A lift's name or group changed: load the lifts again.
    let refresh: @MainActor () async -> Void

    var body: some View {
        TrendsBlock(title: "Weekly load") {
            WeekBars(weeks: TrendsText.recentWeeks(trends.weeks))
                .dynamicTypeSize(...TrendsStyle.chartType)
        }
        if trends.curveAllTime.contains(where: { $0.watts > 0 }) {
            PowerBlock(trends: trends)
        }
        if let d = trends.durability, !d.rides.isEmpty {
            DurabilityBlock(trend: d)
        }
        if let p = trends.plans, p.last12Weeks.planned > 0 {
            PlansBlock(plans: p)
        }
        if trends.ftpHistory.count > 1 {
            FTPBlock(history: Array(trends.ftpHistory.suffix(12)))
        }
        if let mg = trends.muscleGroups, Groups.groupTotals(mg).values.contains(where: { $0 > 0 }) {
            MuscleBlock(trend: mg)
        }
        if !trends.lifts.isEmpty {
            LiftsBlock(lifts: trends.lifts, refresh: refresh)
        }
    }
}

/// The words Trends builds from its numbers, apart so they can be tested.
enum TrendsText {
    /// The weeks to draw: from the first with anything in it, but always
    /// the last eight at least.
    static func recentWeeks(_ weeks: [Week]) -> [Week] {
        let first = weeks.firstIndex { $0.count > 0 } ?? -1
        return Array(weeks[max(0, min(first, weeks.count - 8))...])
    }

    /// "5 s", "20 min", "1 hour": the bests under the power curve.
    static func bestLabel(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) s" }
        if seconds < 3600 { return "\(seconds / 60) min" }
        return "1 hour"
    }

    /// How a lift's best has moved since its first session, said plainly
    /// ("up 4 kg since Tue 3 Oct"). Nothing for a lift done once.
    static func change(_ l: LiftPR, calendar: Calendar = .current) -> String {
        guard let first = l.history.first, l.sessions >= 2 else { return "" }
        let d = Int(Format.jsRound(l.bestE1RM - first.e1rm))
        let since = "since \(Format.day(first.at, calendar: calendar))"
        return d > 0 ? "up \(d) kg \(since)" : "level \(since)"
    }

    /// "Sep", from "2026-09".
    static func month(_ ym: String) -> String {
        ChartFormat.month(ChartFormat.date("\(ym)-15"))
    }

    static func plural(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n) \(n == 1 ? one : many)"
    }
}

// MARK: - Power

private struct PowerBlock: View {
    let trends: Trends
    /// A best's column: wide enough for "1,014 W" at the current size.
    @ScaledMetric(relativeTo: .title2) private var bestWidth: CGFloat = 104

    /// The durations people think in.
    private static let shown: Set<Int> = [5, 60, 300, 1200, 3600]

    /// When every best is recent, two identical lines would be one line and
    /// a legend lie.
    private var same: Bool {
        trends.curve90d.enumerated().allSatisfy { i, c in
            c.watts == (i < trends.curveAllTime.count ? trends.curveAllTime[i].watts : 0)
        }
    }

    private var series: [CurveSeries] {
        let all = trends.curveAllTime.map(\.watts)
        if same {
            return [CurveSeries(label: "All time, same as the last 90 days", values: all, style: .primary)]
        }
        return [
            CurveSeries(label: "Last 90 days", values: trends.curve90d.map(\.watts), style: .primary),
            CurveSeries(label: "All time", values: all, style: .compare),
        ]
    }

    var body: some View {
        let a = trends.athlete
        TrendsBlock(title: "Power curve", aside: "FTP \(a.ftp) W (\(a.ftpSource.rawValue))", asideMono: true) {
            CurveChart(durations: trends.curveAllTime.map(\.duration), series: series)
                .dynamicTypeSize(...TrendsStyle.chartType)
            let bests = trends.curveAllTime.filter { Self.shown.contains($0.duration) && $0.watts > 0 }
            if !bests.isEmpty {
                VStack(alignment: .leading, spacing: Space.s2) {
                    Rule()
                    Text("All-time bests").dataLabel()
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: bestWidth), spacing: Space.s3, alignment: .topLeading)], alignment: .leading, spacing: Space.s3) {
                        ForEach(bests, id: \.duration) { BestCell(point: $0) }
                    }
                }
                .padding(.top, Space.s2)
            }
        }
    }
}

/// One all-time best; opens the ride it came from.
private struct BestCell: View {
    let point: CurvePoint

    var body: some View {
        if let id = point.activityID {
            NavigationLink(value: Route.activity(id: id)) { cell(day: point.at.map { Format.day($0) }) }
                .buttonStyle(.plain)
                .rowHover()
                .accessibilityHint("Opens the ride.")
        } else {
            cell(day: nil)
        }
    }

    private func cell(day: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(TrendsText.bestLabel(point.duration))
                .font(.label)
                .foregroundStyle(.inkMuted)
            HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                Text("\(point.watts)").font(.figure).foregroundStyle(.ink)
                Text("W").font(.label).foregroundStyle(.inkMuted)
            }
            if let day {
                Text(day)
                    .font(.monoSmall)
                    .foregroundStyle(.inkMuted)
                    .underline(color: .lineStrong)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Tap.min, alignment: .topLeading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(TrendsText.bestLabel(point.duration)) best: \(point.watts) watts\(day.map { ", \($0)" } ?? "")")
    }
}

// MARK: - Durability

private struct DurabilityBlock: View {
    let trend: DurabilityTrend

    var body: some View {
        let recent = trend.last4Weeks.rides > 0
        let span = recent ? trend.last4Weeks : trend.weeks5To12
        let when = recent ? "last 4 weeks" : "weeks 5 to 12"
        TrendsBlock(title: "Aerobic durability", aside: "endurance rides, last 12 weeks") {
            HStack(alignment: .center, spacing: Space.s3) {
                TrendsFlow {
                    if let ef = span.ef { TrendsFigure(Format.fixed(ef, 2), "efficiency") }
                    if let drift = span.decouplingPct { TrendsFigure("\(Format.fixed(drift, 1))%", "drift") }
                    Text("\(when), median of \(TrendsText.plural(span.rides, "ride", "rides"))")
                        .font(.smallText)
                        .foregroundStyle(.inkMuted)
                }
                if trend.rides.count > 1 {
                    Sparkline(points: trend.rides.map { (Double($0.at), $0.ef) }, minSpan: 0.1)
                }
            }
            .padding(.vertical, Space.s2)
            .overlay(alignment: .top) { Rule() }
            .overlay(alignment: .bottom) { Rule() }
            .accessibilityElement(children: .combine)
            let compare = DurabilityText.compareLine(trend)
            if !compare.isEmpty { TrendsNote(compare) }
            TrendsNote("Efficiency is normalised power per beat; drift is how far it fell from the first half of a ride to the second. A rising efficiency and a drift under 5% mean the base is building.")
        }
    }
}

// MARK: - Plans

private struct PlansBlock: View {
    let plans: PlanTrend

    var body: some View {
        let recent = plans.last4Weeks.planned > 0
        let span = recent ? plans.last4Weeks : plans.last12Weeks
        let pct = Int(Format.jsRound(Double(span.asPlanned) / Double(span.planned) * 100))
        TrendsBlock(title: "Rides against the plan", aside: recent ? "last 4 weeks" : "last 12 weeks") {
            TrendsFigure("\(pct)%", "as planned")
                .padding(.vertical, Space.s2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rule() }
                .overlay(alignment: .bottom) { Rule() }
            TrendsNote(Rides.spanLine(span))
            if recent && plans.last12Weeks.planned > plans.last4Weeks.planned {
                TrendsNote("Over 12 weeks: \(Rides.spanLine(plans.last12Weeks))")
            }
            TrendsNote("As planned means as long, near enough, and at the planned intensity, read from power or, without it, heart rate.")
        }
    }
}

// MARK: - FTP

/// A bar a month, the latest in ink. At accessibility sizes the bars give
/// way to a list: twelve big numbers don't fit across a phone.
private struct FTPBlock: View {
    let history: [FTPPoint]
    @Environment(\.dynamicTypeSize) private var typeSize

    private var lo: Int { history.map(\.ftp).min() ?? 0 }
    private var hi: Int { max(1, history.map(\.ftp).max() ?? 1) }

    var body: some View {
        TrendsBlock(title: "FTP by month", aside: "95% of best 20 minutes, rolling 120 days") {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(history, id: \.month) { f in
                            HStack(alignment: .firstTextBaseline) {
                                Text(TrendsText.month(f.month)).font(.monoBody).foregroundStyle(.inkMuted)
                                Spacer()
                                Text("\(f.ftp) W").font(.figure).foregroundStyle(.ink)
                            }
                            .padding(.vertical, Space.s2)
                            .overlay(alignment: .bottom) { Rule() }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } else {
                    bars
                }
            }
        }
    }

    private var bars: some View {
        let height: CGFloat = 128
        return HStack(alignment: .bottom, spacing: Space.s2) {
            ForEach(Array(history.enumerated()), id: \.element.month) { i, f in
                let last = i == history.count - 1
                let share = 0.2 + Double(f.ftp - lo) / Double(max(1, hi - lo)) * 0.6
                VStack(spacing: Space.s1) {
                    Spacer(minLength: 0)
                    Text("\(f.ftp)")
                        .font(.numeral(14, relativeTo: .subheadline))
                        .foregroundStyle(.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                        .fill(last ? Color.ink : .inkMuted)
                        .frame(maxWidth: 24)
                        .frame(height: (height - 24) * share)
                    Text(TrendsText.month(f.month))
                        .font(.monoSmall)
                        .foregroundStyle(.inkMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: 48)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(TrendsText.month(f.month)): \(f.ftp) watts")
            }
        }
        .frame(height: height + 20, alignment: .bottom)
        .dynamicTypeSize(...ChartStyle.largestType)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("FTP by month")
    }
}

// MARK: - Muscle groups

private struct MuscleBlock: View {
    let trend: MuscleTrend

    var body: some View {
        let totals = Groups.groupTotals(trend)
        TrendsBlock(title: "Sets by muscle group", aside: "working sets a week, last 12 weeks") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(trend.groups.filter { (totals[$0.key.rawValue] ?? 0) > 0 }, id: \.key) { g in
                    let key = g.key.rawValue
                    TrendRow(
                        name: g.label,
                        spark: trend.weeks.enumerated().map { (Double($0.offset), Double($0.element.sets[key] ?? 0)) },
                        value: Format.numberText(Groups.weeklyAvg(trend, key)),
                        unit: "a week",
                        meta: ["average of the last 4 weeks", "\(totals[key] ?? 0) sets in 12 weeks"],
                        spoken: "\(g.label): \(Format.numberText(Groups.weeklyAvg(trend, key))) sets a week, average of the last 4 weeks; \(totals[key] ?? 0) sets in 12 weeks")
                }
            }
            let key = Groups.keyLine(trend)
            if !key.isEmpty { TrendsNote("\(key) A comparison, not a cause.") }
        }
    }
}

// MARK: - Lifts

private struct LiftsBlock: View {
    let lifts: [LiftPR]
    let refresh: @MainActor () async -> Void

    var body: some View {
        TrendsBlock(title: "Lifts", aside: "estimated one-rep max") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lifts, id: \.exercise) { l in
                    let change = TrendsText.change(l)
                    let best = Format.fixed(l.bestE1RM, 0)
                    let meta = (change.isEmpty ? [] : [change]) + ["best \(l.bestSet), \(Format.day(l.bestAt))", TrendsText.plural(l.sessions, "session", "sessions")]
                    // No PR badge: the change since the first session says it
                    // the way a director would.
                    TrendRow(
                        name: l.exercise,
                        spark: l.history.map { (Double($0.at), $0.e1rm) },
                        value: best,
                        unit: "kg",
                        meta: meta,
                        highlightFirst: !change.isEmpty,
                        spoken: "\(l.exercise): \(best) kilograms estimated one-rep max; " + meta.joined(separator: "; "))
                }
            }
            VStack(spacing: 0) {
                NavigationLink {
                    ExerciseAliasesScreen { Task { await refresh() } }
                } label: {
                    LinkRow(title: "Exercise names", detail: "Names counted as one lift")
                }
                NavigationLink {
                    ExerciseGroupsScreen { Task { await refresh() } }
                } label: {
                    LinkRow(title: "Muscle groups", detail: "Which group each lift counts toward")
                }
            }
            .buttonStyle(.plain)
            .rowHover()
            .padding(.top, Space.s2)
        }
    }
}

/// A way on from a block: its name, what it holds, and a chevron.
private struct LinkRow: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: Space.s3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.bodyStrong).foregroundStyle(.ink)
                Text(detail).font(.smallText).foregroundStyle(.inkMuted)
            }
            Spacer(minLength: Space.s2)
            Image(systemName: "chevron.right")
                .font(.smallStrong)
                .foregroundStyle(.inkMuted)
                .accessibilityHidden(true)
        }
        .padding(.vertical, Space.s2)
        .frame(minHeight: Tap.min)
        .overlay(alignment: .bottom) { Rule() }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// A lift or a group: name, trend and figure on one line, the detail full
/// width under them so nothing wraps into a narrow column. At accessibility
/// sizes the line stacks and the sparkline (decoration) goes.
private struct TrendRow: View {
    let name: String
    let spark: [(Double, Double)]
    let value: String
    let unit: String
    let meta: [String]
    var highlightFirst = false
    let spoken: String

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            if typeSize.isAccessibilitySize {
                Text(name).font(.bodyStrong).foregroundStyle(.ink)
                figure
            } else {
                HStack(spacing: Space.s3) {
                    Text(name)
                        .font(.bodyStrong)
                        .foregroundStyle(.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Sparkline(points: spark)
                    figure
                }
            }
            metaText
                .font(.monoSmall)
                .foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Space.s3)
        .overlay(alignment: .bottom) { Rule() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// The pieces as one wrapping Text, the change (when there is one) in ink.
    private var metaText: Text {
        guard let first = meta.first else { return Text("") }
        let lead = highlightFirst ? Text(first).foregroundStyle(.ink) : Text(first)
        let rest = meta.dropFirst().joined(separator: " · ")
        return rest.isEmpty ? lead : Text("\(lead) · \(rest)")
    }

    private var figure: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
            Text(value).font(.figure).foregroundStyle(.ink)
            Text(unit).font(.label).foregroundStyle(.inkMuted)
        }
    }
}

/// A 72 × 28 line of a short history, decoration beside the number it
/// leads to. `minSpan` is the least range drawn top to bottom, so a lift's
/// kilo or an efficiency's hundredth doesn't fill the height.
struct Sparkline: View {
    let points: [(Double, Double)]
    var minSpan: Double = 1

    var body: some View {
        Canvas { ctx, size in
            guard points.count > 1 else { return }
            let vs = points.map(\.1)
            let lo = vs.min() ?? 0, hi = vs.max() ?? 0
            let span = max(minSpan, hi - lo)
            var path = Path()
            for (i, p) in points.enumerated() {
                let x = Double(i) / Double(points.count - 1) * size.width
                let y = size.height - 2 - (p.1 - lo) / span * (size.height - 4)
                if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.stroke(path, with: .color(.inkMuted), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 72, height: 28)
        .accessibilityHidden(true)
    }
}
