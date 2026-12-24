import DomestiqueDesign
import SwiftUI

/// The way into Ask (AskLink.svelte), for a screen's toolbar or header, and
/// for the "Ask about this" buttons with a question ready. The screen shows
/// it only when Outpost gives Domestique a model (/v1/me `ai`): with none,
/// there's nothing to ask. Where it goes is the caller's: `onAsk` gets the
/// question to prefill, "" for none.
///
/// Unstyled, so a toolbar draws it as the platform's own item; in content,
/// give it `.buttonStyle(.quiet)`.
struct AskLink: View {
    private let title: String
    private let question: String
    private let onAsk: (String) -> Void

    /// - Parameters:
    ///   - title: the button's words; "Ask" in a header.
    ///   - question: prefilled in Ask, "" for an empty box.
    init(_ title: String = "Ask", question: String = "", onAsk: @escaping (String) -> Void) {
        self.title = title
        self.question = question
        self.onAsk = onAsk
    }

    var body: some View {
        Button {
            onAsk(question)
        } label: {
            Label(title, systemImage: "questionmark.bubble")
        }
        .help(question.isEmpty ? "Ask about your training" : question)
        .accessibilityHint(question.isEmpty ? "Opens Ask." : "Opens Ask with: \(question)")
    }
}

#Preview("Ask link") {
    VStack(alignment: .leading, spacing: Space.s4) {
        AskLink { _ in }
            .buttonStyle(.quiet)
        AskLink("Ask about this ride", question: "How did this ride compare with last week's?") { _ in }
            .buttonStyle(.standard)
    }
    .padding(Space.gutter)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(.bg)
}
