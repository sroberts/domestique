import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The evening log: from 18:00 until noon the next day, one tap per thing
/// that might touch the night. Every tap saves. "Nothing tonight" logs a
/// clear evening, which counts; an evening never logged doesn't.
struct EveningCard: View {
    @Environment(AppModel.self) private var app
    let now: Date
    let reload: Int

    @State private var evening: Evening?
    @State private var status: Status = .idle
    /// Saves go one after another, so a quick untick then tick can't land
    /// out of order; a failure rolls back only if no newer tap came since.
    @State private var queue: Task<Void, Never>?
    @State private var seq = 0

    private enum Status { case idle, saving, saved, error }

    private var hour: Int { Calendar.current.component(.hour, from: now) }

    /// Tonight after 18:00, last night before noon.
    private var date: String {
        if hour >= 18 { return localDate(now) }
        if hour < 12, let y = Calendar.current.date(byAdding: .day, value: -1, to: now) { return localDate(y) }
        return ""
    }

    /// Up past midnight it's still tonight; by morning it's last night.
    private var tonight: Bool { hour >= 18 || hour < 4 }

    var body: some View {
        Group {
            if let ev = evening, !date.isEmpty {
                card(ev)
            }
        }
        .task(id: "\(date)/\(reload)") {
            guard !date.isEmpty else {
                evening = nil
                return
            }
            evening = try? await app.api.evening(date: date)
        }
        .sensoryFeedback(.selection, trigger: evening?.items)
    }

    private func card(_ ev: Evening) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Rule(strong: true).padding(.bottom, Space.s2)
            FlowLayout(spacing: Space.s3) {
                Text(tonight ? "Tonight" : "Last night")
                    .font(.bodyStrong)
                    .foregroundStyle(.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(statusText(ev))
                    .font(.smallText)
                    .foregroundStyle(status == .error ? Color.dangerInk : .inkMuted)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Text("Anything that might touch your sleep. Tap what applies.")
                .font(.smallText)
                .foregroundStyle(.inkMuted)
            FlowLayout(spacing: Space.s2) {
                ForEach(ev.choices, id: \.key) { c in
                    EveningChip(label: c.label, on: ev.items.contains(c.key)) { toggle(c.key) }
                }
            }
            // Off while anything is ticked: one stray tap mustn't wipe the evening.
            EveningChip(label: "Nothing \(tonight ? "tonight" : "last night")", on: ev.logged && ev.items.isEmpty) {
                save([], clear: true)
            }
            .disabled(!ev.items.isEmpty)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What's on record for the evening, in words.
    private func statusText(_ ev: Evening) -> String {
        switch status {
        case .saving: return "Saving…"
        case .error: return "Couldn't save. Check the connection."
        case .idle, .saved:
            guard ev.logged else { return "Not logged" }
            if ev.items.isEmpty { return "Logged: nothing" }
            let words = ev.items.map { k in ev.choices.first { $0.key == k }?.label.lowercased() ?? k }
            return "Logged: \(words.joined(separator: ", "))"
        }
    }

    private func toggle(_ key: String) {
        guard let ev = evening else { return }
        save(ev.items.contains(key) ? ev.items.filter { $0 != key } : ev.items + [key])
    }

    /// Untapping the last item doesn't make the evening clear: it goes back
    /// to unknown, since only "Nothing tonight" says nothing happened.
    private func save(_ items: [String], clear: Bool = false) {
        guard let before = evening else { return }
        let unlog = items.isEmpty && !clear
        seq += 1
        let mine = seq
        var next = before
        next.items = items
        next.logged = !unlog
        evening = next
        status = .saving
        let (api, date, previous) = (app.api, date, queue)
        queue = Task {
            await previous?.value
            do {
                if unlog {
                    try await api.clearEvening(date: date)
                } else {
                    try await api.saveEvening(date: date, items: items)
                }
                if mine == seq { status = .saved }
            } catch {
                if mine == seq {
                    evening = before
                    status = .error
                }
            }
        }
    }
}

/// One thing the evening might hold: ticked or not, 44 pt, squared off.
private struct EveningChip: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let label: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s1) {
                if on { Image(systemName: "checkmark").font(.smallStrong) }
                Text(label).font(.smallText)
            }
            .foregroundStyle(on ? Color.bg : .ink)
            .padding(.horizontal, Space.s3)
            .frame(minHeight: Tap.min)
            .background(on ? Color.ink : .bg, in: .rect(cornerRadius: Radius.m))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.m)
                    .strokeBorder(on ? Color.ink : .lineStrong, lineWidth: RuleWidth.hairline)
            )
            .contentShape(.rect(cornerRadius: Radius.m))
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .animation(Motion.state(reduceMotion: reduceMotion), value: on)
    }
}
