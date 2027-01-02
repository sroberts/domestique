import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// One question and its answer. An answer that failed the number check is
/// drawn open (dashed, no fill), so it reads as less sure.
struct AskTurnView: View {
    let turn: Turn

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text(verbatim: turn.question)
                .font(.bodyStrong)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            AskAnswerBox(unsure: !turn.checked) {
                Text(verbatim: turn.answer)
                    .font(.bodyText)
                    .foregroundStyle(.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if !turn.tools.isEmpty {
                    Text("Looked at \(AskHistory.lookedAt(turn.tools))")
                        .font(.smallText)
                        .foregroundStyle(.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Space.s1)
                }
            }
            .contextMenu {
                Button("Copy Answer", systemImage: "doc.on.doc") { AskPasteboard.copy(turn.answer) }
                Button("Copy Question and Answer", systemImage: "doc.on.clipboard") {
                    AskPasteboard.copy("\(turn.question)\n\n\(turn.answer)")
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The question sent and the box its answer will fill: a pulse, the time
/// so far, and a way to stop waiting.
struct AskWaitingView: View {
    let question: String
    let since: Date
    let onStop: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text(verbatim: question)
                .font(.bodyStrong)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            AskAnswerBox(unsure: false) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    Circle()
                        .fill(.signalMark)
                        .frame(width: 8, height: 8)
                        .opacity(dim ? 0.25 : 1)
                        .accessibilityHidden(true)
                    Text("Looking through your data. On a local model this can take a minute or two.")
                        .font(.bodyText)
                        .foregroundStyle(.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: Space.s3) {
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Text(Format.clock(max(0, context.date.timeIntervalSince(since))))
                            .font(.monoSmall)
                            .foregroundStyle(.inkMuted)
                            .monospacedDigit()
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 0)
                    Button("Stop", action: onStop)
                        .buttonStyle(.quiet)
                        .accessibilityHint("Stops waiting. Your question goes back in the box.")
                }
                .padding(.top, Space.s1)
            }
        }
        .onAppear {
            AccessibilityNotification.Announcement("Asking. This can take a minute or two.").post()
            guard !reduceMotion else { return }
            withAnimation(.timingCurve(0.25, 1, 0.5, 1, duration: 1.4).repeatForever(autoreverses: true)) { dim = true }
        }
    }
}

/// The answer's panel: raised and ruled, or open and dashed when unsure.
struct AskAnswerBox<Content: View>: View {
    let unsure: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text("From the team car").dataLabel()
            content
        }
        .padding(.vertical, Space.s3)
        .padding(.horizontal, Space.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if !unsure {
                RoundedRectangle(cornerRadius: Radius.m).fill(.surfaceRaised)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.m)
                .strokeBorder(.line, style: StrokeStyle(lineWidth: RuleWidth.hairline, dash: unsure ? [4, 3] : []))
        }
    }
}

/// The question box and its button, pinned under the conversation. Return
/// at the end of the question asks it (a pasted line break stays); ⌘Return
/// asks from anywhere on the screen.
struct AskComposer: View {
    @Bindable var convo: AskConversation
    var focused: FocusState<Bool>.Binding
    let onSubmit: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest sizes the box takes the whole width, the button under it.
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s2))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.s2))
        VStack(alignment: .leading, spacing: Space.s2) {
            if let error = convo.error {
                Text(error)
                    .font(.smallText)
                    .foregroundStyle(.dangerInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .onAppear { AccessibilityNotification.Announcement(error).post() }
            }
            row {
                TextField(convo.turns.isEmpty ? "Ask about your training" : "Ask a follow-up", text: $convo.draft, axis: .vertical)
                    .font(.bodyText)
                    .foregroundStyle(.ink)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .focused(focused)
                    .submitLabel(.send)
                    .onSubmit(onSubmit)
                    .disabled(convo.asking != nil)
                    .padding(.horizontal, Space.s3)
                    .padding(.vertical, Space.s2)
                    .frame(minHeight: Tap.min)
                    .background(RoundedRectangle(cornerRadius: Radius.m).fill(.surface))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
                    .opacity(convo.asking != nil ? 0.6 : 1)
                    .accessibilityLabel("Your question")
                    .onChange(of: convo.draft) { old, new in typed(old, new) }
                Button(convo.asking != nil ? "Asking…" : "Ask", action: onSubmit)
                    .buttonStyle(.primary)
                    .fixedSize()
                    .disabled(!convo.canSubmit)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Ask (⌘Return)")
            }
        }
        .padding(.horizontal, Space.gutter)
        .padding(.vertical, Space.s3)
        .frame(maxWidth: PageWidth.narrow + Space.gutter * 2)
        .frame(maxWidth: .infinity)
        .background(.bg)
        .overlay(alignment: .top) { Rule() }
        .onChange(of: convo.asking) { _, now in
            // Back in the box once the answer is in, as the PWA does.
            if now == nil { focused.wrappedValue = true }
        }
    }

    /// A vertical field takes Return as a new line; one typed at the end of
    /// the question asks it instead, and the box keeps to the server's limit.
    private func typed(_ old: String, _ new: String) {
        if new.count > AskConversation.maxLength {
            convo.draft = String(new.prefix(AskConversation.maxLength))
        } else if new == old + "\n" {
            convo.draft = old
            onSubmit()
        }
    }
}

/// A suggested question: a ruled row that fills on press.
struct AskExampleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: Radius.m).fill(configuration.isPressed ? Color.band : .clear))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.line, lineWidth: RuleWidth.hairline))
    }
}

/// Text onto the pasteboard, on either platform.
private enum AskPasteboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
