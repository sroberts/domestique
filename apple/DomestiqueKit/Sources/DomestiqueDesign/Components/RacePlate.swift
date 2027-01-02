import SwiftUI

/// The race-number plate: the current set number, painted like a number
/// pinned to a jersey, the one thing looked for from across the gym. Port of
/// web/src/components/Plate.svelte. VoiceOver hears "Set 3 of 4"; the plate
/// itself is hidden from it.
public struct RacePlate: View {
    /// What's being counted: sets, or rounds of a circuit.
    public enum Unit: String, Sendable {
        case set = "Set"
        case round = "Round"
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var side: CGFloat = 72

    private let n: Int
    private let of: Int?
    private let active: Bool
    private let unit: Unit

    /// - Parameters:
    ///   - of: out of how many; nil in an AMRAP circuit, which has no end set.
    ///   - active: painted signal and ringed while the set is in progress.
    public init(_ n: Int, of: Int?, active: Bool = false, unit: Unit = .set) {
        self.n = n
        self.of = of
        self.active = active
        self.unit = unit
    }

    public var body: some View {
        HStack(spacing: Space.s3) {
            Text("\(n)")
                .font(.plateNumeral)
                .foregroundStyle(active ? Color.onSignal : .onPlate)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, Space.s3)
                .frame(minWidth: side, minHeight: side, maxHeight: side)
                .background(PlateShape(fill: active ? .signalFill : .plate))
                .overlay {
                    // The ring: 3 pt of page, then 2 pt of signal, outside the plate.
                    if active {
                        RoundedRectangle(cornerRadius: Radius.s + RuleWidth.ringGap + RuleWidth.ring)
                            .strokeBorder(.signalMark, lineWidth: RuleWidth.ring)
                            .padding(-(RuleWidth.ringGap + RuleWidth.ring))
                    }
                }
                .padding(RuleWidth.ringGap + RuleWidth.ring)
            Text(total)
                .font(.target)
                .foregroundStyle(.inkMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .animation(Motion.state(reduceMotion: reduceMotion), value: active)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(n, of: of, unit: unit))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// "of 4", "of 3 rounds", or AMRAP where there is no total.
    private var total: String {
        guard let of else { return "AMRAP" }
        switch unit {
        case .set: return "of \(of)"
        case .round: return "of \(of) \(of == 1 ? "round" : "rounds")"
        }
    }

    /// What VoiceOver says, as the PWA's hidden text does.
    public static func spoken(_ n: Int, of: Int?, unit: Unit = .set) -> String {
        if let of { return "\(unit.rawValue) \(n) of \(of)" }
        return "\(unit.rawValue) \(n), as many rounds as possible, \(n - 1) done"
    }
}

/// A painted plate with four punched safety-pin holes at its corners.
private struct PlateShape: View {
    let fill: Color

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(roundedRect: rect, cornerRadius: Radius.s), with: .color(fill))
            // Holes show the page through, like the PWA's radial gradients.
            context.blendMode = .destinationOut
            let inset: CGFloat = 7, r: CGFloat = 2.25
            for x in [inset, size.width - inset] {
                for y in [inset, size.height - inset] {
                    context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.black))
                }
            }
        }
        .compositingGroup()
        .accessibilityHidden(true)
    }
}

#Preview("Plate") {
    VStack(alignment: .leading, spacing: Space.s5) {
        RacePlate(3, of: 4)
        RacePlate(3, of: 4, active: true)
        RacePlate(2, of: 3, unit: .round)
        RacePlate(12, of: nil, active: true, unit: .round)
    }
    .padding(Space.gutter)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.bg)
}

#Preview("Plate, light") {
    VStack(alignment: .leading, spacing: Space.s5) {
        RacePlate(3, of: 4)
        RacePlate(3, of: 4, active: true)
    }
    .padding(Space.gutter)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.bg)
    .preferredColorScheme(.light)
}
