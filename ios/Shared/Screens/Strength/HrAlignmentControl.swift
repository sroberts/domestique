import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// How heart rate was lined up with the sets, and a way to nudge it
/// (HrAlignment.svelte). The phone's clock and the strap's can disagree; the
/// server estimates the strap's offset from the data, and a hand correction
/// overrides it. Online only: a save that fails says so.
struct HrAlignmentControl: View {
    let sessionID: String
    let alignment: DomestiqueCore.Alignment
    let api: APIClient
    /// After a change is saved, to fetch the re-aligned summary.
    let onChange: () async -> Void

    @State private var open = false
    @State private var busy = false
    @State private var error: String?
    @State private var saved = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            // The text, then the toggle: a link-sized target that wraps with it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    status
                    toggle
                }
                VStack(alignment: .leading, spacing: Space.s1) {
                    status
                    toggle
                }
            }
            if open {
                FlowLayout(spacing: Space.s2) {
                    Button("5 s earlier") { nudge(5000) }
                        .buttonStyle(.standard)
                    Button("5 s later") { nudge(-5000) }
                        .buttonStyle(.standard)
                    if alignment.source == .manual {
                        Button("Automatic") { save(nil) }
                            .buttonStyle(.quiet)
                    }
                }
                .disabled(busy)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Move heart rate against the sets")
                Text("Line the climbs up with the shaded sets: heart rate should rise during each set and fall in the rest after it.")
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let error {
                    Text(error)
                        .font(.smallText)
                        .foregroundStyle(.dangerInk)
                }
            }
        }
        .padding(.top, Space.s3)
        .sensoryFeedback(.success, trigger: saved)
    }

    private var status: some View {
        Text(Self.text(alignment))
            .font(.smallText)
            .foregroundStyle(.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var toggle: some View {
        Button(open ? "Done" : "Adjust") { open.toggle() }
            .buttonStyle(.quiet)
            .accessibilityHint(open ? "Hides the timing controls." : "Shows controls to move heart rate against the sets.")
    }

    /// The alignment in words.
    static func text(_ a: DomestiqueCore.Alignment) -> String {
        let s = Int((Double(abs(a.hrShiftMs)) / 1000).rounded())
        let dir = a.hrShiftMs > 0 ? "earlier" : "later"
        switch a.source {
        case .manual: return s != 0 ? "Heart rate moved \(s) s \(dir) by hand." : "Heart rate left as recorded, set by hand."
        case .auto: return s != 0 ? "Heart rate moved \(s) s \(dir) to line up with your sets." : "Heart rate lines up with your sets."
        default: return "Couldn't check the timing from this session's heart rate."
        }
    }

    /// Move heart rate by a step from wherever it is now.
    private func nudge(_ ms: Int64) {
        save(alignment.hrShiftMs + ms)
    }

    private func save(_ shift: Int64?) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await api.setHRShift(sessionID: sessionID, shiftMs: shift)
                saved += 1
                await onChange()
            } catch {
                self.error = "Couldn't save. This needs the Mac Mini."
            }
        }
    }
}
