import DomestiqueCore
import DomestiqueDesign
import SwiftUI

// The range's sections, under last night: the nights against need, bed and
// wake, the week's debt, and what goes together with sleep.

/// Each night's time asleep against the usual need.
struct SleepNightsSection: View {
    let data: SleepTrends
    @Binding var picked: Int?

    private var note: String {
        var s = "\(Format.hm(data.avgAsleepS)) a night"
        if let b = data.avgBaselineS, b > 0 { s += ", your usual need \(Format.hm(b))" }
        return s
    }

    var body: some View {
        SleepBlock("Asleep against need", note: note) {
            SleepNightsChart(nights: data.nights, selected: $picked)
        }
    }
}

/// When each night was spent in bed, against the usual window.
struct SleepWindowSection: View {
    let data: SleepTrends
    @Binding var picked: Int?

    var body: some View {
        SleepBlock("Bed and wake") {
            SleepStatRow(stats: [
                clock("Usual bedtime", data.bed),
                clock("Usual wake", data.wake),
            ], wideColumns: 2)
            SleepWindowChart(nights: data.nights, bed: data.bed.median, wake: data.wake.median, selected: $picked)
                .padding(.top, Space.s1)
        }
    }

    private func clock(_ label: String, _ c: SleepClock) -> SleepStat {
        let usual = "give or take \(c.spreadMin) min"
        return SleepStat(label: label, value: c.median, unit: nil, usual: usual, spoken: "\(c.median), \(usual)")
    }
}

/// The last seven nights' shortfall against the usual need.
struct SleepDebtSection: View {
    let data: SleepTrends
    /// Last night's usual need, which the sentence quotes.
    let baseline: Int

    var body: some View {
        SleepBlock("Sleep debt", note: "last 7 nights") {
            let debt = data.debt
            if debt.nights == 0 {
                SleepNote("Whoop hasn't scored a sleep need for these nights yet.")
            } else if debt.s > 0 {
                SleepFigure(value: Format.hm(debt.s), unit: "short")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(SleepText.spoken(debt.s)) short")
                let against = baseline > 0 ? "Against your usual need of \(Format.hm(baseline)) a night" : "Against your usual need"
                SleepNote("\(against), over \(SleepText.plural(debt.nights, "night")). A long night pays some back. Tonight's bedtime adds a third of it, at most an hour.")
            } else {
                SleepNote("Nothing owed: the last \(SleepText.plural(debt.nights, "night")) met your usual need.", muted: false)
            }
        }
    }
}

/// Short nights against recovery, heavy days against time asleep: medians,
/// once there are enough nights each way.
struct SleepRecoverySection: View {
    let data: SleepTrends

    var body: some View {
        SleepBlock("Sleep and recovery", note: "last year") {
            VStack(alignment: .leading, spacing: 0) {
                row("Recovery the morning after a night more than an hour short", data.shortNights) {
                    (SleepText.number($0), "%", "\(SleepText.number($0)) percent")
                }
                row("Time asleep after a heavy training day", data.heavyDays) {
                    let s = Int(($0 * 3600).rounded())
                    return (Format.hm(s), nil, SleepText.spoken(s))
                }
            }
            SleepNote("Medians. Short means more than an hour under your usual need; heavy means a day's load at least \(Format.numberText(data.heavyDayLoad))× your fitness. They show what goes together, not what causes what.")
        }
    }

    /// One comparison: its question, then with against without.
    private func row(_ title: String, _ c: SleepCompare, _ value: (Double) -> (String, String?, String)) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text(title)
                .font(.smallText)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            if c.ready {
                let with = value(c.with.median), without = value(c.without.median)
                FlowRow(spacing: Space.s3, lineSpacing: Space.s1) {
                    side(with, nights: SleepText.plural(c.with.nights, "night"))
                    Text("against").font(.smallText).foregroundStyle(.inkMuted)
                    side(without, nights: SleepText.plural(c.without.nights, "other night"))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue("\(with.2) over \(SleepText.plural(c.with.nights, "night")), against \(without.2) over \(SleepText.plural(c.without.nights, "other night"))")
            } else {
                SleepNote("Shows once there are 5 nights each way (\(SleepText.soFar(c))).")
            }
        }
        .padding(.vertical, Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rule() }
    }

    private func side(_ v: (String, String?, String), nights: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s1) { sideParts(v, nights: nights) }
            VStack(alignment: .leading, spacing: 0) { sideParts(v, nights: nights) }
        }
    }

    @ViewBuilder private func sideParts(_ v: (String, String?, String), nights: String) -> some View {
        SleepFigure(value: v.0, unit: v.1)
        Text(nights).font(.monoSmall).foregroundStyle(.inkMuted).fixedSize(horizontal: false, vertical: true)
    }
}

/// The night after a logged evening thing, with and without it.
struct SleepEveningsSection: View {
    let data: SleepTrends

    var body: some View {
        SleepBlock("Evenings", note: "\(SleepText.plural(data.eveningsLogged, "logged evening")), last year") {
            if data.eveningsLogged == 0 {
                SleepNote("Log your evenings on Today, from 18:00. Each thing shows here once it has \(data.minEvening) logged evenings with it and \(data.minEvening) without.")
            } else {
                ForEach(data.evenings.filter(\.ready), id: \.key) { c in
                    EveningTable(compare: c)
                        .padding(.bottom, Space.s2)
                }
                let waiting = data.evenings.filter { !$0.ready }
                if !waiting.isEmpty {
                    let list = waiting.map { "\($0.label.lowercased()) \($0.with.nights) with, \($0.without.nights) without" }
                    SleepNote("Still gathering (\(data.minEvening) logged evenings each way): \(list.joined(separator: "; ")).")
                }
                SleepNote("Only evenings you logged count; one you didn't is unknown, not clear. Late training is filled in from your workouts: one ending within three hours of bed.")
            }
        }
    }
}

/// One evening thing: asleep, efficiency and recovery, with it and without.
private struct EveningTable: View {
    let compare: EveningCompare

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var column: CGFloat = 96

    private struct Line: Identifiable {
        let name: String
        let with: String
        let without: String
        let unit: String?
        var id: String { name }
    }

    private var lines: [Line] {
        let (w, o) = (compare.with, compare.without)
        var out = [Line(name: "Asleep", with: Format.hm(w.asleepH * 3600), without: Format.hm(o.asleepH * 3600), unit: nil)]
        if let a = w.efficiency, let b = o.efficiency {
            out.append(Line(name: "Efficiency", with: SleepText.number(a), without: SleepText.number(b), unit: "%"))
        }
        if let a = w.recovery, let b = o.recovery {
            out.append(Line(name: "Recovery", with: SleepText.number(a), without: SleepText.number(b), unit: "%"))
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text("The night after: \(compare.label.lowercased())")
                .font(.smallStrong)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
            if typeSize.isAccessibilitySize {
                stacked
            } else {
                table
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// At the largest sizes three columns don't fit: each measure is a
    /// heading with its two figures under it.
    private var stacked: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(line.name).font(.smallText).foregroundStyle(.inkMuted)
                    stackedSide("With", compare.with.nights, line.with, line.unit)
                    stackedSide("Without", compare.without.nights, line.without, line.unit)
                }
                .padding(.vertical, Space.s2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rule() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.name)
                .accessibilityValue(spoken(line))
            }
            Rule()
        }
    }

    private func stackedSide(_ title: String, _ nights: Int, _ value: String, _ unit: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(title) · \(nights)").font(.label).foregroundStyle(.inkMuted)
            SleepFigure(value: value, unit: unit, font: .figure)
        }
    }

    private func spoken(_ line: Line) -> String {
        let pct = line.unit == nil ? "" : " percent"
        return "with \(line.with)\(pct), without \(line.without)\(pct)"
    }

    private var table: some View {
        Grid(alignment: .trailing, horizontalSpacing: Space.s3, verticalSpacing: 0) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                header("With", compare.with.nights)
                header("Without", compare.without.nights)
            }
            .accessibilityHidden(true)
            ForEach(lines) { line in
                Rule().gridCellUnsizedAxes(.horizontal)
                GridRow(alignment: .firstTextBaseline) {
                    Text(line.name)
                        .font(.smallText)
                        .foregroundStyle(.inkMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    cell(line.with, line.unit)
                    cell(line.without, line.unit)
                }
                .padding(.vertical, Space.s1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.name)
                .accessibilityValue(spoken(line))
            }
            Rule().gridCellUnsizedAxes(.horizontal)
        }
    }

    private func header(_ title: String, _ nights: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
            Text(title).font(.label).foregroundStyle(.inkMuted)
            Text("\(nights)").font(.monoSmall).foregroundStyle(.inkMuted)
        }
        .frame(minWidth: column, alignment: .trailing)
        .padding(.bottom, Space.s1)
    }

    private func cell(_ value: String, _ unit: String?) -> some View {
        SleepFigure(value: value, unit: unit, font: .figure)
            .frame(minWidth: column, alignment: .trailing)
    }
}
