import DomestiqueDesign
import SwiftUI

/// Settings: server, band, thresholds, connections, import and export. (S8)
/// The server and band rows are live already; S8 adds the rest.
struct SettingsScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section {
                NavigationLink("Server") { ServerView() }
                #if os(iOS)
                if app.band != nil { NavigationLink("Band") { BandStatusView() } }
                #endif
            }
            .listRowBackground(Color.surface)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(.bg)
        .navigationTitle("Settings")
    }
}
