import SwiftUI

/// The Server screen: address and token, with a check that they work. (The
/// web app has its own Settings tab; this is the native side.)
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(BandModel.self) private var band
    @Environment(\.dismiss) private var dismiss

    @State private var server = ""
    @State private var token = ""
    @State private var result: Result = .idle
    @State private var testing = false
    @FocusState private var focus: Field?

    private enum Field { case server, token }

    enum Result: Equatable {
        case idle, ok
        case failed(String)
    }

    var body: some View {
        Form {
            Section {
                TextField("Server", text: $server, prompt: Text(verbatim: "https://domestique.example"))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: .server)
                    .onSubmit { focus = .token }
                SecureField("Token", text: $token, prompt: Text(verbatim: "opat_…"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .focused($focus, equals: .token)
            } header: {
                Text("Server")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let url = AppSettings.normalize(server) {
                        if !AppBound.contains(url) {
                            Text("This address opens online only. To open it offline too, set DOMESTIQUE_HOST = \(url.host() ?? "") in ios/Local.xcconfig and build again.")
                        }
                    } else {
                        Text("Use an https address, like domestique.example.ts.net")
                    }
                    Text("The token stays in this phone's Keychain. It's used only to upload band data, and the web view never sees it. The phone must be on the tailnet.")
                }
            }
            .listRowBackground(Color.surface)

            Section {
                Button("Save", action: save)
                    .disabled(AppSettings.normalize(server) == nil)
                Button(action: { Task { await test() } }) {
                    HStack {
                        Text("Test connection")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(testing || AppSettings.normalize(server) == nil || token.isEmpty)
            } footer: {
                switch result {
                case .idle: EmptyView()
                case .ok: Text("Connected").foregroundStyle(Color.ink)
                case .failed(let why): Text(why).foregroundStyle(Color.danger)
                }
            }
            .listRowBackground(Color.surface)
        }
        .scrollContentBackground(.hidden)
        .background(Color.bg)
        .navigationTitle("Server")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            server = settings.serverURL?.absoluteString ?? ""
            token = TokenStore.read() ?? ""
        }
    }

    private func save() {
        guard AppSettings.normalize(server) != nil else { return }
        // The token first: a server saved without its token would send the
        // phone to a page it can't upload to.
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { TokenStore.delete() } else {
            do { try TokenStore.save(t) } catch {
                result = .failed("Couldn't save the token. \(error.localizedDescription).")
                return
            }
        }
        guard settings.save(server) else { return }
        band.upload()
        dismiss()
    }

    private func test() async {
        guard let base = AppSettings.normalize(server) else { return }
        testing = true
        defer { testing = false }
        var req = URLRequest(url: base.appending(path: "v1/athlete"))
        req.timeoutInterval = 15
        req.setValue("Bearer \(token.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        do {
            let (_, response) = try await NoRedirectSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { result = .failed("No answer"); return }
            switch http.statusCode {
            case 200: result = .ok
            case 301, 302, 303, 307, 308, 401: result = .failed("Token not accepted")
            default: result = .failed("Server answered \(http.statusCode)")
            }
        } catch is URLError {
            result = .failed("Couldn't reach Domestique. Check that the phone is on the tailnet.")
        } catch {
            result = .failed(error.localizedDescription)
        }
    }
}
