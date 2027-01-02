import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Settings (Settings.svelte): the server, the band, thresholds, wake times,
/// notifications, connections, import and export, heart rate for lifting,
/// and this device's preferences. One grouped form on iPhone and iPad; the
/// Mac's Settings window can show each `SettingsPane` as its own tab.
struct SettingsScreen: View {
    @Environment(AppModel.self) private var app
    @State private var model = SettingsModel()

    var body: some View {
        SettingsForm(model: model, panes: SettingsPane.allCases)
            .navigationTitle("Settings")
            .task { await model.loadAll(app) }
            .refreshable { await model.loadAll(app) }
    }
}

/// The groups Settings falls into: on the Mac, one tab each.
enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    case server, training, notifications, connections, data, preferences

    var id: String { rawValue }

    var title: String {
        switch self {
        case .server: "Server"
        case .training: "Training"
        case .notifications: "Notifications"
        case .connections: "Connections"
        case .data: "Data"
        case .preferences: "Preferences"
        }
    }

    var systemImage: String {
        switch self {
        case .server: "server.rack"
        case .training: "heart"
        case .notifications: "bell"
        case .connections: "link"
        case .data: "tray.and.arrow.down"
        case .preferences: "gearshape"
        }
    }
}

/// The sections of `panes`, in order, as one grouped form.
struct SettingsForm: View {
    let model: SettingsModel
    let panes: [SettingsPane]

    var body: some View {
        Form {
            if let flash = model.flash {
                Section {
                    Text(flash.text)
                        .font(.smallText)
                        .foregroundStyle(flash.ok ? Color.ink : .dangerInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .onAppear { AccessibilityNotification.Announcement(flash.text).post() }
                }
                .settingsRows()
            }
            ForEach(panes) { pane in
                SettingsPaneSections(pane: pane, model: model)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(.bg)
        .font(.bodyText)
        .foregroundStyle(.ink)
        // Switches and pickers in ink: chrome never wears a data colour.
        .tint(.ink)
        .frame(maxWidth: PageWidth.list)
        .frame(maxWidth: .infinity)
        .background(.bg)
    }
}

/// One pane's sections.
struct SettingsPaneSections: View {
    let pane: SettingsPane
    let model: SettingsModel

    var body: some View {
        switch pane {
        case .server: AccountSection()
        case .training:
            ThresholdsSection(model: model)
            WakeTimesSection(model: model)
        case .notifications:
            DeviceNotificationsSection()
            NotificationsSection(model: model)
        case .connections: ConnectionsSection(model: model)
        case .data:
            ImportSection(model: model)
            ExportSection()
            HeartRateSection(model: model)
        case .preferences: PreferencesSection()
        }
    }
}
