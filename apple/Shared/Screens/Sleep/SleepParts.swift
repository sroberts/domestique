import DomestiqueCore
import DomestiqueDesign
import SwiftUI

// The pieces the Sleep screen's sections share: a ruled block with its
// heading, a number with its unit, and the screen's small formats.

enum SleepText {
    /// "Tue 23 Dec" for a wake-up date.
    static func day(_ ymd: String) -> String {
        Format.day(ChartFormat.date(ymd))
    }

    /// "1 night", "3 nights".
    static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : many ?? one + "s")"
    }

    /// "3 and 12 so far": what a comparison still waits for.
    static func soFar(_ c: SleepCompare) -> String {
        "\(c.with.nights) and \(c.without.nights) so far"
    }

    /// A duration for VoiceOver: "7 hours, 15 minutes" rather than "7h 15".
    static func spoken(_ seconds: Int) -> String {
        ChartFormat.spoken(Double(seconds))
    }

    /// A percentage or count that may arrive with a fraction.
    static func number(_ x: Double) -> String {
        Format.numberText(Format.jsRound(x))
    }
}

/// A section of the page: a strong rule over it, its heading, and a quiet
/// note beside the heading ("last 7 nights").
struct SleepBlock<Content: View>: View {
    let title: String
    let note: String?
    @ViewBuilder let content: Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            // Side by side where they fit, the note under the title where not.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) { heading }
                VStack(alignment: .leading, spacing: Space.s1) { heading }
            }
            .accessibilityElement(children: .combine)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Space.s4)
        .overlay(alignment: .top) { Rule(strong: true) }
        .padding(.top, Space.s6)
    }

    @ViewBuilder private var heading: some View {
        Text(title)
            .font(.bodyStrong)
            .foregroundStyle(.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        if let note {
            Text(note)
                .font(.monoSmall)
                .foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A numeral and its dust unit on one baseline: "7h 15 asleep", "91 %".
struct SleepFigure: View {
    let value: String
    let unit: String?
    var font: Font = .stat
    var ink: Color = .ink

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
            // A figure never breaks across lines; its unit may.
            Text(value)
                .font(font)
                .foregroundStyle(ink)
                .fixedSize()
            if let unit {
                Text(unit)
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
            }
        }
    }
}

/// Body copy in the screen's quiet voice, kept to a readable measure.
struct SleepNote: View {
    let text: String
    var muted = true

    init(_ text: String, muted: Bool = true) {
        self.text = text
        self.muted = muted
    }

    var body: some View {
        Text(text)
            .font(.smallText)
            .foregroundStyle(muted ? Color.inkMuted : .ink)
            .frame(maxWidth: 560, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One measurement in the stats row: a label, the number, and the usual.
struct SleepStat: Identifiable {
    let label: String
    let value: String
    let unit: String?
    let usual: String?
    /// What VoiceOver says.
    let spoken: String
    var id: String { label }
}

/// The stats row under the stages: ruled top and bottom, two across on a
/// phone and four where there's room, one at the largest sizes.
struct SleepStatRow: View {
    let stats: [SleepStat]
    var wideColumns = 4

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    var body: some View {
        let count = typeSize.isAccessibilitySize ? 1 : (width >= 560 ? wideColumns : 2)
        let columns = Array(repeating: GridItem(.flexible(), spacing: Space.s4, alignment: .topLeading), count: count)
        LazyVGrid(columns: columns, alignment: .leading, spacing: Space.s3) {
            ForEach(stats) { s in
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(s.label).dataLabel()
                    SleepFigure(value: s.value, unit: s.unit)
                    if let usual = s.usual {
                        Text(usual)
                            .font(.monoSmall)
                            .foregroundStyle(.inkMuted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(s.label)
                .accessibilityValue(s.spoken)
            }
        }
        .padding(.vertical, Space.s3)
        .overlay(alignment: .top) { Rule() }
        .overlay(alignment: .bottom) { Rule() }
        .onWidthChange { width = $0 }
    }
}
