import DomestiqueDesign
import SwiftUI

@main
struct DomestiqueApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    init() {
        DomestiqueDesign.registerFonts()
    }

    var body: some Scene {
        WindowGroup {
            AppRoot()
                .environment(delegate.app)
        }
        // The iPad's ⌘ menu: New Workout, Import…, the sections, Back, Ask.
        .commands { AppCommands(app: delegate.app) }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active: delegate.app.becameActive()
            case .background: AppDelegate.scheduleRefresh()
            default: break
            }
        }
    }
}
