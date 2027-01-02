import SwiftUI

// DESIGN.md's buttons: plain and squared off, like switches on the dash.
// `.primary` is the one action per state (signal yellow, full width, 64 pt);
// `.go` and `.stop` take its place for Start set and Finish set. `.standard`
// is the everyday outlined button, `.quiet` the secondary one, `.danger` a
// red outline, never a red fill. Disabled is 40% with no press effect.

/// Which of DESIGN.md's buttons.
public enum ActionKind: Sendable {
    case primary, go, stop

    var fill: Color {
        switch self {
        case .primary: .signalFill
        case .go: .go
        case .stop: .stop
        }
    }

    var pressed: Color {
        switch self {
        case .primary: .signalPress
        case .go: .goPress
        case .stop: .stopPress
        }
    }

    var ink: Color {
        switch self {
        case .primary: .onSignal
        case .go: .onGo
        case .stop: .onStop
        }
    }
}

/// The full-width, 64 pt filled action at the bottom of the screen.
public struct ActionButtonStyle: ButtonStyle {
    public let kind: ActionKind

    public init(_ kind: ActionKind) {
        self.kind = kind
    }

    public func makeBody(configuration: Configuration) -> some View {
        ActionBody(kind: kind, configuration: configuration)
    }

    private struct ActionBody: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        let kind: ActionKind
        let configuration: Configuration

        var body: some View {
            let pressed = configuration.isPressed && isEnabled
            configuration.label
                .font(.action)
                .multilineTextAlignment(.center)
                .foregroundStyle(kind.ink)
                .padding(.horizontal, Space.s4)
                .padding(.vertical, Space.s3)
                .frame(maxWidth: .infinity, minHeight: Tap.action)
                .background(pressed ? kind.pressed : kind.fill, in: .rect(cornerRadius: Radius.m))
                .contentShape(.rect(cornerRadius: Radius.m))
                .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(Motion.state(reduceMotion: reduceMotion), value: pressed)
        }
    }
}

/// Which of the outlined or bare buttons.
public enum OutlineKind: Sendable {
    /// Transparent with a strong tape-line outline, bone text.
    case standard
    /// No outline, dust text that turns bone on hover.
    case quiet
    /// A red outline and red text.
    case danger
}

/// The everyday 44 pt buttons.
public struct OutlineButtonStyle: ButtonStyle {
    public let kind: OutlineKind

    public init(_ kind: OutlineKind) {
        self.kind = kind
    }

    public func makeBody(configuration: Configuration) -> some View {
        OutlineBody(kind: kind, configuration: configuration)
    }

    private struct OutlineBody: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false
        let kind: OutlineKind
        let configuration: Configuration

        var body: some View {
            let pressed = configuration.isPressed && isEnabled
            configuration.label
                .font(.bodyStrong)
                .foregroundStyle(ink)
                .padding(.horizontal, kind == .quiet ? Space.s2 : Space.s4)
                .padding(.vertical, Space.s2)
                .frame(minHeight: Tap.min)
                .background(pressed ? Color.band : .clear, in: .rect(cornerRadius: Radius.m))
                .overlay {
                    if let edge {
                        RoundedRectangle(cornerRadius: Radius.m)
                            .strokeBorder(edge, lineWidth: RuleWidth.hairline)
                    }
                }
                .contentShape(.rect(cornerRadius: Radius.m))
                .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovering = $0 && isEnabled }
                .animation(Motion.state(reduceMotion: reduceMotion), value: pressed)
                .animation(Motion.state(reduceMotion: reduceMotion), value: hovering)
        }

        private var ink: Color {
            switch kind {
            case .standard: .ink
            case .quiet: hovering ? .ink : .inkMuted
            case .danger: .dangerInk
            }
        }

        private var edge: Color? {
            switch kind {
            case .standard: hovering ? .inkMuted : .lineStrong
            case .quiet: nil
            case .danger: .dangerInk
            }
        }
    }
}

public extension ButtonStyle where Self == ActionButtonStyle {
    /// The one primary action: signal yellow, full width, 64 pt.
    static var primary: ActionButtonStyle { ActionButtonStyle(.primary) }
    /// Start set: green, in the primary action's place.
    static var go: ActionButtonStyle { ActionButtonStyle(.go) }
    /// Finish set: red, in the primary action's place.
    static var stop: ActionButtonStyle { ActionButtonStyle(.stop) }
}

public extension ButtonStyle where Self == OutlineButtonStyle {
    /// The everyday outlined button.
    static var standard: OutlineButtonStyle { OutlineButtonStyle(.standard) }
    /// Back links and secondary actions.
    static var quiet: OutlineButtonStyle { OutlineButtonStyle(.quiet) }
    /// Destructive actions: red outline, red text.
    static var danger: OutlineButtonStyle { OutlineButtonStyle(.danger) }
}

#Preview("Buttons") {
    VStack(spacing: Space.s3) {
        Button("Start Upper A") {}.buttonStyle(.primary)
        Button("Start set") {}.buttonStyle(.go)
        Button("Finish set") {}.buttonStyle(.stop)
        HStack {
            Button("Try again") {}.buttonStyle(.standard)
            Button("Skip") {}.buttonStyle(.quiet)
            Button("Delete") {}.buttonStyle(.danger)
        }
        Button("Not yet") {}.buttonStyle(.primary).disabled(true)
    }
    .padding(Space.gutter)
    .background(.bg)
}
