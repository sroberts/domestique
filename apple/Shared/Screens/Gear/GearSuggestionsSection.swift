import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Parts read from the athlete's own ride notes, offered and never fitted
/// on their own: "Add it" fits the part, "Dismiss" forgets the note.
struct GearSuggestionsSection: View {
    let suggestions: [GearSuggestion]
    /// The suggestion being saved, "" for none.
    let busy: String
    /// The last failure, "" for none.
    let message: String
    let decide: (GearSuggestion, Bool) -> Void

    var body: some View {
        Section {
            // A row, not a header: plain lists pin headers, and this one shouldn't follow you down.
            Text("From your ride notes")
                .dataLabel()
                .accessibilityAddTraits(.isHeader)
                .padding(.top, Space.s3)
                .listRowSeparator(.hidden, edges: .top)
            ForEach(suggestions) { s in
                SuggestionRow(suggestion: s, busy: busy == s.id, disabled: !busy.isEmpty) { decide(s, $0) }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Dismiss") { decide(s, false) }.tint(.inkMuted)
                        Button("Add it") { decide(s, true) }.tint(.signalInk)
                    }
                    .contextMenu {
                        Button("Add it", systemImage: "plus") { decide(s, true) }
                        Button("Dismiss", systemImage: "xmark") { decide(s, false) }
                    }
            }
            if !message.isEmpty {
                Text(message)
                    .font(.smallText)
                    .foregroundStyle(.dangerInk)
            }
        }
        .listRowBackground(Color.bg)
    }
}

private struct SuggestionRow: View {
    let suggestion: GearSuggestion
    let busy: Bool
    let disabled: Bool
    let decide: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            VStack(alignment: .leading, spacing: Space.s1) {
                Text(headline)
                    .font(.bodyText)
                    .foregroundStyle(.ink)
                Text("“\(suggestion.quote)”, on \(suggestion.activityName)")
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: Space.s2) {
                Button { decide(true) } label: {
                    if busy { ProgressView().accessibilityLabel("Saving") } else { Text("Add it") }
                }
                .buttonStyle(.standard)
                Button("Dismiss") { decide(false) }
                    .buttonStyle(.quiet)
            }
            .disabled(disabled)
        }
        .padding(.vertical, Space.s2)
    }

    /// "**New chain on the Tarmac, 3 Nov**, replacing the chain."
    private var headline: AttributedString {
        var bold = AttributedString(suggestion.text)
        bold.font = .bodyStrong
        var rest = AttributedString(suggestion.replacesName.map { ", replacing the \($0.lowercased())." } ?? ".")
        rest.font = .bodyText
        return bold + rest
    }
}
