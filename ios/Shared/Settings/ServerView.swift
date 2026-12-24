import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The server's address and the access token, with a check that they work.
/// The sign-in screen at first launch, and Settings › Server after.
struct ServerView: View {
    /// First launch: there's nothing to go back to, and saving is the way in.
    var onboarding = false

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var server = ""
    @State private var token = ""
    @State private var result: Result = .idle
    @State private var checking = false
    @FocusState private var focus: Field?

    private enum Field { case server, token }

    enum Result: Equatable {
        case idle
        case ok(String)
        case failed(String)
    }

    private var serverURL: URL? { AppSettings.normalize(server) }
    private var trimmedToken: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            if onboarding {
                Section {
                    VStack(alignment: .leading, spacing: Space.s2) {
                        Text("Connect to Domestique")
                            .font(.screenTitle)
                            .foregroundStyle(.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text("Domestique runs on your own server. Enter its address and an access token to bring your training here.")
                            .font(.bodyText)
                            .foregroundStyle(.inkMuted)
                    }
                    .padding(.vertical, Space.s2)
                }
                .listRowBackground(Color.clear)
            }

            Section {
                serverField
                SecureField("Token", text: $token, prompt: Text(verbatim: "opat_…"))
                    .font(.monoBody)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .focused($focus, equals: .token)
                    .onSubmit { Task { await check() } }
            } header: {
                Text("Server")
            } footer: {
                VStack(alignment: .leading, spacing: Space.s2) {
                    if !server.isEmpty && serverURL == nil {
                        Text("Use an https address, like domestique.example.ts.net")
                    }
                    Text("Make a token on the server with `outpost token create`. It stays in this device's Keychain and signs every request to Domestique. The device must be on the tailnet.")
                }
            }
            .listRowBackground(Color.surface)

            Section {
                Button(action: { Task { await check() } }) {
                    HStack {
                        Text("Check")
                        Spacer()
                        if checking { ProgressView().accessibilityLabel("Checking") }
                    }
                }
                .disabled(checking || serverURL == nil || trimmedToken.isEmpty)
                Button(onboarding ? "Continue" : "Save", action: save)
                    .disabled(serverURL == nil || (onboarding && trimmedToken.isEmpty))
            } footer: {
                switch result {
                case .idle: EmptyView()
                case .ok(let text): Text(text).foregroundStyle(.ink)
                case .failed(let why): Text(why).foregroundStyle(.dangerInk)
                }
            }
            .listRowBackground(Color.surface)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(.bg)
        .navigationTitle(onboarding ? "Sign in" : "Server")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            server = app.serverURL?.absoluteString ?? ""
            token = TokenStore.read() ?? ""
        }
        .onChange(of: server) { result = .idle }
        .onChange(of: token) { result = .idle }
    }

    private var serverField: some View {
        TextField("Server", text: $server, prompt: Text(verbatim: "https://domestique.example.ts.net"))
            .autocorrectionDisabled()
            #if os(iOS)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .textContentType(.URL)
            #endif
            .submitLabel(.next)
            .focused($focus, equals: .server)
            .onSubmit { focus = .token }
    }

    private func save() {
        guard let url = serverURL else { return }
        do {
            try app.signIn(server: url, token: token)
        } catch {
            result = .failed("Couldn't save the token. \(error.localizedDescription).")
            return
        }
        if !onboarding { dismiss() }
    }

    private func check() async {
        guard let url = serverURL, !trimmedToken.isEmpty else { return }
        checking = true
        defer { checking = false }
        switch await app.check(server: url, token: trimmedToken) {
        case .ok(let me):
            result = .ok(me.user.map { "Connected as \($0.name.isEmpty ? $0.username : $0.name)" } ?? "Connected")
        case .failed(let why):
            result = .failed(why)
        }
    }
}

/// First launch: sign in before anything else.
struct SignInScreen: View {
    var body: some View {
        NavigationStack {
            ServerView(onboarding: true)
                .frame(maxWidth: PageWidth.narrow)
                .frame(maxWidth: .infinity)
                .background(.bg)
        }
    }
}
