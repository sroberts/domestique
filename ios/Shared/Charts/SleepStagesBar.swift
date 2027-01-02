import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Last night in stages, as one bar: awake, light, deep, REM, in the order
/// they stack. Each stage is named with its time below, so colour is never
/// the only key; deep and REM say how they compare with the usual once
/// there's a week of nights to say it. Port of SleepStages.svelte.
struct SleepStagesBar: View {
    let night: Sleep
    let norms: SleepNorms

    @State private var width: CGFloat = 0

    init(night: Sleep, norms: SleepNorms) {
        self.night = night
        self.norms = norms
    }

    private struct Stage: Identifiable {
        let label: String
        let seconds: Int
        let norm: Int
        let color: Color
        var id: String { label }
    }

    private var stages: [Stage] {
        let usual = norms.nights >= 7
        return [
            Stage(label: "Awake", seconds: night.awakeS, norm: 0, color: .sleepAwake),
            Stage(label: "Light", seconds: night.lightS, norm: 0, color: .sleepLight),
            Stage(label: "Deep", seconds: night.deepS, norm: usual ? norms.deepS : 0, color: .sleepDeep),
            Stage(label: "REM", seconds: night.remS, norm: usual ? norms.remS : 0, color: .sleepREM),
        ].filter { $0.seconds > 0 }
    }

    var body: some View {
        let stages = stages
        let total = stages.reduce(0) { $0 + $1.seconds }
        if total > 0 {
            VStack(alignment: .leading, spacing: Space.s3) {
                bar(stages, total: total)
                    .frame(height: 20)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Last night in stages: " + stages.map { "\($0.label) \(Format.hm($0.seconds))" }.joined(separator: ", "))
                    .accessibilityChartDescriptor(descriptor(stages))
                let columns = width >= 640 ? 4 : 2
                Grid(alignment: .topLeading, horizontalSpacing: Space.s4, verticalSpacing: Space.s2) {
                    ForEach(Array(stride(from: 0, to: stages.count, by: columns)), id: \.self) { row in
                        GridRow(alignment: .top) {
                            ForEach(stages[row..<min(row + columns, stages.count)]) { key($0) }
                        }
                    }
                }
            }
            .onWidthChange { width = $0 }
        }
    }

    private func bar(_ stages: [Stage], total: Int) -> some View {
        GeometryReader { geo in
            // A surface gap between stages; each keeps at least 3 pt so a
            // short stage is still there to see.
            let gaps = CGFloat(stages.count - 1) * 2
            let room = max(0, geo.size.width - gaps)
            HStack(spacing: 2) {
                ForEach(Array(stages.enumerated()), id: \.element.id) { i, s in
                    let first = i == 0, last = i == stages.count - 1
                    UnevenRoundedRectangle(
                        topLeadingRadius: first ? Radius.s : 2, bottomLeadingRadius: first ? Radius.s : 2,
                        bottomTrailingRadius: last ? Radius.s : 2, topTrailingRadius: last ? Radius.s : 2)
                        .fill(s.color)
                        .frame(width: max(3, room * CGFloat(s.seconds) / CGFloat(total)))
                }
            }
        }
    }

    private func key(_ s: Stage) -> some View {
        Grid(alignment: .leading, horizontalSpacing: Space.s2, verticalSpacing: 0) {
            GridRow {
                RoundedRectangle(cornerRadius: 2).fill(s.color).frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                Text(s.label).font(.smallText).foregroundStyle(.inkMuted)
            }
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Text(Format.hm(s.seconds)).font(.stat).foregroundStyle(.ink)
            }
            if s.norm > 0 {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Text("usual \(Format.hm(s.norm))").font(.monoSmall).foregroundStyle(.inkMuted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func descriptor(_ stages: [Stage]) -> ChartDescriptor {
        let names = stages.map(\.label)
        let most = Double(stages.map(\.seconds).max() ?? 1)
        return ChartDescriptor(
            title: "Last night in stages",
            summary: nil,
            x: .categories(title: "Stage", names: names),
            yTitle: "Time",
            yRange: 0...most,
            yFormat: { Format.hm($0) },
            series: [.init(name: "Time in stage", continuous: false, points: stages.enumerated().map { (Double($0.offset), $0.element.label, Double($0.element.seconds)) })])
    }
}

#Preview("Sleep stages") {
    let night = PreviewData.decode(Sleep.self, """
    {"id":"n1","date":"2026-12-22","start_at":1766440800000,"end_at":1766469600000,"asleep_s":26100,"performance":88,"source":"whoop",
     "nap":false,"in_bed_s":28800,"awake_s":2700,"light_s":12600,"deep_s":6300,"rem_s":7200,"no_data_s":0}
    """)
    let norms = PreviewData.decode(SleepNorms.self, #"{"nights":21,"deep_s":5900,"rem_s":7500}"#)
    SleepStagesBar(night: night, norms: norms)
        .padding(Space.gutter)
        .background(.bg)
}
