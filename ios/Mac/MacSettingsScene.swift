import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Settings (⌘,): one tab per `SettingsPane`, all reading one
/// `SettingsModel`, so a change in one tab shows in the others without
/// loading again. Each tab opens where it was left.
struct MacSettings: View {
    @Environment(AppModel.self) private var app
    @State private var model = SettingsModel()
    @AppStorage(MacSettings.paneKey) private var pane: SettingsPane = .server

    static let paneKey = "settingsPane"

    /// Opens on `pane` next time the window shows (File › Export… asks for Data).
    static func show(_ pane: SettingsPane) {
        UserDefaults.standard.set(pane.rawValue, forKey: paneKey)
    }

    var body: some View {
        TabView(selection: $pane) {
            ForEach(SettingsPane.allCases) { p in
                Tab(p.title, systemImage: p.systemImage, value: p) {
                    SettingsForm(model: model, panes: [p])
                }
            }
        }
        .frame(width: 620)
        .frame(minHeight: 420, idealHeight: 560)
        .task { await model.loadAll(app) }
        .appTheme()
    }
}
