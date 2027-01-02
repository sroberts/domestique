import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// On a hold-back day, Outpost's model proposes an easier version of the
/// planned session. Taking it changes today's plan only; the workout stays
/// as written. Once taken, it shrinks to a line with a way back.
struct EaseOffer: View {
    @Environment(AppModel.self) private var app
    let date: String
    let ease: EaseView?
    let eased: Bool
    let plan: [Exercise]
    let onChange: () -> Void

    @State private var busy = false
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            if eased {
                HStack(spacing: Space.s3) {
                    Text("Eased for today.").font(.smallText).foregroundStyle(.ink)
                    Button("Back to the plan") { act { try await $0.undoEase(date: date) } }
                        .buttonStyle(.quiet)
                        .disabled(busy)
                }
            } else if let ease {
                TeamCarNote(who: "From the team car", text: ease.reason) {
                    let changes = changes(ease)
                    if !changes.isEmpty {
                        VStack(alignment: .leading, spacing: Space.s1) {
                            ForEach(changes, id: \.name) { c in
                                Text("\(Text(c.name).font(.smallStrong))  \(Text(c.from).strikethrough().foregroundStyle(.inkMuted)) → \(c.to)")
                                    .font(.monoSmall)
                                    .foregroundStyle(.ink)
                                    .accessibilityLabel("\(c.name): \(c.from), now \(c.to)")
                            }
                        }
                    }
                    FlowLayout(spacing: Space.s2) {
                        Button("Use the easier version") {
                            act { try await $0.ease(date: date, EaseRequest(keep: false, exercises: ease.exercises)) }
                        }
                        .buttonStyle(.standard)
                        Button("Keep the plan") { act { try await $0.ease(date: date, EaseRequest(keep: true)) } }
                            .buttonStyle(.quiet)
                    }
                    .disabled(busy)
                }
            }
            if !error.isEmpty {
                Text(error).font(.smallText).foregroundStyle(.dangerInk)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
    }

    private struct Change {
        let name: String
        let from: String
        let to: String
    }

    /// Only the lifts the easier session changes, before and after.
    private func changes(_ ease: EaseView) -> [Change] {
        ease.exercises.enumerated().compactMap { i, ex in
            let c = Change(name: ex.name, from: i < plan.count ? Self.sets(plan[i]) : "", to: Self.sets(ex))
            return c.from == c.to ? nil : c
        }
    }

    /// "3 sets · 10 × 12 kg"; just the count when the sets differ.
    static func sets(_ ex: Exercise) -> String {
        let n = ex.circuit != nil && ex.amrap == true ? "each round" : "\(ex.sets.count) \(ex.sets.count == 1 ? "set" : "sets")"
        guard let first = ex.sets.first, Set(ex.sets.map(\.reps)).count == 1, Set(ex.sets.map(\.weightKg)).count == 1 else { return n }
        return "\(n) · \(Format.setText(first.reps, first.weightKg))"
    }

    private func act(_ fn: @escaping @Sendable (APIClient) async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = ""
        let api = app.api
        Task {
            defer { busy = false }
            do {
                try await fn(api)
                onChange()
            } catch {
                self.error = todayErrorText(error)
            }
        }
    }
}

/// An aside from the team: a small label, what it says, then its actions, on
/// the raised surface.
struct TeamCarNote<Actions: View>: View {
    let who: String
    let text: String
    let actions: Actions

    init(who: String, text: String, @ViewBuilder actions: () -> Actions) {
        self.who = who
        self.text = text
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text(who).dataLabel()
            Text(text)
                .font(.bodyText)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
            actions
        }
        .padding(.horizontal, Space.s4)
        .padding(.vertical, Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.surfaceRaised, in: .rect(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.line, lineWidth: RuleWidth.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(who)
    }
}

extension TeamCarNote where Actions == EmptyView {
    init(who: String, text: String) {
        self.init(who: who, text: text) { EmptyView() }
    }
}
