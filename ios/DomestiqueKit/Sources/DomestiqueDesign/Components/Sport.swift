import SwiftUI

/// Which of the three sport colours something wears. Takes the API's sport
/// string ("ride", "virtual_ride", "strength", "run"…) so screens needn't
/// map it themselves.
public enum SportKind: String, Sendable, CaseIterable {
    case ride, strength, other

    public init(sport: String) {
        switch sport {
        case "ride", "virtual_ride": self = .ride
        case "strength": self = .strength
        default: self = .other
        }
    }

    public var color: Color {
        switch self {
        case .ride: .sportRide
        case .strength: .sportStrength
        case .other: .sportOther
        }
    }
}

/// Words and glyphs for the API's sport strings (format.ts SPORT_LABEL, SportIcon.svelte).
public enum SportStyle {
    public static func label(_ sport: String) -> String {
        switch sport {
        case "ride": "Ride"
        case "virtual_ride": "Indoor ride"
        case "run": "Run"
        case "walk": "Walk"
        case "hike": "Hike"
        case "swim": "Swim"
        case "strength": "Strength"
        default: "Workout"
        }
    }

    /// An SF Symbol for the sport.
    public static func symbol(_ sport: String) -> String {
        switch sport {
        case "ride": "bicycle"
        case "virtual_ride": "figure.indoor.cycle"
        case "strength": "dumbbell.fill"
        case "run": "figure.run"
        case "walk": "figure.walk"
        case "hike": "figure.hiking"
        case "swim": "figure.pool.swim"
        default: "figure.mixed.cardio"
        }
    }
}

/// The solid block in the sport's colour that leads every activity row,
/// holding the sport's glyph in ink.
public struct SportBlock: View {
    @ScaledMetric private var side: CGFloat
    private let sport: String

    public init(sport: String, size: CGFloat = 36) {
        self.sport = sport
        self._side = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    public var body: some View {
        Image(systemName: SportStyle.symbol(sport))
            .font(.system(size: side * 0.5, weight: .medium))
            .foregroundStyle(.onSport)
            .frame(width: side, height: side)
            .background(SportKind(sport: sport).color, in: .rect(cornerRadius: Radius.s))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SportStyle.label(sport))
            .accessibilityAddTraits(.isImage)
    }
}

/// The small solid tag before an activity's date, carrying the sport's word.
public struct SportTag: View {
    private let sport: String

    public init(sport: String) {
        self.sport = sport
    }

    public var body: some View {
        Text(SportStyle.label(sport))
            .font(.tag)
            .foregroundStyle(.onSport)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(SportKind(sport: sport).color, in: .rect(cornerRadius: Radius.s))
    }
}

/// A 3 pt bar under an activity's TSS: its length is the effort, filled from
/// the trailing edge in the sport's colour over a faint track, so a small
/// number still shows its scale. Decorative; the number beside it speaks.
public struct EffortBar: View {
    private let fraction: Double
    private let kind: SportKind

    /// - Parameter fraction: 0...1, e.g. `tss / 150`; clamped.
    public init(_ fraction: Double, kind: SportKind) {
        self.fraction = min(max(fraction, 0), 1)
        self.kind = kind
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .trailing) {
                Rectangle().fill(.lineStrong)
                Rectangle().fill(kind.color).frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: 3)
        .clipShape(.rect(cornerRadius: 1))
        .accessibilityHidden(true)
    }
}

/// A week's load as a 4 pt "kit stripe": that week's load split by sport,
/// full at `full` (500 TSS), over a faint track. Decorative; the week's
/// header says the same in words.
public struct KitStripe: View {
    private let parts: [(kind: SportKind, load: Double)]
    private let full: Double

    public init(_ parts: [(kind: SportKind, load: Double)], full: Double = 500) {
        self.parts = parts.filter { $0.load > 0 }
        self.full = full
    }

    public var body: some View {
        GeometryReader { geo in
            let gaps = CGFloat(max(parts.count - 1, 0)) * 2
            HStack(spacing: 2) {
                ForEach(parts, id: \.kind) { part in
                    Rectangle()
                        .fill(part.kind.color)
                        .frame(width: max(0, (geo.size.width - gaps) * min(1, part.load / full)))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 4)
        .background(.line)
        .clipShape(.rect(cornerRadius: 1))
        .accessibilityHidden(true)
    }
}

/// Form, as a state: the training-load model's read of freshness.
public enum FormState: String, Sendable, CaseIterable {
    case fresh, neutral, building, overreaching

    public var color: Color {
        switch self {
        case .fresh: .recoveryGreen
        case .neutral: .zone1
        case .building: .recoveryAmber
        case .overreaching: .recoveryRed
        }
    }
}

/// A small solid tag in the form state's colour, always carrying its word.
public struct FormTag: View {
    private let state: FormState
    private let word: String

    public init(_ state: FormState, word: String? = nil) {
        self.state = state
        self.word = word ?? state.rawValue
    }

    public var body: some View {
        Text(word)
            .font(.tag)
            .foregroundStyle(.onColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(state.color, in: .rect(cornerRadius: Radius.s))
    }
}

#Preview("Sport, effort, form") {
    VStack(alignment: .leading, spacing: Space.s4) {
        HStack(spacing: Space.s3) {
            ForEach(["ride", "virtual_ride", "strength", "run", "swim", "yoga"], id: \.self) { SportBlock(sport: $0) }
        }
        HStack {
            SportTag(sport: "ride")
            SportTag(sport: "strength")
            SportTag(sport: "hike")
        }
        VStack(alignment: .trailing, spacing: 2) {
            Text("112").font(.figure)
            EffortBar(112 / 150, kind: .ride).frame(width: 40)
        }
        KitStripe([(.ride, 320), (.strength, 90), (.other, 30)])
        HStack {
            ForEach(FormState.allCases, id: \.self) { FormTag($0) }
        }
    }
    .foregroundStyle(.ink)
    .padding(Space.gutter)
    .background(.bg)
}
