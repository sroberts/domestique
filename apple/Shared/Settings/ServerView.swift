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

    /// Flat fields and Domestique's own buttons rather than a grouped Form,
    /// whose system corners run past DESIGN.md's 6 pt: this is the first
    /// screen anyone sees.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s5) {
                if onboarding {
                    VStack(alignment: .leading, spacing: Space.s2) {
                        Text("Connect to Domestique")
                            .font(.screenTitle)
                            .foregroundStyle(.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text("Domestique runs on your own server. Enter its address and an access token to bring your training here.")
                            .font(.bodyText)
                            .foregroundStyle(.inkMuted)
                    }
                }

                VStack(alignment: .leading, spacing: Space.s3) {
                    Text("Server").dataLabel()
                        .accessibilityHidden(true)
                    serverField
                        .accessibilityLabel("Server")
                        .modifier(SignInField())
                    if !server.isEmpty && serverURL == nil {
                        Text("Use an https address, like domestique.example.ts.net")
                            .font(.smallText)
                            .foregroundStyle(.dangerInk)
                    }
                    Text("Token").dataLabel()
                        .padding(.top, Space.s2)
                        .accessibilityHidden(true)
                    SecureField("Token", text: $token, prompt: Text(verbatim: "opat_…"))
                        .font(.monoBody)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .focused($focus, equals: .token)
                        .onSubmit { Task { await check() } }
                        .accessibilityLabel("Token")
                        .modifier(SignInField())
                    Text("Make a token on your Outpost account page, under Access tokens: one per device, limited to Domestique. It stays in this device's Keychain and signs every request. The device must be on the tailnet.")
                        .font(.smallText)
                        .foregroundStyle(.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: Space.s3) {
                    Button(onboarding ? "Continue" : "Save", action: save)
                        .buttonStyle(.primary)
                        .disabled(serverURL == nil || (onboarding && trimmedToken.isEmpty))
                    Button(action: { Task { await check() } }) {
                        HStack(spacing: Space.s2) {
                            Text("Check")
                            if checking { ProgressView().controlSize(.small).accessibilityLabel("Checking") }
                        }
                    }
                    .buttonStyle(.standard)
                    .disabled(checking || serverURL == nil || trimmedToken.isEmpty)
                    switch result {
                    case .idle: EmptyView()
                    case .ok(let text): Text(text).font(.smallText).foregroundStyle(.ink)
                    case .failed(let why): Text(why).font(.smallText).foregroundStyle(.dangerInk)
                    }
                }
            }
            .padding(.horizontal, Space.gutter)
            .padding(.vertical, Space.s5)
            .frame(maxWidth: PageWidth.narrow + Space.gutter * 2, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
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

/// A sign-in field: flat on the surface, a tape-line outline, 6 pt corners,
/// 44 pt tall (DESIGN.md's inputs).
private struct SignInField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .padding(.horizontal, Space.s3)
            .padding(.vertical, Space.s2)
            .frame(minHeight: Tap.min)
            .background(.surface, in: .rect(cornerRadius: Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Color.lineStrong, lineWidth: RuleWidth.hairline))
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
