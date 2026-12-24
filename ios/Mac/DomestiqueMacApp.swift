import SwiftUI

/// The Mac app. A placeholder window and Settings scene until the shared
/// screens land.
@main
struct DomestiqueMacApp: App {
    var body: some Scene {
        WindowGroup {
            PlaceholderView(text: "Native screens are on the way.")
                .frame(minWidth: 480, minHeight: 320)
        }
        Settings {
            PlaceholderView(text: "Settings are on the way.")
                .frame(width: 420, height: 240)
        }
    }
}

private struct PlaceholderView: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
