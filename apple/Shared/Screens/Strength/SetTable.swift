import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The Summary's sets, with each one's heart rate (Summary.svelte's sets
/// table). Straight sets group by lift; a circuit groups by round, as it was
/// done. A row picks its set on the trace too; the picked set can be edited
/// in place, saved on the device and queued like the live session's sets.
struct SetTable: View {
    let summary: Summary
    @Binding var selected: String?
    /// Corrections are allowed: there's a summary to correct.
    let canEdit: Bool
    let onStep: (_ setID: String, _ weight: Bool, _ dir: Int) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editing: String?
    @ScaledMetric(relativeTo: .subheadline) private var setWidth: CGFloat = 28
    @ScaledMetric(relativeTo: .subheadline) private var peakWidth: CGFloat = 72
    @ScaledMetric(relativeTo: .subheadline) private var recoveryWidth: CGFloat = 76
    @ScaledMetric(relativeTo: .subheadline) private var restWidth: CGFloat = 52

    private var stats: [String: SetStat] {
        Dictionary(summary.setStats.map { ($0.setID, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private var places: [String: CircuitPlace] { WorkoutPlan.roundsOf(summary.session.plan, summary.sets).places }

    /// Rest only shows when some set has one (a single set, or a circuit, may not).
    private var hasRest: Bool { summary.setStats.contains { $0.restS > 0 } }

    /// The table's columns don't fit the largest text: each set stacks.
    private var stacked: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        let stats = stats
        let places = places
        VStack(alignment: .leading, spacing: 0) {
            Text("Sets")
                .font(.lead)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Space.s3)
            if !stacked { header }
            ForEach(Array(Self.groups(summary.sets, places: places).enumerated()), id: \.offset) { _, g in
                Text(g.name)
                    .font(.smallStrong)
                    .foregroundStyle(.ink)
                    .padding(.top, Space.s3)
                    .padding(.bottom, Space.s1)
                    .accessibilityAddTraits(.isHeader)
                Rule()
                    .padding(.bottom, Space.s1)
                ForEach(g.sets) { s in
                    row(s, stat: stats[s.id], place: places[s.id])
                    if canEdit, s.id == selected { editor(s, place: places[s.id]) }
                }
            }
            if summary.hrStatus == .ready {
                Text("Recovery is the heart rate drop from the set's peak to 60 s after it, or to the next set if that started sooner.")
                    .font(.label)
                    .foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.s4)
            }
        }
        .frame(maxWidth: PageWidth.list, alignment: .leading)
        .onChange(of: selected) { _, now in
            if editing != now { editing = nil }
        }
    }

    // MARK: Rows

    private var header: some View {
        VStack(spacing: Space.s1) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                Text("Set").dataLabel().frame(width: setWidth, alignment: .leading)
                Text("Done").dataLabel().frame(maxWidth: .infinity, alignment: .leading)
                Text("Peak").dataLabel().frame(width: peakWidth, alignment: .trailing)
                Text("Recovery").dataLabel().lineLimit(1).frame(width: recoveryWidth, alignment: .trailing)
                if hasRest { Text("Rest").dataLabel().frame(width: restWidth, alignment: .trailing) }
            }
            Rule(strong: true)
        }
        .accessibilityHidden(true)
    }

    private func row(_ s: SetRecord, stat: SetStat?, place: CircuitPlace?) -> some View {
        let isSelected = s.id == selected
        return Button {
            selected = s.id
        } label: {
            Group {
                if stacked {
                    VStack(alignment: .leading, spacing: Space.s1) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                            Text(place?.pos ?? "\(s.setIndex + 1)").font(.monoBody).foregroundStyle(.inkMuted)
                            done(s, place: place)
                        }
                        FlowLayout(spacing: Space.s3) {
                            labelled("Peak", peak(stat))
                            labelled("Recovery", recovery(stat))
                            if hasRest { labelled("Rest", rest(stat)) }
                        }
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                        Text(place?.pos ?? "\(s.setIndex + 1)")
                            .font(.monoBody)
                            .foregroundStyle(.ink)
                            .frame(width: setWidth, alignment: .leading)
                        done(s, place: place)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        peak(stat).frame(width: peakWidth, alignment: .trailing)
                        recovery(stat).frame(width: recoveryWidth, alignment: .trailing)
                        if hasRest { rest(stat).frame(width: restWidth, alignment: .trailing) }
                    }
                }
            }
            .padding(.vertical, Space.s2)
            .padding(.horizontal, Space.s2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.bandActive : .clear, in: .rect(cornerRadius: Radius.s))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -Space.s2)
        #if os(iOS)
        .hoverEffect(.highlight)
        #endif
        .contextMenu {
            if canEdit {
                Button("Edit", systemImage: "pencil") {
                    selected = s.id
                    editing = s.id
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(s, stat: stat, place: place))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Shows this set on the heart rate trace.")
        .accessibilityActions {
            if canEdit {
                Button("Edit") {
                    selected = s.id
                    editing = s.id
                }
            }
        }
    }

    private func labelled(_ label: String, _ value: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
            Text(label).dataLabel()
            value
        }
    }

    /// "5 × 80 kg", the target when it differs, the effort, "quick", and in
    /// a circuit the lift's name.
    private func done(_ s: SetRecord, place: CircuitPlace?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FlowLayout(spacing: Space.s1) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(s.reps) × \(Format.weight(s.weightKg))").font(Self.rowNumeral).foregroundStyle(.ink)
                    if s.weightKg != 0 { Text("kg").font(.smallText).foregroundStyle(.inkMuted) }
                }
                if s.reps != s.targetReps || s.weightKg != s.targetWeightKg {
                    Text("/" + (s.weightKg == s.targetWeightKg ? "\(s.targetReps)" : "\(s.targetReps)×\(Format.weight(s.targetWeightKg))"))
                        .font(.monoSmall)
                        .foregroundStyle(.inkMuted)
                }
                if let effort = summary.efforts?[s.id] {
                    Text(effort.level.rawValue).font(.monoSmall).foregroundStyle(.inkMuted)
                }
                if !WorkoutPlan.isReal(s) {
                    Text("quick").font(.monoSmall).foregroundStyle(.inkMuted)
                }
            }
            if place != nil {
                Text(s.exerciseName)
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
                    .lineLimit(stacked ? nil : 1)
            }
        }
    }

    private func peak(_ stat: SetStat?) -> some View {
        Group {
            if let stat, stat.hasHR {
                HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                    Text("\(stat.peakBPM)").font(Self.rowNumeral).foregroundStyle(.ink)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.zone(max(1, stat.zone)))
                        .frame(width: 10, height: 10)
                    Text("Z\(stat.zone)").font(.label).foregroundStyle(.inkMuted)
                }
            } else {
                dash
            }
        }
    }

    private func recovery(_ stat: SetStat?) -> some View {
        Group {
            if let stat, stat.hasHR {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(Self.dropText(stat.recoveryDrop)).font(Self.rowNumeral).foregroundStyle(.ink)
                    Text("bpm").font(.smallText).foregroundStyle(.inkMuted)
                }
            } else {
                dash
            }
        }
    }

    private func rest(_ stat: SetStat?) -> some View {
        Text(stat.map { $0.restS > 0 ? Format.clock($0.restS) : "–" } ?? "–")
            .font(.monoBody)
            .foregroundStyle(stat?.restS ?? 0 > 0 ? Color.ink : .lineStrong)
    }

    private var dash: some View {
        Text("–").font(Self.rowNumeral).foregroundStyle(.lineStrong)
    }

    // MARK: Editing

    @ViewBuilder
    private func editor(_ s: SetRecord, place: CircuitPlace?) -> some View {
        if editing == s.id {
            VStack(alignment: .leading, spacing: Space.s2) {
                let steppers = Group {
                    ValueStepper("Reps", value: "\(s.reps)", canDecrease: s.reps > 0, canIncrease: s.reps < 100) {
                        onStep(s.id, false, $0)
                    }
                    ValueStepper("Weight", value: Format.weight(s.weightKg), unit: s.weightKg == 0 ? nil : "kg",
                                 canDecrease: s.weightKg > 0, canIncrease: s.weightKg < 1000) {
                        onStep(s.id, true, $0)
                    }
                }
                if stacked {
                    VStack(spacing: Space.s2) { steppers }
                } else {
                    HStack(spacing: Space.s2) { steppers }
                }
                Button("Done editing") { editing = nil }
                    .buttonStyle(.standard)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, Space.s2)
            .padding(.bottom, Space.s3)
        } else {
            HStack {
                Spacer(minLength: 0)
                Button(place.map { "Edit \(s.exerciseName), round \($0.round)" } ?? "Edit set \(s.setIndex + 1)") {
                    editing = s.id
                }
                .buttonStyle(.quiet)
                .font(.smallText)
            }
        }
    }

    // MARK: Words

    /// 20 pt numerals: a row's figures.
    static let rowNumeral = Font.numeral(20, relativeTo: .body)

    /// Heart rate change after a set: a fall reads −12, a rise +2 (still
    /// climbing when the next set began).
    static func dropText(_ d: Int) -> String {
        d > 0 ? "−\(d)" : d < 0 ? "+\(-d)" : "0"
    }

    private func spoken(_ s: SetRecord, stat: SetStat?, place: CircuitPlace?) -> String {
        var parts = [place.map { "Round \($0.round), \($0.pos), \(s.exerciseName)" } ?? "Set \(s.setIndex + 1)", Format.setText(s.reps, s.weightKg)]
        if s.reps != s.targetReps || s.weightKg != s.targetWeightKg {
            parts.append("target \(Format.setText(s.targetReps, s.targetWeightKg))")
        }
        if let effort = summary.efforts?[s.id] { parts.append("looked \(effort.level.rawValue)") }
        if !WorkoutPlan.isReal(s) { parts.append("quick") }
        if let stat, stat.hasHR {
            parts.append("peak \(stat.peakBPM) bpm, zone \(stat.zone)")
            parts.append(stat.recoveryDrop >= 0 ? "recovered \(stat.recoveryDrop) bpm" : "still rising \(-stat.recoveryDrop) bpm")
        }
        if let stat, stat.restS > 0 { parts.append("rest \(Format.clock(stat.restS))") }
        return parts.joined(separator: ", ")
    }

    struct SetGroup: Hashable {
        var name: String
        var sets: [SetRecord]
    }

    /// Runs of sets under one heading: a lift, or a circuit's round.
    static func groups(_ sets: [SetRecord], places: [String: CircuitPlace]) -> [SetGroup] {
        var out: [SetGroup] = []
        for s in sets {
            let name = places[s.id].map { p in
                "Circuit \(p.letter) · Round \(p.round)\(p.amrap ? "" : " of \(p.rounds)")"
            } ?? s.exerciseName
            if out.last?.name != name { out.append(SetGroup(name: name, sets: [])) }
            out[out.count - 1].sets.append(s)
        }
        return out
    }
}

#Preview("Set table") {
    @Previewable @State var selected: String? = "s4"
    ScrollView {
        SetTable(summary: HrTracePreview.summary(), selected: $selected, canEdit: true) { _, _, _ in }
            .padding(Space.gutter)
    }
    .background(.bg)
}
