import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// One workout in a list (ActivityRow.svelte): the sport block, the name over
/// its day, time, duration and distance, and the headline figures, TSS with
/// its effort bar first. It carries no link and no rule: the list it sits in
/// decides where a tap goes (a lifting session's summary, else the activity)
/// and draws its own separators.
struct ActivityRowView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var hovering = false

    private let row: ActivityRow
    private let showDay: Bool

    /// - Parameter showDay: false where a heading already names the day.
    init(_ row: ActivityRow, showDay: Bool = true) {
        self.row = row
        self.showDay = showDay
    }

    var body: some View {
        // At the accessibility sizes the figures drop under the name, so the
        // name keeps the row's width.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s2))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Space.s3))
        HStack(alignment: .top, spacing: Space.s3) {
            SportBlock(sport: sport)
            layout {
                main
                if typeSize.isAccessibilitySize {
                    figures
                } else {
                    Spacer(minLength: 0)
                    figures
                }
            }
        }
        .padding(.vertical, Space.s3)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    // MARK: Parts

    private var main: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(row.name)
                .font(.bodyStrong)
                .foregroundStyle(.ink)
                .underline(hovering)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                .truncationMode(.tail)
            Text(meta.joined(separator: " · "))
                .font(.monoSmall)
                .foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            if let note {
                // Plain words, not a tag: it's a fact about the session, not a control.
                Text(note)
                    .font(.label)
                    .foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutPriority(1)
    }

    private var figures: some View {
        HStack(alignment: .top, spacing: Space.s4) {
            if row.tss > 0 {
                // Effort at a glance: full at 150, a hard long ride.
                Figure(value: "\(Int(Format.jsRound(row.tss)))", label: "TSS", effort: (row.tss / 150, SportKind(sport: sport)))
            }
            if let second {
                Figure(value: second.value, label: second.label)
            }
        }
        .fixedSize()
    }

    /// One figure: a numeral over its small label, set to the trailing edge,
    /// with an effort bar as wide as the two when there is one.
    private struct Figure: View {
        let value: String
        let label: String
        var effort: (fraction: Double, kind: SportKind)?

        var body: some View {
            VStack(alignment: .trailing, spacing: 2) {
                Text(value)
                    .font(.figure)
                    .foregroundStyle(.ink)
                Text(label)
                    .font(.label)
                    .textCase(.uppercase)
                    .tracking(0.5)
                    .foregroundStyle(.inkMuted)
            }
            .padding(.bottom, effort == nil ? 0 : 5)
            .overlay(alignment: .bottom) {
                if let effort { EffortBar(effort.fraction, kind: effort.kind) }
            }
        }
    }

    // MARK: Words

    private var sport: String { row.sport.rawValue }
    private var isRide: Bool { row.sport == .ride || row.sport == .virtualRide }

    /// Day, time, duration and distance; each field stays whole when it wraps.
    private var meta: [String] {
        let keep = { (s: String) in s.replacingOccurrences(of: " ", with: "\u{00a0}") }
        var parts: [String] = []
        if showDay { parts.append(Format.relDay(row.startAt)) }
        parts.append(Format.time(row.startAt))
        parts.append(Format.duration(row.movingS > 0 ? row.movingS : row.elapsedS))
        if row.distanceM > 0 && row.sport != .strength { parts.append("\(Format.km(row.distanceM)) km") }
        return parts.map(keep)
    }

    /// "Nothing lifted" or "Ended early · 9 of 12 sets", for a lifting session.
    private var note: String? {
        guard let p = row.progress else { return nil }
        if WorkoutPlan.emptySession(p) { return WorkoutPlan.emptyText(p) }
        if WorkoutPlan.endedEarly(p) { return WorkoutPlan.earlyText(p) }
        return nil
    }

    /// NP on a ride with power, else average heart rate, else Whoop's strain.
    private var second: (value: String, label: String)? {
        if isRide && row.summary.np > 0 { return ("\(row.summary.np)", "NP") }
        if row.summary.avgHR > 0 { return ("\(row.summary.avgHR)", "Avg HR") }
        if let strain = row.strain { return (Format.fixed(strain, 1), "Strain") }
        return nil
    }

    /// The whole row as one sentence for VoiceOver, commas for the dots.
    private var spoken: String {
        var parts = [row.name, SportStyle.label(sport)]
        parts.append(contentsOf: meta.map { $0.replacingOccurrences(of: "\u{00a0}", with: " ") })
        if let note { parts.append(note.replacingOccurrences(of: "\u{00a0}", with: " ").replacingOccurrences(of: " · ", with: ", ")) }
        if row.tss > 0 { parts.append("\(Int(Format.jsRound(row.tss))) TSS") }
        if let second { parts.append(second.label == "Avg HR" ? "average heart rate \(second.value)" : "\(second.label) \(second.value)") }
        return parts.joined(separator: ", ")
    }
}

#if DEBUG
extension ActivityRow {
    /// Sample rows for previews, decoded from the API's own shape.
    static func preview(
        id: String = "a1", sport: String = "ride", name: String = "Morning ride", hoursAgo: Double = 3,
        movingS: Int = 5400, distanceM: Double = 42_200, tss: Double = 96, np: Int = 231, avgHR: Int = 141,
        strain: Double? = nil, progress: String = "null"
    ) -> ActivityRow {
        let start = Int64((Date.now.timeIntervalSince1970 - hoursAgo * 3600) * 1000)
        let json = """
        {"id":"\(id)","sport":"\(sport)","name":"\(name)","start_at":\(start),"elapsed_s":\(movingS + 300),
         "moving_s":\(movingS),"distance_m":\(distanceM),"route":"","strain":\(strain.map { "\($0)" } ?? "null"),
         "ftp":250,"tss":\(tss),"intensity":0.8,"load_method":"power","progress":\(progress),
         "sources":[{"source":"wahoo","has_power":true,"has_hr":true,"has_gps":true}],
         "summary":{"avg_power":0,"np":\(np),"avg_hr":\(avgHR),"max_hr":0,"ascent_m":0,"kj":0}}
        """
        // A preview fixture: a decoding failure here is a bug in the sample.
        return try! JSONDecoder().decode(ActivityRow.self, from: Data(json.utf8))
    }
}

#Preview("Activity rows") {
    List {
        ActivityRowView(.preview())
        ActivityRowView(.preview(id: "a2", sport: "virtual_ride", name: "Zwift: Watopia Flat Route with a long name that runs on", hoursAgo: 28, tss: 160, np: 262))
        ActivityRowView(.preview(id: "a3", sport: "strength", name: "Upper A", hoursAgo: 50, movingS: 3100, distanceM: 0, tss: 41, np: 0, avgHR: 118, progress: #"{"done":9,"short":0,"planned":12}"#))
        ActivityRowView(.preview(id: "a4", sport: "strength", name: "Lower B", hoursAgo: 75, movingS: 300, distanceM: 0, tss: 0, np: 0, avgHR: 0, strain: 4.2, progress: #"{"done":3,"short":3,"planned":12}"#))
        ActivityRowView(.preview(id: "a5", sport: "run", name: "Easy run", hoursAgo: 100, movingS: 2400, distanceM: 6_100, tss: 0, np: 0, avgHR: 0), showDay: false)
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
    .background(.bg)
}
#endif
