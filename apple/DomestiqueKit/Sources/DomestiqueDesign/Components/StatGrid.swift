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
        #if os(macOS)
        Self.columns(typeSize, regular: true)
        #else
        Self.columns(typeSize, regular: sizeClass == .regular)
        #endif
    }

    /// Five columns where there's room and three on a phone; two at the
    /// first accessibility sizes and one past them, where a label such as
    /// "DISTANCE" is wider than half a phone and would break mid-word.
    nonisolated static func columns(_ size: DynamicTypeSize, regular: Bool) -> Int {
        if size >= .accessibility3 { return 1 }
        if size.isAccessibilitySize { return 2 }
        return regular ? 5 : 3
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
