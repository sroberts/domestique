import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Settings › Wake times, by weekday: tonight's bedtime counts back from
/// tomorrow's. A day left unset uses the usual from recent nights. The
/// pickers only offer 03:00 to 12:59, the server's window, so there's
/// nothing to get wrong by hand.
struct WakeTimesSection: View {
    let model: SettingsModel
    @Environment(AppModel.self) private var app

    /// Set days only; a missing day is "usual".
    @State private var times: [String: Date] = [:]
    @State private var saving = false
    @State private var status: SettingsStatus?
    /// The day the server refused, if it names one.
    @State private var refused: String?

    static let days: [(key: String, name: String)] = [
        ("mon", "Monday"), ("tue", "Tuesday"), ("wed", "Wednesday"), ("thu", "Thursday"),
        ("fri", "Friday"), ("sat", "Saturday"), ("sun", "Sunday"),
    ]
    static let window = ClockText.at(3, 0)...ClockText.at(12, 59)
    /// A newly set day starts here when there's no usual to start from.
    static let fallback = ClockText.at(7, 0)

    var body: some View {
        Section {
            if let w = model.wake?.data {
                ForEach(Self.days, id: \.key) { day in
                    row(day.key, name: day.name, usual: w.usual[day.key])
                }
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        Text(saving ? "Saving…" : "Save wake times")
                        if saving { Spacer(); ProgressView().controlSize(.small) }
                    }
                }
                .disabled(saving || !changed(w))
            } else {
                LoadNote(loaded: model.wake)
            }
        } header: {
            Text("Wake times")
        } footer: {
            VStack(alignment: .leading, spacing: Space.s2) {
                SettingsNote("Today's bedtime counts back from when you get up: Monday is the morning you wake on Monday. Set a time between \(ClockText.local("03:00")) and \(ClockText.local("12:59")), or leave a day on Usual to use your usual from recent nights.")
                if let stale = model.wake?.stale {
                    SettingsNote(StaleLine.message("wake times", savedAt: stale))
                }
                StatusLine(status: status)
            }
        }
        .settingsRows()
        .onChange(of: model.wake?.data, initial: true) { _, w in
            guard let w, !saving else { return }
            times = w.wakeTimes.compactMapValues(ClockText.date)
        }
        .onChange(of: times) { status = nil; refused = nil }
    }

    @ViewBuilder
    private func row(_ key: String, name: String, usual: String?) -> some View {
        if let set = times[key] {
            HStack {
                DatePicker(selection: Binding(get: { set }, set: { times[key] = $0 }), in: Self.window, displayedComponents: .hourAndMinute) {
                    Text(name)
                    if refused == key { Text("Not accepted. Try another time.").font(.smallText).foregroundStyle(.dangerInk) }
                }
                Button {
                    times[key] = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.inkMuted)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Use usual for \(name)")
                .help("Use the usual")
            }
        } else {
            LabeledContent {
                Button(usual.map { "Usual \(ClockText.local($0))" } ?? "Usual") {
                    times[key] = usual.flatMap(ClockText.date).map { min(max($0, Self.window.lowerBound), Self.window.upperBound) } ?? Self.fallback
                }
                .font(.monoBody)
                .buttonStyle(.borderless)
                .accessibilityLabel(usual.map { "Usual, \(ClockText.local($0))" } ?? "Usual")
                .accessibilityHint("Sets a wake time for \(name)")
            } label: {
                Text(name)
            }
        }
    }

    private var payload: [String: String] {
        // Every day, so a day put back to usual is cleared ("").
        Dictionary(uniqueKeysWithValues: Self.days.map { ($0.key, times[$0.key].map(ClockText.text) ?? "") })
    }

    private func changed(_ w: WakeTimes) -> Bool {
        Self.days.contains { (w.wakeTimes[$0.key] ?? "") != (times[$0.key].map(ClockText.text) ?? "") }
    }

    private func save() async {
        saving = true
        status = nil
        refused = nil
        do {
            try await app.api.saveWakeTimes(payload)
            saving = false
            await model.loadWake(app)
            status = .saved()
        } catch {
            saving = false
            // The server names the day it refused ("mon: …").
            if case .http(400, let message, _) = error as? APIError,
               let day = message.split(separator: ":").first.map(String.init),
               Self.days.contains(where: { $0.key == day }) {
                refused = day
                status = .failed("Not saved: 1 day needs fixing.")
            } else {
                status = .failed(SettingsText.failure(error))
            }
        }
    }
}
