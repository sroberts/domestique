import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Settings › Server: where this device connects, who it's signed in as,
/// and on an iPhone the band.
struct AccountSection: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            NavigationLink {
                ServerView()
            } label: {
                LabeledContent("Server") {
                    Text(verbatim: app.serverURL?.host() ?? "Not set")
                        .font(.monoBody)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if let me = app.me {
                if me.gateway, let user = me.user {
                    LabeledContent("Signed in to Outpost") {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(user.name.isEmpty ? user.username : user.name)
                            if !user.email.isEmpty { Text(verbatim: user.email).font(.smallText).foregroundStyle(.inkMuted) }
                        }
                    }
                    .accessibilityElement(children: .combine)
                } else if !me.gateway {
                    // A notice like any other: the words carry the warning.
                    VStack(alignment: .leading, spacing: Space.s1) {
                        Text("No sign-in in front of Domestique.").font(.smallStrong).foregroundStyle(.ink)
                        SettingsNote("Anyone who can reach this address can use it. Run it under Outpost with the login gateway on.")
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            #if os(iOS)
            if app.band != nil {
                NavigationLink("Band") { BandStatusView() }
            }
            #endif
        } header: {
            Text("Server")
        }
        .settingsRows()
    }
}
