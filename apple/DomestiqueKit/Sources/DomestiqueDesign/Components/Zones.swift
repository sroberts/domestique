import DomestiqueCore
import SwiftUI

/// One zone in a time-in-zones list.
public struct ZoneRow: Identifiable, Sendable {
    /// "Z3", always shown: a bar is never without its label.
    public let label: String
    /// The zone's threshold, "150+" or "200 W".
    public let hint: String?
    public let seconds: Double
    public let color: Color

    public init(_ label: String, hint: String? = nil, seconds: Double, color: Color) {
        self.label = label
        self.hint = hint
        self.seconds = seconds
        self.color = color
    }

    public var id: String { label }
}

/// Time in zones as labelled horizontal bars: label and threshold, a bar in
/// the zone's colour, the time in mono, and the share. Port of ZoneRows.svelte.
/// At accessibility sizes each zone stacks its name, its time and its bar,
/// so the row fits a phone instead of pushing the bar off it.
public struct ZoneRowsView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var labelWidth: CGFloat = 120
    @ScaledMetric(relativeTo: .caption) private var timeWidth: CGFloat = 60
    @ScaledMetric(relativeTo: .caption) private var pctWidth: CGFloat = 40
    private let rows: [ZoneRow]

    public init(_ rows: [ZoneRow]) {
        self.rows = rows
    }

    public var body: some View {
        let longest = max(1, rows.map(\.seconds).max() ?? 0)
        let total = rows.reduce(0) { $0 + $1.seconds }
        VStack(spacing: typeSize.isAccessibilitySize ? Space.s3 : Space.s2) {
            ForEach(rows) { row in
                let pct = total > 0 ? Int((row.seconds / total * 100).rounded()) : 0
                Group {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: Space.s1) {
                            label(row, wraps: true)
                            HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                                time(row)
                                share(pct)
                            }
                            bar(row, longest: longest)
                        }
                    } else {
                        HStack(spacing: Space.s2) {
                            label(row).frame(width: labelWidth, alignment: .leading)
                            bar(row, longest: longest)
                            time(row).frame(width: timeWidth, alignment: .trailing)
                            share(pct).frame(width: pctWidth, alignment: .trailing)
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([row.label, row.hint].compactMap { $0 }.joined(separator: " "))
                .accessibilityValue("\(ZoneFormat.spoken(row.seconds)), \(pct)%")
            }
        }
        .foregroundStyle(.ink)
    }

    private func label(_ row: ZoneRow, wraps: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(row.label).font(.smallStrong)
            if let hint = row.hint {
                Text(hint).font(.smallText).foregroundStyle(.inkMuted)
            }
        }
        .lineLimit(wraps ? nil : 1)
    }

    private func bar(_ row: ZoneRow, longest: Double) -> some View {
        GeometryReader { geo in
            if row.seconds > 0 {
                UnevenRoundedRectangle(bottomTrailingRadius: Radius.s, topTrailingRadius: Radius.s)
                    .fill(row.color)
                    .frame(width: max(2, geo.size.width * row.seconds / longest))
            }
        }
        .frame(height: 10)
    }

    private func time(_ row: ZoneRow) -> some View {
        Text(Format.clock(row.seconds))
            .font(.monoSmall)
            .foregroundStyle(row.seconds == 0 ? Color.inkMuted : .ink)
            .lineLimit(1)
    }

    private func share(_ pct: Int) -> some View {
        Text("\(pct)%")
            .font(.monoSmall)
            .foregroundStyle(.inkMuted)
            .lineLimit(1)
    }
}

/// Time in zones as one split bar with a legend under it. Index 0 is time
/// below zone 1, drawn as an outline: time under the zones, not in one.
/// Port of ZoneBar.svelte.
public struct ZoneBarView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let seconds: [Double]

    public init(seconds: [Double]) {
        self.seconds = seconds
    }

    private struct Part: Identifiable {
        let zone: Int
        let seconds: Double
        let share: Double
        var id: Int { zone }
    }

    public var body: some View {
        let total = seconds.reduce(0, +)
        let parts = seconds.enumerated()
            .map { Part(zone: $0.offset, seconds: $0.element, share: total > 0 ? $0.element / total : 0) }
            .filter { $0.zone > 0 || $0.seconds > 0 }
        VStack(alignment: .leading, spacing: Space.s3) {
            GeometryReader { geo in
                let shown = parts.filter { $0.share >= 0.005 }
                let gaps = CGFloat(max(shown.count - 1, 0)) * 2
                HStack(spacing: 2) {
                    ForEach(shown) { part in
                        swatch(part.zone)
                            .frame(width: max(0, (geo.size.width - gaps) * part.share))
                    }
                }
            }
            .frame(height: 12)
            .clipShape(.rect(cornerRadius: 2))
            .accessibilityHidden(true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.s5), count: typeSize.isAccessibilitySize ? 2 : 3), alignment: .leading, spacing: Space.s2) {
                ForEach(parts) { part in
                    HStack(spacing: Space.s2) {
                        swatch(part.zone).frame(width: 10, height: 10).clipShape(.rect(cornerRadius: 2))
                        Text(part.zone == 0 ? "<Z1" : "Z\(part.zone)").font(.smallStrong)
                        Spacer(minLength: Space.s2)
                        Text(Format.clock(part.seconds)).font(.monoSmall)
                    }
                    .foregroundStyle(part.seconds == 0 ? Color.inkMuted : .ink)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(part.zone == 0 ? "Below zone 1" : "Zone \(part.zone)")
                    .accessibilityValue(ZoneFormat.spoken(part.seconds))
                }
            }
        }
    }

    @ViewBuilder private func swatch(_ zone: Int) -> some View {
        if zone == 0 {
            Rectangle().strokeBorder(.zone1, lineWidth: 1.5)
        } else {
            Rectangle().fill(Color.zone(zone))
        }
    }
}

/// A zone's time for VoiceOver ("12 minutes, 30 seconds"); the printed
/// clock is `Format.clock`.
enum ZoneFormat {
    static func spoken(_ seconds: Double) -> String {
        Duration.seconds(max(0, seconds.rounded(.down))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}

#Preview("Zones") {
    VStack(alignment: .leading, spacing: Space.s6) {
        ZoneRowsView([
            ZoneRow("Z1", hint: "<120", seconds: 600, color: .zone1),
            ZoneRow("Z2", hint: "120+", seconds: 1800, color: .zone2),
            ZoneRow("Z3", hint: "140+", seconds: 1200, color: .zone3),
            ZoneRow("Z4", hint: "155+", seconds: 300, color: .zone4),
            ZoneRow("Z5", hint: "170+", seconds: 0, color: .zone5),
        ])
        ZoneBarView(seconds: [120, 600, 1800, 1200, 300, 0])
    }
    .padding(Space.gutter)
    .background(.bg)
}
