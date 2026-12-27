import DomestiqueDesign
import SwiftUI

/// The Mac app: the sections in a sidebar window, Settings in its own
/// window (⌘,), and the live session in a workout window.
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
        WindowGroup {
            AppRoot()
                .environment(app)
                .frame(minWidth: 720, minHeight: 480)
                // Links open in a window that's already up, not a new one.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .defaultSize(width: 1100, height: 760)
        .commands { DomestiqueCommands() }
        .onChange(of: phase) { _, phase in
            if phase == .active { app.becameActive() }
        }

        // One window per session: opening the same id again brings it forward.
        WindowGroup("Workout", id: SessionPresentation.windowID, for: String.self) { $id in
            if let id {
                NavigationStack { SessionScreen(id: id) }
                    .environment(app)
                    .frame(minWidth: 420, minHeight: 560)
            }
        }
        .defaultSize(width: 480, height: 720)

        Settings {
            NavigationStack { SettingsScreen() }
                .environment(app)
                .frame(width: 520, height: 420)
        }
    }
}
