import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// What a row offers from its context menu or swipe: open it, export its
/// merged file, or discard a lifting session. Rides have no delete on the
/// server: every recording behind one is kept, so there's nothing to offer.
@MainActor @Observable
final class RowActions {
    /// A file downloaded and waiting for the save sheet or panel.
    var file: URL?
    var saving: Bool {
        get { file != nil }
        set { if !newValue { discardFile() } }
    }
    private(set) var exporting: String?
    var problem: String?
    private(set) var problemTitle = "Couldn't export"
    /// The session row waiting on the confirming tap.
    var discarding: ActivityRow?

    /// Where a tap on the row goes: a lifting session's summary, else the
    /// activity (as ActivityRow.svelte's link).
    static func route(_ r: ActivityRow) -> Route {
        if let sid = r.sessionID { .summary(id: sid) } else { .activity(id: r.id) }
    }

    /// Lifting sessions export from their summary, with the sets.
    static func exportable(_ r: ActivityRow) -> Bool { r.sessionID == nil }

    func export(_ r: ActivityRow, _ format: ExportFormat, api: APIClient) {
        guard exporting == nil else { return }
        exporting = r.id
        Task {
            defer { exporting = nil }
            problemTitle = "Couldn't export"
            do {
                file = try await api.exportActivity(id: r.id, format: format)
            } catch {
                problem = switch error as? APIError {
                case .offline: "No connection to the server. Try again when it's reachable."
                case .auth: "The server wants a sign-in. Check the token in Settings."
                case .http(_, let message, _) where !message.isEmpty: message
                default: "The server couldn't make that file."
                }
            }
        }
    }

    /// Discards a lifting session on this device now and on the server when
    /// the queue drains, as the summary's Discard does.
    func discard(_ r: ActivityRow, app: AppModel, then: (String) -> Void) async {
        guard let sid = r.sessionID else { return }
        do {
            try await app.store.discardSession(id: sid)
            app.engine.kick()
            then(r.id)
        } catch {
            problemTitle = "Couldn't discard it"
            problem = "This device couldn't save that: \(error.localizedDescription)"
        }
    }

    private func discardFile() {
        if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        file = nil
    }

    /// The context menu's items for one row.
    @ViewBuilder
    func menu(_ r: ActivityRow, api: APIClient, open: @escaping (Route) -> Void) -> some View {
        Button("Open", systemImage: "arrow.forward") { open(Self.route(r)) }
        if r.sessionID != nil {
            Button("Open the activity", systemImage: "list.bullet.rectangle") { open(.activity(id: r.id)) }
        }
        if Self.exportable(r) {
            Divider()
            Button("Export FIT file", systemImage: "square.and.arrow.up") { self.export(r, .fit, api: api) }
            Button("Export CSV", systemImage: "tablecells") { self.export(r, .csv, api: api) }
        }
        if r.sessionID != nil {
            Divider()
            Button("Discard session…", systemImage: "trash", role: .destructive) { self.discarding = r }
        }
    }
}

/// Hosts what the row actions present: the save sheet, the confirming
/// dialog and any error.
struct RowActionsHost: ViewModifier {
    @Bindable var actions: RowActions
    let app: AppModel
    let removed: (String) -> Void

    func body(content: Content) -> some View {
        content
            .fileMover(isPresented: $actions.saving, file: actions.file) { _ in
                actions.saving = false
            }
            .confirmationDialog(
                "Discard \(actions.discarding?.name ?? "this session")?",
                isPresented: Binding(get: { actions.discarding != nil }, set: { if !$0 { actions.discarding = nil } }),
                titleVisibility: .visible, presenting: actions.discarding
            ) { r in
                Button("Discard session", role: .destructive) {
                    Task { await actions.discard(r, app: app, then: removed) }
                }
                Button("Keep it", role: .cancel) {}
            } message: { _ in
                Text("It goes from history and training load on every device.")
            }
            .alert(actions.problemTitle, isPresented: Binding(get: { actions.problem != nil }, set: { if !$0 { actions.problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(actions.problem ?? "")
            }
    }
}
