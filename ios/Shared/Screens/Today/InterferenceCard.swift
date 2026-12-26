import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// A leg day and a hard ride too close together: what the server saw, and a
/// day to move one of them to. Moving keeps the plan the same plan.
struct InterferenceCard: View {
    @Environment(AppModel.self) private var app
    let it: Interference
    let onMoved: () -> Void

    @State private var busy = false
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            TeamCarNote(who: "Legs and the bike", text: it.text) {
                if let m = it.move {
                    let what = m.kind == .ride ? "ride" : "leg day"
                    Button(busy ? "Moving…" : "Move the \(what) to \(Format.day(Rides.dateMs(m.to)))") { move(m) }
                        .buttonStyle(.standard)
                        .disabled(busy)
                }
            }
            if !error.isEmpty {
                Text(error).font(.smallText).foregroundStyle(.dangerInk)
            }
        }
    }

    private func move(_ m: PlanMove) {
        guard !busy else { return }
        busy = true
        error = ""
        let api = app.api
        Task {
            defer { busy = false }
            do {
                if m.kind == .ride {
                    try await api.moveRidePlan(from: m.from, to: m.to)
                } else {
                    try await api.movePlan(from: m.from, to: m.to)
                }
                onMoved()
            } catch APIError.offline {
                self.error = "No connection. Try again when you can reach the Mac Mini."
            } catch {
                self.error = todayErrorText(error, offline: "Couldn't move it. Try again.")
            }
        }
    }
}
