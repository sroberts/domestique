import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The rest between sets: the clock counting down (then up, in signal, once
/// it runs over), ±15 s beside it, and a bar draining edge to edge.
struct RestClock: View {
    let model: SessionModel
    let w: LiveWorkout

    var body: some View {
        let left = w.restLeft(now: model.now)
        let over = left <= 0
        let restS = w.cursor.restS
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                Text(over ? "Rest over" : "Rest").dataLabel(over ? Color.signalInk : Color.inkMuted)
                Text("of \(Format.clock(restS))")
                    .font(.monoSmall)
                    .foregroundStyle(.inkMuted)
            }
            .accessibilityElement(children: .combine)
            // The clock and its adjusters share a row: rest carries the
            // logged and next sets too, and they need the height. The
            // adjusters keep their own column, so they stay put when the
            // clock widens to "+0:07".
            HStack(alignment: .center, spacing: Space.s3) {
                Text(over ? "+\(Format.clock(-left))" : Format.clock(left.rounded(.up)))
                    .font(.numeral(96, relativeTo: .largeTitle, bold: true))
                    .foregroundStyle(over ? Color.signalInk : .ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(over ? "\(Int(-left)) seconds over" : "\(Int(left.rounded(.up))) seconds of rest left")
                    .accessibilityAddTraits(.updatesFrequently)
                VStack(spacing: Space.s2) {
                    adjust("+15 s", by: 15, label: "15 seconds more rest")
                    adjust("−15 s", by: -15, label: "15 seconds less rest")
                        .disabled(restS <= 15)
                }
                .fixedSize()
            }
            DrainBar(fraction: w.restFraction(now: model.now))
                .opacity(over ? 0 : 1) // keeps its height: nothing jumps when rest ends
                .padding(.horizontal, -Space.gutter)
                .padding(.top, Space.s2)
                .accessibilityElement()
                .accessibilityLabel("Rest remaining")
                .accessibilityValue(over ? "none" : Format.clock(left.rounded(.up)))
        }
    }

    private func adjust(_ title: String, by seconds: Int, label: String) -> some View {
        Button { Task { await model.addRest(seconds) } } label: {
            Text(title)
                .font(.smallStrong)
                .frame(minWidth: Tap.workout, minHeight: Tap.workout - 2 * Space.s2)
        }
        .buttonStyle(.standard)
        .disabled(model.busy)
        .accessibilityLabel(label)
    }
}

/// The rest left, as a bar that drains from the right.
private struct DrainBar: View {
    let fraction: Double

    var body: some View {
        Rectangle()
            .fill(Color.line)
            .frame(height: 16)
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    Rectangle()
                        .fill(Color.signalMark)
                        .frame(width: g.size.width * fraction)
                        .animation(.linear(duration: 0.25), value: fraction)
                }
            }
            .clipped()
    }
}
