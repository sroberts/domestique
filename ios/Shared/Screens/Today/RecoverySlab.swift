import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The call for the day, painted in the recovery colour like a race
/// graphic: the date and score, the verdict beside the score, then the
/// reason. Full width under them on a phone; beside the score where there's
/// room. No score yet: the raised surface and "Not scored yet".
struct TodayCallSlab: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let today: Today
    let wide: Bool

    private var band: RecoveryBand? { today.recovery.map { RecoveryBand(score: $0.score) } }

    var body: some View {
        RecoverySlabShape(band: band) {
            if typeSize.isAccessibilitySize {
                // The score would crowd the verdict off the slab: one column.
                VStack(alignment: .leading, spacing: Space.s2) {
                    kicker
                    score
                    title
                    detail
                }
            } else {
                Grid(alignment: .topLeading, horizontalSpacing: Space.s4, verticalSpacing: Space.s2) {
                    GridRow {
                        VStack(alignment: .leading, spacing: Space.s2) {
                            kicker
                            title
                            if wide { detail }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        score
                            .gridColumnAlignment(.trailing)
                    }
                    if !wide {
                        GridRow {
                            detail.gridCellColumns(2)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var kicker: some View {
        // The slab's own ink, said outright: `.foreground` resolves to the
        // page's ink here, which is bone on the slab in dark mode.
        Text("\(Format.day(Date())) · Recovery")
            .dataLabel(band == nil ? Color.ink : .onColor)
    }

    @ViewBuilder private var score: some View {
        if let r = today.recovery, let band {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("\(r.score)").font(.slabScore)
                Text("%").font(.numeral(40, relativeTo: .title, bold: true))
            }
            .lineLimit(1)
            .fixedSize()
            // Already 96 pt: past the first accessibility size it only crowds the verdict.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Recovery \(r.score)%, \(band.name)")
        } else {
            Text("Not scored yet")
                .font(.smallText)
                .foregroundStyle(.inkMuted)
                .padding(.top, Space.s1)
        }
    }

    private var title: some View {
        Text(today.readiness.title)
            .font(.screenTitle)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var detail: some View {
        Text(today.readiness.detail)
            .font(.bodyText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The body's numbers under the call: HRV, resting heart rate, and the night,
/// which opens Sleep.
struct VitalsRow: View {
    let today: Today
    let openSleep: () -> Void

    var body: some View {
        let items = cells
        if !items.isEmpty || today.sleep != nil {
            FlowLayout(spacing: Space.s6) {
                ForEach(items, id: \.label) { c in
                    cell(c.label, c.value, unit: c.unit)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(c.label)
                        .accessibilityValue("\(c.value) \(c.spokenUnit)")
                }
                if let s = today.sleep {
                    Button(action: openSleep) {
                        HStack(alignment: .lastTextBaseline, spacing: Space.s1) {
                            cell("Sleep", Self.sleepText(s.asleepS), unit: s.performance.map { "\($0)%" })
                            Image(systemName: "chevron.right")
                                .font(.smallStrong)
                                .foregroundStyle(.inkMuted)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Sleep \(Self.sleepText(s.asleepS))\(s.performance.map { ", \($0)% of need" } ?? "")")
                    .accessibilityHint("Opens Sleep.")
                }
            }
            .padding(.vertical, Space.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private struct Cell {
        let label: String
        let value: String
        let unit: String
        let spokenUnit: String
    }

    private var cells: [Cell] {
        guard let r = today.recovery else { return [] }
        return [
            Cell(label: "HRV", value: "\(Int(Format.jsRound(r.hrvMs)))", unit: "ms", spokenUnit: "milliseconds"),
            Cell(label: "Resting", value: "\(r.restingHR)", unit: "bpm", spokenUnit: "beats a minute"),
        ]
    }

    private func cell(_ label: String, _ value: String, unit: String?) -> some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(label).dataLabel()
            HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                Text(value).font(.figure).foregroundStyle(.ink)
                if let unit { Text(unit).font(.label).foregroundStyle(.inkMuted) }
            }
        }
    }

    /// h:mm, rounding to the minute first so 7:59:40 reads 8:00, not 7:60.
    static func sleepText(_ seconds: Int) -> String {
        let mins = Int(Format.jsRound(Double(seconds) / 60))
        return "\(mins / 60):\(mins % 60 < 10 ? "0" : "")\(mins % 60)"
    }
}
