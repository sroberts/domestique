import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Training load on Today: fitness, fatigue and form, this week's days
/// stacked by sport, and the day's steps. Steps are activity, not readiness,
/// so they sit here; the count says how current it is, since it only moves
/// when Whoop syncs.
struct LoadSection: View {
    let today: Today
    let openTrends: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            if let ld = today.load, ld.ctl > 1 {
                SectionHead("Training load") {
                    Button(action: openTrends) {
                        HStack(spacing: Space.s1) {
                            Text("Trends")
                            Image(systemName: "chevron.right").font(.smallStrong)
                        }
                    }
                    .buttonStyle(.quiet)
                }
                figures(ld)
                WeekStrip(week: today.week)
            }
            if let s = today.steps {
                StepsLine(steps: s, date: today.date)
            }
        }
    }

    /// Fitness with its week's ramp, fatigue, and form with its state tag.
    private func figures(_ ld: LoadDay) -> some View {
        let ramp = today.rampCTL
        let tsb = Int(Format.jsRound(ld.tsb))
        let form = Self.formWord(ld.tsb)
        return FlowLayout(spacing: Space.s6) {
            figure("Fitness", "\(Int(Format.jsRound(ld.ctl)))") {
                if ramp != 0 {
                    Text("\(ramp > 0 ? "+" : "")\(Format.numberText(ramp)) in 7 days").font(.label).foregroundStyle(.inkMuted)
                }
            }
            figure("Fatigue", "\(Int(Format.jsRound(ld.atl)))") { EmptyView() }
            figure("Form", "\(tsb > 0 ? "+" : "")\(tsb)") { FormTag(form) }
        }
        .padding(.vertical, Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rule(strong: true) }
    }

    private func figure<Extra: View>(_ label: String, _ value: String, @ViewBuilder extra: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(label).dataLabel()
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                Text(value).font(.figure).foregroundStyle(.ink)
                extra()
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func formWord(_ tsb: Double) -> FormState {
        if tsb > 5 { return .fresh }
        if tsb >= -10 { return .neutral }
        if tsb >= -30 { return .building }
        return .overreaching
    }
}

/// Monday to Sunday, today marked; days still to come drawn empty.
private struct WeekStrip: View {
    let week: [LoadDay]
    private let height: CGFloat = 56
    private static let names = ["M", "T", "W", "T", "F", "S", "S"]

    var body: some View {
        let top = max(30, week.map(\.tss).max() ?? 0)
        let tss = week.reduce(0) { $0 + $1.tss }
        let hours = week.reduce(0) { $0 + $1.hours }
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(alignment: .bottom, spacing: Space.s2) {
                ForEach(0..<7, id: \.self) { i in
                    let d = i < week.count ? week[i] : nil
                    VStack(spacing: Space.s1) {
                        bar(d, top: top)
                        Text(Self.names[i])
                            .font(.monoSmall)
                            .foregroundStyle(i == week.count - 1 ? Color.ink : .inkMuted)
                            .fontWeight(i == week.count - 1 ? .bold : .regular)
                    }
                    .frame(maxWidth: .infinity)
                }
                HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                    Text("Week").dataLabel()
                    Text("\(Int(Format.jsRound(tss)))").font(.figure).foregroundStyle(.ink)
                    Text("TSS · \(Format.fixed(hours, 1)) h").font(.monoSmall).foregroundStyle(.inkMuted)
                }
                .fixedSize()
                .padding(.leading, Space.s2)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("This week so far: \(Int(Format.jsRound(tss))) TSS over \(Format.fixed(hours, 1)) hours")
            if tss > 0 {
                FlowLayout(spacing: Space.s3) {
                    legend("Rides", .sportRide)
                    legend("Strength", .sportStrength)
                    legend("Other", .sportOther)
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func bar(_ d: LoadDay?, top: Double) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if let d {
                ForEach(segments(d), id: \.0) { _, v, color in
                    Rectangle().fill(color).frame(height: max(1, height * v / top))
                }
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(d == nil ? Color.clear : .band, in: .rect(cornerRadius: Radius.s))
        .overlay {
            if d == nil {
                RoundedRectangle(cornerRadius: Radius.s).strokeBorder(.line, lineWidth: RuleWidth.hairline)
            }
        }
        .clipShape(.rect(cornerRadius: Radius.s))
    }

    /// Top to bottom: other, strength, rides at the base.
    private func segments(_ d: LoadDay) -> [(Int, Double, Color)] {
        [(2, d.otherTSS, Color.sportOther), (1, d.strengthTSS, .sportStrength), (0, d.rideTSS, .sportRide)].filter { $0.1 > 0 }
    }

    private func legend(_ label: String, _ color: Color) -> some View {
        HStack(spacing: Space.s1) {
            Rectangle().fill(color).frame(width: 10, height: 10).clipShape(.rect(cornerRadius: 2))
            Text(label).font(.smallText).foregroundStyle(.inkMuted)
        }
    }
}

/// "Steps 8,412 by 14:30": the day's count, and when Whoop last counted.
private struct StepsLine: View {
    let steps: DaySteps
    let date: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text("Steps").dataLabel()
            HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                Text(Format.thousands(Double(steps.steps))).font(.figure).foregroundStyle(.ink)
                if steps.partial == true {
                    Text(steps.asOf.map { "by \(asOfText($0))" } ?? "so far").font(.label).foregroundStyle(.inkMuted)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The time on the day; the weekday too when it was an earlier day, so
    /// an old count doesn't pass for today's.
    private func asOfText(_ ms: Int64) -> String {
        let d = Date(timeIntervalSince1970: Double(ms) / 1000)
        if localDate(d) == date { return Format.time(ms) }
        return "\(d.formatted(.dateTime.weekday(.abbreviated))) \(Format.time(ms))"
    }
}
