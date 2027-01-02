import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Last night: time asleep against the usual need, why Whoop asked for more,
/// the stages, the vitals, and any nap.
struct SleepLastNight: View {
    let last: Sleep
    let data: SleepTrends

    private var baseline: Int { last.need?.baselineS ?? 0 }

    /// Whoop's whole figure for the night.
    private var need: Int {
        guard let n = last.need else { return 0 }
        return n.baselineS + n.debtS + n.strainS + n.napS
    }

    /// Why tonight's need differs from usual: only the parts worth a mention
    /// (5 min or more). The screen measures against the usual need; Whoop's
    /// whole figure, with its allowances, is a note.
    private var needWhy: String? {
        guard let n = last.need else { return nil }
        var extra: [String] = []
        if n.debtS >= 300 { extra.append("\(Format.hm(n.debtS)) for recent short nights") }
        if n.strainS >= 300 { extra.append("\(Format.hm(n.strainS)) for training") }
        if n.napS <= -300 { extra.append("less \(Format.hm(-n.napS)) for a nap") }
        guard !extra.isEmpty else { return nil }
        return "Whoop put last night's need at \(Format.hm(need)), adding \(extra.joined(separator: " and "))."
    }

    private var meta: String {
        var parts = ["Night to \(SleepText.day(last.date))", "\(Format.time(last.startAt))–\(Format.time(last.endAt))"]
        if let p = last.performance { parts.append("Whoop sleep performance \(p)%") }
        return parts.joined(separator: " · ")
    }

    private var stats: [SleepStat] {
        var out: [SleepStat] = []
        let norms = data.norms
        if let e = last.efficiency {
            let usual = norms.efficiency.map { "usual \($0)%" }
            out.append(SleepStat(label: "Efficiency", value: "\(e)", unit: "%", usual: usual,
                                 spoken: "\(e) percent" + (usual.map { ", \($0)" } ?? "")))
        }
        if let r = last.respiratoryRate {
            let usual = norms.respiratoryRate.map { "usual \(Format.fixed($0, 1))" }
            out.append(SleepStat(label: "Breathing", value: Format.fixed(r, 1), unit: "/min", usual: usual,
                                 spoken: "\(Format.fixed(r, 1)) breaths a minute" + (usual.map { ", \($0)" } ?? "")))
        }
        if let d = last.disturbances {
            out.append(SleepStat(label: "Disturbances", value: "\(d)", unit: nil, usual: nil, spoken: "\(d)"))
        }
        if let c = last.cycles {
            out.append(SleepStat(label: "Cycles", value: "\(c)", unit: nil, usual: nil, spoken: "\(c)"))
        }
        return out
    }

    /// How the bedtime card's estimate has fared against what Whoop scored.
    private var estimate: String? {
        let e = data.estimates
        guard e.nights >= 3 else { return nil }
        let off = abs(e.offS) < 300 ? "within five minutes of" : "\(Format.hm(abs(e.offS))) \(e.offS > 0 ? "under" : "over")"
        return "The bedtime's estimate of need has run \(off) what Whoop scored, over \(SleepText.plural(e.nights, "night"))."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(meta)
                .font(.monoSmall)
                .foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            headline
                .padding(.top, Space.s4)
            if let needWhy {
                SleepNote(needWhy)
                    .padding(.top, Space.s2)
            }
            SleepStagesBar(night: last, norms: data.norms)
                .padding(.top, Space.s4)
            if !stats.isEmpty {
                SleepStatRow(stats: stats)
                    .padding(.top, Space.s4)
            }
            if let estimate {
                SleepNote(estimate)
                    .padding(.top, Space.s3)
            }
            ForEach(data.lastNaps) { nap in
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    Text("Nap").dataLabel()
                    Text("\(Format.time(nap.startAt))–\(Format.time(nap.endAt)) · \(Format.hm(nap.asleepS)) asleep")
                        .font(.smallText)
                        .foregroundStyle(.ink)
                }
                .padding(.top, Space.s3)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The big number, with the usual need beside it, or under it when the
    /// type is too large for one line.
    private var headline: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) { headlineParts }
            VStack(alignment: .leading, spacing: Space.s1) { headlineParts }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last night")
        .accessibilityValue(baseline > 0
            ? "\(SleepText.spoken(last.asleepS)) asleep, of \(SleepText.spoken(baseline)), your usual need"
            : "\(SleepText.spoken(last.asleepS)) asleep")
    }

    @ViewBuilder private var headlineParts: some View {
        SleepFigure(value: Format.hm(last.asleepS), unit: "asleep", font: .target)
        if baseline > 0 {
            SleepFigure(value: "of \(Format.hm(baseline))", unit: "your usual need", font: .stat, ink: .inkMuted)
        }
    }
}
