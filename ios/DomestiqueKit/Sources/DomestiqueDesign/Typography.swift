import SwiftUI

// DESIGN.md's three voices: Barlow Condensed for the numbers that matter,
// Public Sans for words, IBM Plex Mono for timings and metadata. Every role
// is `.custom(_:size:relativeTo:)`, so it scales with Dynamic Type from the
// text style named; numerals use tabular digits so they don't jitter. The
// names avoid SwiftUI's own (`.headline`, `.body`), which they'd shadow.

public extension Font {
    /// Barlow Condensed at a size of your own, tabular. 600 unless `bold`.
    static func numeral(_ size: CGFloat, relativeTo style: Font.TextStyle = .title, bold: Bool = false) -> Font {
        face(bold ? .numeralBold : .numeralSemibold, size, style).monospacedDigit()
    }

    /// Public Sans at a size of your own.
    static func sans(_ size: CGFloat, relativeTo style: Font.TextStyle = .body, weight: SansWeight = .regular) -> Font {
        face(weight.face, size, style)
    }

    /// IBM Plex Mono at a size of your own, tabular.
    static func mono(_ size: CGFloat, relativeTo style: Font.TextStyle = .caption) -> Font {
        face(.monoRegular, size, style).monospacedDigit()
    }

    /// The weights of Public Sans that are bundled.
    enum SansWeight: Sendable {
        case regular, semibold, bold

        var face: FontFace {
            switch self {
            case .regular: .sansRegular
            case .semibold: .sansSemibold
            case .bold: .sansBold
            }
        }
    }

    // MARK: Numerals

    /// 96 pt: the one number read from across the gym (rest clock, the bar's weight).
    static let live = numeral(96, relativeTo: .largeTitle)
    /// 48 pt: the prescription beside the live number, "of 4" beside the plate.
    static let target = numeral(48, relativeTo: .largeTitle)
    /// 32 pt: summary numbers in stat grids.
    static let stat = numeral(32, relativeTo: .title)
    /// 28 pt: the activity page's stat grid, where five sit across.
    static let statCompact = numeral(28, relativeTo: .title)
    /// 24 pt: figures in a row (TSS, NP, the body's vitals).
    static let figure = numeral(24, relativeTo: .title2)
    /// 56 pt bold: the numeral on the race-number plate.
    static let plateNumeral = numeral(56, relativeTo: .largeTitle, bold: true)
    /// 96 pt bold: the recovery score on Today's slab.
    static let slabScore = numeral(96, relativeTo: .largeTitle, bold: true)

    // MARK: Words

    /// 24 pt semibold: screen titles and activity names.
    static let screenTitle = sans(24, relativeTo: .title, weight: .semibold)
    /// 18 pt semibold: a section's heading, a sheet's title.
    static let lead = sans(18, relativeTo: .title3, weight: .semibold)
    /// 16 pt: prose and controls.
    static let bodyText = sans(16, relativeTo: .body)
    /// 16 pt semibold: a button's or a row's name.
    static let bodyStrong = sans(16, relativeTo: .body, weight: .semibold)
    /// 20 pt bold: the primary action's words.
    static let action = sans(20, relativeTo: .title3, weight: .bold)
    /// 14 pt: secondary copy and table cells.
    static let smallText = sans(14, relativeTo: .subheadline)
    /// 14 pt semibold.
    static let smallStrong = sans(14, relativeTo: .subheadline, weight: .semibold)
    /// 12 pt semibold: a data label. Use `.dataLabel()` for the case and tracking.
    static let label = sans(12, relativeTo: .caption, weight: .semibold)
    /// 12 pt bold: the word on a state or sport tag.
    static let tag = sans(12, relativeTo: .caption, weight: .bold)

    // MARK: Mono

    /// 12 pt: times, dates, durations, source metadata, chart axes.
    static let monoSmall = mono(12, relativeTo: .caption)
    /// 14 pt: the same where it is the row's main text.
    static let monoBody = mono(14, relativeTo: .subheadline)

    private static func face(_ face: FontFace, _ size: CGFloat, _ style: Font.TextStyle) -> Font {
        registerFonts()
        return .custom(face.rawValue, size: size, relativeTo: style)
    }
}

/// The uppercase, tracked label that names a measurement ("MOVING", "AVG HR").
/// Only for data labels, never as a section kicker.
private struct DataLabel<S: ShapeStyle>: ViewModifier {
    /// Tracking is 0.08 em, so it grows with the text.
    @ScaledMetric(relativeTo: .caption) private var tracking: CGFloat = 12 * 0.08
    let style: S

    func body(content: Content) -> some View {
        content
            .font(.label)
            .textCase(.uppercase)
            .tracking(tracking)
            .foregroundStyle(style)
    }
}

public extension View {
    /// DESIGN.md's label style: 12 pt Public Sans 600, uppercase, tracked, dust.
    func dataLabel() -> some View {
        modifier(DataLabel(style: Color.inkMuted))
    }

    /// The label style in another ink, such as `RecoveryBand.ink(on:)` on a slab.
    func dataLabel<S: ShapeStyle>(_ style: S) -> some View {
        modifier(DataLabel(style: style))
    }
}

#Preview("Type scale") {
    ScrollView {
        VStack(alignment: .leading, spacing: Space.s3) {
            Text("1:30").font(.live)
            Text("8 reps").font(.target)
            HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                Text("1 h 15").font(.stat)
                Text("min").font(.label).foregroundStyle(.inkMuted)
            }
            Text("Upper A").font(.screenTitle)
            Text("Set 3 of 4. 8 reps at 80 kg.").font(.bodyText)
            Text("Recorded by Wahoo and Whoop").font(.smallText).foregroundStyle(.inkMuted)
            Text("Avg HR").dataLabel()
            Text("07:42 · 1:02:13").font(.monoSmall)
        }
        .foregroundStyle(.ink)
        .padding(Space.gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(.bg)
}
