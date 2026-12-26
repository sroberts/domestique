import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Names lifted before, under the name field while it's being typed in:
/// the PWA's datalist. Picking one fills the name; on a new exercise it
/// also brings last time's sets.
struct ExercisePicker: View {
    let typed: String
    let suggestions: [ExerciseSuggestion]
    let onPick: (ExerciseSuggestion) -> Void

    /// Up to four names that start with, then contain, what's typed.
    static func matches(_ typed: String, in all: [ExerciseSuggestion]) -> [ExerciseSuggestion] {
        let q = typed.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        if all.contains(where: { $0.name.caseInsensitiveCompare(q) == .orderedSame }) { return [] }
        let starts = all.filter { $0.name.lowercased().hasPrefix(q.lowercased()) }
        let contains = all.filter { !$0.name.lowercased().hasPrefix(q.lowercased()) && $0.name.localizedStandardContains(q) }
        return Array((starts + contains).prefix(4))
    }

    var body: some View {
        let found = Self.matches(typed, in: suggestions)
        if !found.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.s2) {
                    ForEach(found, id: \.name) { s in
                        Button(s.name) { onPick(s) }
                            .buttonStyle(.standard)
                            .accessibilityHint(s.lastAt != 0 ? "Fills in last time's sets" : "Fills in the sets from your other workouts")
                    }
                }
            }
            .scrollClipDisabled()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Lifts you've done before")
        }
    }
}
