import SwiftUI

/// One cell of a stat grid: a label over a numeral, with a dust unit.
public struct Stat: Identifiable, Sendable {
    public let label: String
    public let value: String
    public let unit: String?
    /// What VoiceOver says for the value when the digits alone mislead ("1 h 15").
    public let spoken: String?

    public init(_ label: String, _ value: String, unit: String? = nil, spoken: String? = nil) {
        self.label = label
        self.value = value
        self.unit = unit
        self.spoken = spoken
    }

    public var id: String { label }
}

/// Three columns on a phone and five where there's room, ruled top and
/// bottom with tape lines and no boxes.
public struct StatGrid: View {
    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @Environment(\.dynamicTypeSize) private var typeSize
    private let stats: [Stat]
    private let compact: Bool

    /// - Parameter compact: the activity page's 28 pt numerals rather than 32 pt.
    public init(_ stats: [Stat], compact: Bool = false) {
        self.stats = stats
        self.compact = compact
    }

    public var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0, alignment: .topLeading), count: columnCount)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
            ForEach(stats) { stat in
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(stat.label).dataLabel()
                    HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                        Text(stat.value)
                            .font(compact ? .statCompact : .stat)
                            .foregroundStyle(.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if let unit = stat.unit {
                            Text(unit).font(.label).foregroundStyle(.inkMuted)
                        }
                    }
                }
                .padding(.vertical, Space.s3)
                .padding(.trailing, Space.s3)
                .frame(maxWidth: .infinity, alignment: .leading)
                // One rule under each cell, meeting its neighbours', as the CSS draws it.
                .overlay(alignment: .bottom) { Rule() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(stat.label)
                .accessibilityValue([stat.spoken ?? stat.value, stat.spoken == nil ? stat.unit : nil].compactMap { $0 }.joined(separator: " "))
            }
        }
        .overlay(alignment: .top) { Rule(strong: true) }
    }

    private var columnCount: Int {
        if typeSize.isAccessibilitySize { return 2 }
        #if os(macOS)
        return 5
        #else
        return sizeClass == .regular ? 5 : 3
        #endif
    }
}

#Preview("Stat grid") {
    VStack(spacing: Space.s5) {
        StatGrid([
            Stat("Moving", "1:15", unit: "h", spoken: "1 hour 15 minutes"),
            Stat("Distance", "42.3", unit: "km"),
            Stat("TSS", "88"),
            Stat("NP", "212", unit: "W"),
            Stat("Avg HR", "141", unit: "bpm"),
        ])
        StatGrid([Stat("Sets", "16"), Stat("Volume", "8,420", unit: "kg"), Stat("Time", "52", unit: "min")], compact: true)
    }
    .padding(Space.gutter)
    .background(.bg)
}
