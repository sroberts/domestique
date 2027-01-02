import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The Mac app: the sections in a sidebar window (as many as you like),
/// Settings in its own window (⌘,), Ask in one of its own (⌘K), and each
/// live session in a workout window.
@main
struct DomestiqueMacApp: App {
    @State private var app: AppModel
    @Environment(\.scenePhase) private var phase

    init() {
        DomestiqueDesign.registerFonts()
        let app = AppModel()
        DeviceServices.start(app)
        _app = State(initialValue: app)
    }

    var body: some Scene {
        WindowGroup("Domestique", id: MainWindow.id) {
            AppRoot()
                .environment(app)
                .frame(minWidth: 760, minHeight: 500)
                // Links open in a window that's already up, not a new one.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .defaultSize(width: 1100, height: 760)
        .commands { DomestiqueCommands(app: app) }
        .onChange(of: phase) { _, phase in
            if phase == .active { app.becameActive() }
        }

        // One window per session: opening the same id again brings it
        // forward, and a session left open comes back at the next launch.
        // Closing it discards nothing: the session stays on this Mac and
        // Today offers Resume.
        WindowGroup("Workout", id: SessionPresentation.windowID, for: String.self) { $id in
            if let id {
                SessionWindow(id: id)
                    .environment(app)
            }
        }
        .defaultSize(width: 480, height: 720)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: [])

        Window("Ask", id: AskWindow.id) {
            NavigationStack { AskScreen() }
                .frame(minWidth: 420, minHeight: 480)
                .environment(app)
                .appTheme()
        }
        .defaultSize(width: 560, height: 680)
        .handlesExternalEvents(matching: [])

        Settings {
            MacSettings()
                .environment(app)
        }
    }
}

/// A workout window: the session, then its summary, with a stack of its
/// own for anything the summary links to.
private struct SessionWindow: View {
    let id: String
    @Environment(AppModel.self) private var app
    @Environment(\.openSettings) private var openSettings
    @State private var nav = Navigator()
    @State private var name: String?

    var body: some View {
        NavigationStack(path: nav.binding(nav.tab)) {
            SessionScreen(id: id)
                .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
        }
        .navigationTitle(name ?? "Workout")
        .frame(minWidth: 420, minHeight: 560)
        .environment(nav)
        .appTheme()
        .task(id: id) { name = try? await app.store.session(id: id)?.session.name }
        .onChange(of: nav.settingsRequested) { _, asked in
            guard asked else { return }
            openSettings()
            nav.settingsRequested = false
        }
    }
}
