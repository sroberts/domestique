import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The client ID and secret of the developer app Domestique signs in to a
/// provider with (ProviderCredentials.svelte), and the webhook details. The
/// secret goes up once and never comes back down.
struct ProviderCredentialsRows: View {
    let p: ProviderStatus
    let base: String
    let changed: () async -> Void
    @Environment(AppModel.self) private var app

    @State private var form: CredentialsForm.Mode?
    @State private var busy = false
    @State private var error: String?
    @State private var confirmRemove = false
    @State private var confirmToken = false

    private var name: String { SettingsText.cap(p.provider.rawValue) }
    private var portal: Portal { Portal.of(p.provider) }
    private var webhook: String { "\(base)/v1/webhooks/\(p.provider.rawValue)" }

    var body: some View {
        Group {
            switch p.credentialsFrom {
            case .manifest:
                SettingsNote("App credentials are set in the Outpost manifest. Change them there.")
            case .unset:
                Button("Set up \(name)") { form = .setup }
            default:
                DisclosureGroup {
                    LabeledContent("Client ID") {
                        Text(verbatim: p.clientID ?? "").font(.monoSmall).textSelection(.enabled)
                    }
                    LabeledContent("Secret", value: "Saved")
                    Button("Replace") { form = .replace }
                        .disabled(busy)
                    Button("Remove", role: .destructive) { confirmRemove = true }
                        .disabled(busy)
                        .confirmationDialog("Remove the \(name) app credentials?", isPresented: $confirmRemove, titleVisibility: .visible) {
                            Button("Remove", role: .destructive) { Task { await remove() } }
                        } message: {
                            Text("This also disconnects \(name). Data already imported stays.")
                        }
                } label: {
                    Text("App credentials")
                }
            }

            if p.configured {
                DisclosureGroup {
                    SettingsNote("For updates within seconds, in \(portal.name), \(hookStep).")
                    CopyableValue(label: "Webhook URL", value: webhook)
                    if let token = p.webhookToken, !token.isEmpty {
                        CopyableValue(label: "Token", value: token)
                        Button("New token") { confirmToken = true }
                            .disabled(busy)
                            .confirmationDialog("Make a new webhook token?", isPresented: $confirmToken, titleVisibility: .visible) {
                                Button("New token") { Task { await newToken() } }
                            } message: {
                                Text("Wahoo keeps sending the old one until you paste the new one into its developer portal.")
                            }
                    }
                    SettingsNote("\(name) has to reach this address from the internet; until it can, Domestique checks on a timer.")
                } label: {
                    Text("Webhooks (optional)")
                }
            }

            if let error {
                Text(error).font(.smallText).foregroundStyle(.dangerInk)
            }
        }
        .sheet(item: $form) { mode in
            CredentialsForm(p: p, mode: mode, base: base, webhook: webhook) {
                await changed()
            }
        }
    }

    private var hookStep: String {
        p.provider == .whoop ? "add this webhook URL, model version v2" : "turn on webhooks with this URL and token"
    }

    private func remove() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await app.api.deleteCredentials(p.provider)
            await changed()
        } catch {
            self.error = CredentialsForm.failText(error)
        }
    }

    private func newToken() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await app.api.regenerateWebhookToken(p.provider)
            await changed()
        } catch {
            self.error = CredentialsForm.failText(error)
        }
    }
}

/// Where each provider's developer app is made, and the scopes it needs.
struct Portal {
    var name: String
    var url: URL
    var scopes: String

    static func of(_ p: Provider) -> Portal {
        switch p {
        case .wahoo:
            Portal(name: "the Wahoo developer portal", url: URL(string: "https://developers.wahooligan.com")!,
                   scopes: "user_read, workouts_read, offline_data")
        default:
            Portal(name: "the WHOOP developer dashboard", url: URL(string: "https://developer-dashboard.whoop.com")!,
                   scopes: "offline, read:recovery, read:cycles, read:workout, read:sleep, read:profile, read:body_measurement")
        }
    }
}

/// The sheet that saves a provider's client ID and secret: with the setup
/// steps the first time, without them when replacing.
struct CredentialsForm: View {
    enum Mode: String, Identifiable {
        case setup, replace
        var id: String { rawValue }
    }

    let p: ProviderStatus
    let mode: Mode
    let base: String
    let webhook: String
    let saved: () async -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var clientID = ""
    @State private var secret = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case id, secret }

    private var name: String { SettingsText.cap(p.provider.rawValue) }
    private var portal: Portal { Portal.of(p.provider) }
    private var redirect: String { "\(base)/v1/oauth/\(p.provider.rawValue)/callback" }
    private var ready: Bool {
        !clientID.trimmingCharacters(in: .whitespaces).isEmpty && !secret.isEmpty && clientID.count <= 512 && secret.count <= 512
    }

    var body: some View {
        NavigationStack {
            Form {
                if mode == .setup {
                    Section {
                        step(1) {
                            Text("In \(portal.name), create an app with the scopes:")
                            Text(verbatim: portal.scopes).font(.monoSmall).textSelection(.enabled)
                            Link("Open \(portal.name)", destination: portal.url).font(.smallStrong)
                        }
                        step(2) {
                            Text("Set its redirect URI to this address:")
                            CopyableValue(label: "Redirect URI", value: redirect)
                        }
                        step(3) {
                            Text("Optional, for updates within seconds: \(p.provider == .whoop ? "add this webhook URL, model version v2" : "turn on webhooks with this URL and token").")
                            CopyableValue(label: "Webhook URL", value: webhook)
                            if let token = p.webhookToken, !token.isEmpty {
                                CopyableValue(label: "Token", value: token)
                            }
                        }
                        step(4) { Text("Paste the app's client ID and secret below.") }
                    } header: {
                        Text("To connect \(name), Domestique needs a \(name) developer app of your own")
                    }
                    .settingsRows()
                }

                Section {
                    TextField("Client ID", text: $clientID)
                        .font(.monoBody)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .focused($focus, equals: .id)
                        .submitLabel(.next)
                        .onSubmit { focus = .secret }
                    SecureField("Client secret", text: $secret)
                        .font(.monoBody)
                        .textContentType(.password)
                        .focused($focus, equals: .secret)
                        .onSubmit { if ready { Task { await save() } } }
                } footer: {
                    VStack(alignment: .leading, spacing: Space.s2) {
                        SettingsNote("Saved on the server in a file only Domestique can read. The secret is never shown again.")
                        if let error { Text(error).font(.smallText).foregroundStyle(.dangerInk) }
                    }
                }
                .settingsRows()
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(.bg)
            .navigationTitle(mode == .setup ? "Set up \(name)" : "Replace credentials")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("Save") { Task { await save() } }.disabled(!ready)
                    }
                }
            }
            .interactiveDismissDisabled(busy || !secret.isEmpty)
            .onAppear {
                clientID = p.clientID ?? ""
                if mode == .replace { focus = .id }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 420)
        #endif
    }

    private func step<Content: View>(_ n: Int, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
            Text("\(n).").font(.monoBody).foregroundStyle(.inkMuted).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.s2) { content() }
                .font(.smallText)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(n)")
    }

    private func save() async {
        busy = true
        error = nil
        do {
            try await app.api.saveCredentials(p.provider, clientID: clientID.trimmingCharacters(in: .whitespaces), clientSecret: secret)
            secret = ""
            await saved()
            busy = false
            dismiss()
        } catch {
            busy = false
            self.error = Self.failText(error)
        }
    }

    static func failText(_ error: any Error) -> String {
        switch error as? APIError {
        case .auth, .notConfigured: "The server wants a sign-in. Check the token under Server, then save."
        case .offline: "Couldn't reach the server. Nothing was saved."
        case .http(_, let message, _): SettingsText.sentence(message)
        default: "Couldn't save."
        }
    }
}
