import SwiftUI

/// The Mac's menu bar: the shared commands, the system's sidebar and
/// toolbar items, File › Export… (Settings › Data), and Help linking the docs.
struct DomestiqueCommands: Commands {
    let app: AppModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openURL) private var openURL

    var body: some Commands {
        AppCommands(app: app)
        SidebarCommands()
        ToolbarCommands()
        TextEditingCommands()
        CommandGroup(after: .importExport) {
            Button("Export…") {
                MacSettings.show(.data)
                openSettings()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(!app.isConfigured)
        }
        CommandGroup(replacing: .help) {
            Button("Domestique Help") { openURL(Help.readme) }
            Button("Connecting Whoop and Wahoo") { openURL(Help.connections) }
            Button("Heart Rate for Lifting") { openURL(Help.strengthHR) }
        }
    }
}

/// The project's documentation, on GitHub.
private enum Help {
    static let root = "https://github.com/sroberts/domestique"
    static let readme = URL(string: "\(root)#readme")!
    static let connections = URL(string: "\(root)/blob/main/docs/connections.md")!
    static let strengthHR = URL(string: "\(root)/blob/main/docs/strength-hr.md")!
}
