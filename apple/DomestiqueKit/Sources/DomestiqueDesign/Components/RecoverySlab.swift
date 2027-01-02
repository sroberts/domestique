import SwiftUI

/// The day's Whoop recovery band, as Domestique paints it.
public enum RecoveryBand: String, Sendable, CaseIterable {
    case green, amber, red

    /// The band from a 0–100 score, on Whoop's cut points (67 and 34).
    public init(score: Int) {
        self = score >= 67 ? .green : score >= 34 ? .amber : .red
    }

    public var fill: Color {
        switch self {
        case .green: .recoveryGreen
        case .amber: .recoveryAmber
        case .red: .recoveryRed
        }
    }

    /// The word VoiceOver says beside the score, since colour alone says nothing.
    public var name: String { rawValue }

    /// The ink on a slab painted for `band`: dark on a recovery colour, the
    /// page's ink on the unscored surface. Labels on the slab name it
    /// outright, since `.foreground` resolves to the page's ink, which is
    /// bone on the slab in dark mode.
    public static func ink(on band: RecoveryBand?) -> Color {
        band == nil ? .ink : .onColor
    }
}

/// The slab behind Today's verdict: a solid block in the recovery colour
/// with dark ink on it, or the raised surface when nothing is scored yet.
/// It only paints; the slab's contents are the screen's. The colour changes
/// in 150 ms.
public struct RecoverySlabShape<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let band: RecoveryBand?
    private let content: Content

    public init(band: RecoveryBand?, @ViewBuilder content: () -> Content) {
        self.band = band
        self.content = content()
    }

    public var body: some View {
        content
            .foregroundStyle(RecoveryBand.ink(on: band))
            .padding(.horizontal, Space.s4)
            .padding(.top, Space.s4)
            .padding(.bottom, Space.s5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(band?.fill ?? .surfaceRaised, in: .rect(cornerRadius: Radius.m))
            .animation(Motion.state(reduceMotion: reduceMotion), value: band)
    }
}

public extension View {
    /// Paints this view as a recovery slab.
    func recoverySlab(_ band: RecoveryBand?) -> some View {
        RecoverySlabShape(band: band) { self }
    }
}

private struct SlabPreview: View {
    let band: RecoveryBand?
    let score: Int?

    var body: some View {
        RecoverySlabShape(band: band) {
            Grid(alignment: .topLeading, horizontalSpacing: Space.s4, verticalSpacing: Space.s2) {
                GridRow {
                    VStack(alignment: .leading, spacing: Space.s2) {
                        Text("Sat 5 Dec · Recovery").dataLabel(RecoveryBand.ink(on: band))
                        Text(band == nil ? "Lift as planned" : "Go hard today").font(.screenTitle)
                    }
                    if let score, let band {
                        Text("\(score)%")
                            .font(.slabScore)
                            .accessibilityLabel("\(score)%, \(band.name)")
                    } else {
                        Text("Not scored yet").font(.smallText).foregroundStyle(.inkMuted)
                    }
                }
                GridRow {
                    Text("HRV is above your usual and you slept 8 h 09.")
                        .font(.bodyText)
                        .gridCellColumns(2)
                }
            }
        }
    }
}

#Preview("Recovery slab") {
    ScrollView {
        VStack(spacing: Space.s4) {
            SlabPreview(band: .green, score: 82)
            SlabPreview(band: .amber, score: 51)
            SlabPreview(band: .red, score: 22)
            SlabPreview(band: nil, score: nil)
        }
        .padding(Space.gutter)
    }
    .background(.bg)
}
