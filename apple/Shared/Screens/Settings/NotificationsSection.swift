import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Settings › Notifications: the server's nudges, which Outpost's push
/// service sends to browsers. Each toggle saves at once.
struct NotificationsSection: View {
    let model: SettingsModel
    @Environment(AppModel.self) private var app

    @State private var saving = false
    @State private var status: SettingsStatus?
    /// The evening time being picked, until it's saved.
    @State private var evening: Date?

    static let eveningWindow = ClockText.at(18, 0)...ClockText.at(23, 59)

    var body: some View {
        Section {
            if let n = model.nudges?.data {
                if !n.available {
                    SettingsNote("Notifications go through Outpost, which sends them only with its login gateway on and push set up. Once it is, they can be turned on here.")
                } else {
                    ForEach(Nudges.all, id: \.key) { nudge in
                        Toggle(isOn: Binding(get: { n[keyPath: nudge.key.keyPath] }, set: { on in
                            var next = n
                            next[keyPath: nudge.key.keyPath] = on
                            Task { await save(next) }
                        })) {
                            Text(nudge.label)
                            SettingsNote(nudge.note)
                        }
                        .disabled(saving || model.nudges?.stale != nil)
                        if nudge.key == .evening && n.evening {
                            DatePicker("Send at", selection: Binding(get: {
                                evening ?? ClockText.date(n.eveningAt) ?? ClockText.at(21, 0)
                            }, set: { evening = $0 }), in: Self.eveningWindow, displayedComponents: .hourAndMinute)
                            .disabled(model.nudges?.stale != nil)
                        }
                    }
                }
            } else {
                LoadNote(loaded: model.nudges)
            }
        } header: {
            Text("Browser notifications")
        } footer: {
            VStack(alignment: .leading, spacing: Space.s2) {
                if model.nudges?.data?.available == true {
                    SettingsNote("These reach browsers through Outpost's push service, not this app. Each is off until you turn it on, and goes at most once a day. Turn notifications on for the browser, and allow Domestique, on your Outpost account page.")
                } else {
                    SettingsNote("These reach browsers through Outpost's push service, not this app.")
                }
                if let stale = model.nudges?.stale {
                    SettingsNote(StaleLine.message("notifications", savedAt: stale))
                }
                StatusLine(status: status)
            }
        }
        .settingsRows()
        // The wheel moves through every minute on the way: save where it stops.
        .task(id: evening) {
            guard let evening else { return }
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, var next = model.nudges?.data, ClockText.text(evening) != next.eveningAt else { return }
            next.eveningAt = ClockText.text(evening)
            await save(next)
            self.evening = nil
        }
    }

    /// PUT saves the whole set; on a failure, the server's copy comes back.
    private func save(_ next: NotificationSettings) async {
        saving = true
        status = nil
        // Shown at once; the reload after puts right whatever didn't take.
        if var loaded = model.nudges { loaded.data = next; model.nudges = loaded }
        do {
            try await app.api.saveNotifications(next)
            status = .saved()
        } catch {
            status = .failed(SettingsText.failure(error))
        }
        await model.loadNudges(app)
        saving = false
    }
}
