import SwiftUI

/// Minus, the value, plus: the session's weight and reps controls, with
/// 56 pt targets for sweaty hands. Port of Stepper.svelte. Holding a button
/// repeats; VoiceOver reads one adjustable element ("Weight, 80 kg") and
/// swipes up or down to step. Named so it doesn't shadow SwiftUI's Stepper.
public struct ValueStepper: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var stepped = 0
    @State private var lastDirection = 1

    private let label: String
    private let value: String
    private let unit: String?
    private let canDecrease: Bool
    private let canIncrease: Bool
    private let onStep: (Int) -> Void

    /// - Parameters:
    ///   - label: what's counted ("Weight", "Reps"); the heading when there's no unit.
    ///   - value: the value as shown, already formatted.
    ///   - unit: shown as the heading ("kg") and read after the value.
    ///   - onStep: called with -1 or +1.
    public init(_ label: String, value: String, unit: String? = nil, canDecrease: Bool = true, canIncrease: Bool = true, onStep: @escaping (Int) -> Void) {
        self.label = label
        self.value = value
        self.unit = unit
        self.canDecrease = canDecrease
        self.canIncrease = canIncrease
        self.onStep = onStep
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(unit ?? label)
                .dataLabel()
                .padding(.leading, Space.s1)
            HStack(spacing: 0) {
                stepButton(-1, symbol: "minus", enabled: canDecrease)
                Rule(axis: .vertical)
                Text(value)
                    .font(.stat)
                    .foregroundStyle(.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.s2)
                    .contentTransition(.numericText(countsDown: lastDirection < 0))
                Rule(axis: .vertical)
                stepButton(1, symbol: "plus", enabled: canIncrease)
            }
            .frame(minHeight: Tap.workout)
            .fixedSize(horizontal: false, vertical: true)
            .background(.surface, in: .rect(cornerRadius: Radius.m))
            .clipShape(.rect(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
        }
        .opacity(isEnabled ? 1 : 0.4)
        .sensoryFeedback(trigger: stepped) { _, _ in lastDirection < 0 ? .decrease : .increase }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue([value, unit].compactMap { $0 }.joined(separator: " "))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment where canIncrease: step(1)
            case .decrement where canDecrease: step(-1)
            default: break
            }
        }
    }

    private func stepButton(_ direction: Int, symbol: String, enabled: Bool) -> some View {
        Button {
            step(direction)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .frame(width: Tap.workout)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(StepPress())
        .buttonRepeatBehavior(.enabled)
        .foregroundStyle(enabled ? Color.ink : .lineStrong)
        .disabled(!enabled)
        .accessibilityLabel(direction < 0 ? "Fewer \(label.lowercased())" : "More \(label.lowercased())")
    }

    private func step(_ direction: Int) {
        lastDirection = direction
        stepped &+= 1
        onStep(direction)
    }
}

/// The band a step shows while pressed.
private struct StepPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.bandActive : .clear)
    }
}

private struct StepperPreview: View {
    @State private var kg = 80.0
    @State private var reps = 8

    var body: some View {
        HStack(spacing: Space.s3) {
            ValueStepper("Weight", value: kg.formatted(.number.precision(.fractionLength(0...1))), unit: "kg", canDecrease: kg > 0) { kg = max(0, kg + Double($0) * 2.5) }
            ValueStepper("Reps", value: "\(reps)", canDecrease: reps > 1) { reps = max(1, reps + $0) }
        }
        .padding(Space.gutter)
        .background(.bg)
    }
}

#Preview("Stepper") { StepperPreview() }
#Preview("Stepper, light") { StepperPreview().preferredColorScheme(.light) }
