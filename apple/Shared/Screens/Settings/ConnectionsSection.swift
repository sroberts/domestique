import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Settings › Connections: Whoop and Wahoo, each its own section, with
/// connect, sync now, disconnect, the developer-app credentials and the
/// webhook details.
struct ConnectionsSection: View {
    let model: SettingsModel
    @Environment(AppModel.self) private var app

    @State private var signIn = ProviderSignIn()
    @State private var connecting: Provider?
    @State private var polling: Task<Void, Never>?
    @State private var confirmDisconnect: Provider?
    /// Why the last action on a provider didn't work, under its section.
    @State private var problem: [Provider: String] = [:]

    static func blurb(_ p: Provider) -> String {
        switch p {
        case .whoop: "Recovery, HRV, resting heart rate, sleep, workout strain and max heart rate. Checked every 30 minutes."
        case .wahoo: "The original FIT file of every ride from your ELEMNT: power, heart rate, cadence, GPS. Checked every 15 minutes."
        case .unknown: ""
        }
    }

    static func name(_ p: Provider) -> String { SettingsText.cap(p.rawValue) }

    var body: some View {
        if let c = model.connections?.data {
            ForEach(c.providers, id: \.provider) { p in
                let first = p.provider == c.providers.first?.provider
                Section {
                    if first, let stale = model.connections?.stale {
                        SettingsNote(StaleLine.message("connections", savedAt: stale))
                    }
                    provider(p, base: model.publicBase(app))
                } header: {
                    // One heading over the providers; each row names its own.
                    if first { Text("Connections") }
                } footer: {
                    if let text = problem[p.provider] {
                        Text(text).font(.smallText).foregroundStyle(.dangerInk)
                    }
                }
                .settingsRows()
            }
        } else {
            Section {
                LoadNote(loaded: model.connections)
            } header: {
                Text("Connections")
            }
            .settingsRows()
        }
    }

    @ViewBuilder
    private func provider(_ p: ProviderStatus, base: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s2) {
                Text(Self.name(p.provider)).font(.bodyStrong).foregroundStyle(.ink)
                stateTag(p)
            }
            SettingsNote(Self.blurb(p.provider))
            if p.connected {
                Text(p.syncing ? "Syncing now…"
                     : p.lastSync > 0 ? "Last synced \(Format.relDay(p.lastSync)) \(Format.time(p.lastSync))"
                     : "Waiting for first sync")
                    .font(.monoSmall)
                    .foregroundStyle(.inkMuted)
                SettingsNote(p.lastWebhook.map { "Webhooks on: last update pushed \(Format.relDay($0)) \(Format.time($0))." }
                             ?? "No webhooks yet, so new data arrives by checking every \(p.provider == .whoop ? 30 : 15) minutes.")
            }
            if let err = p.lastError, !err.isEmpty {
                Text(verbatim: err).font(.monoSmall).foregroundStyle(.dangerInk).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .padding(.vertical, Space.s1)

        if p.connected {
            Button(p.syncing ? "Syncing…" : "Sync now") { Task { await syncNow(p.provider) } }
                .disabled(p.syncing)
            Button("Disconnect", role: .destructive) { confirmDisconnect = p.provider }
                .confirmationDialog(
                    "Disconnect \(Self.name(p.provider))?",
                    isPresented: Binding(get: { confirmDisconnect == p.provider }, set: { if !$0 { confirmDisconnect = nil } }),
                    titleVisibility: .visible
                ) {
                    Button("Disconnect", role: .destructive) { Task { await disconnect(p.provider) } }
                } message: {
                    Text("Data already imported stays.")
                }
        } else if p.configured {
            Button {
                Task { await connect(p.provider) }
            } label: {
                HStack {
                    Text(connecting == p.provider ? "Waiting for \(Self.name(p.provider))…" : "Connect \(Self.name(p.provider))")
                    if connecting == p.provider { Spacer(); ProgressView().controlSize(.small) }
                }
            }
            .disabled(connecting != nil)
        }

        ProviderCredentialsRows(p: p, base: base) { await model.loadConnections(app) }
    }

    /// Plain words until connected; connected is a solid tag, the one state
    /// worth spotting down the list.
    @ViewBuilder
    private func stateTag(_ p: ProviderStatus) -> some View {
        if p.connected {
            Text("Connected")
                .font(.tag)
                .foregroundStyle(.bg)
                .padding(.horizontal, Space.s1 + 2)
                .background(.ink, in: .rect(cornerRadius: Radius.s))
        } else {
            Text(p.configured ? "Not connected" : "Not set up")
                .font(.tag)
                .foregroundStyle(.inkMuted)
        }
    }

    // MARK: - Actions

    private func syncNow(_ p: Provider) async {
        problem[p] = nil
        do {
            try await app.api.syncNow(p)
        } catch {
            problem[p] = SettingsText.failure(error, verb: "sync")
            return
        }
        // The sync runs in the background; show it under way, then done.
        try? await Task.sleep(for: .milliseconds(1500))
        await model.loadConnections(app)
    }

    private func disconnect(_ p: Provider) async {
        problem[p] = nil
        do {
            try await app.api.disconnect(p)
        } catch {
            problem[p] = SettingsText.failure(error, verb: "disconnect")
        }
        await model.loadConnections(app)
    }

    /// The provider's sign-in, then a poll every 2 s until it's connected
    /// (or five minutes pass, or the sheet is closed).
    private func connect(_ p: Provider) async {
        problem[p] = nil
        let url: URL
        do {
            url = try await app.api.oauthStart(p)
        } catch {
            problem[p] = SettingsText.failure(error, verb: "connect")
            return
        }
        connecting = p
        let started = signIn.start(url) {
            // Closed by hand: one more look, in case it connected anyway.
            guard connecting == p else { return }
            stopConnecting()
            Task { await model.loadConnections(app) }
        }
        guard started else {
            connecting = nil
            problem[p] = "Couldn't open \(Self.name(p))'s sign-in."
            return
        }
        polling?.cancel()
        polling = Task {
            let deadline = Date.now.addingTimeInterval(300)
            while !Task.isCancelled, Date.now < deadline {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                guard let c = try? await app.api.connections() else { continue }
                if c.providers.first(where: { $0.provider == p })?.connected == true {
                    model.connections = Loaded(data: c)
                    model.flash = .init(ok: true, text: "\(Self.name(p)) connected. The first sync is running now.")
                    stopConnecting()
                    return
                }
            }
            if !Task.isCancelled { stopConnecting() }
        }
    }

    private func stopConnecting() {
        connecting = nil
        polling?.cancel()
        polling = nil
        signIn.cancel()
    }
}
