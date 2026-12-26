import SwiftUI

/// A window's content: sign-in until a server and token are saved, then
/// the app's sections.
struct AppRoot: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if app.isConfigured {
                MainTabs()
            } else {
                SignInScreen()
            }
        }
        #if os(iOS)
        .environment(app.band)
        #endif
        .appTheme()
        .task { app.start() }
    }
}
