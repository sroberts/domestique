import SwiftUI

@main
struct DomestiqueApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase
    @State private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(delegate.model)
        }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active: Task { await delegate.model.sync(.foreground) }
            case .background: AppDelegate.scheduleRefresh()
            default: break
            }
        }
    }
}
