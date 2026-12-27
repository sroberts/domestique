import DomestiqueCore
import SwiftUI

extension FocusedValues {
    /// The key window's navigator, for the menu bar (and the iPad's ⌘ menu).
    @Entry var navigator: Navigator?
}

/// Menu commands both the Mac and the iPad have: File › New Workout and
/// Import…, View › a section each (⌘1–⌘6) and Refresh, Go › Back and Ask.
/// They act on the key window; with none up, a link opens one.
struct AppCommands: Commands {
    let app: AppModel
    @FocusedValue(\.navigator) private var nav
    @Environment(\.openURL) private var openURL
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    /// The sections with a number, in sidebar order.
    static let numbered: [AppTab] = [.today, .workouts, .activities, .trends, .gear, .sleep]

    var body: some Commands {
        #if os(macOS)
        CommandGroup(replacing: .newItem) {
            newWorkout
            Button("New Window") { openWindow(id: MainWindow.id) }
                .keyboardShortcut("n", modifiers: [.command, .option])
        }
        #else
        CommandGroup(after: .newItem) { newWorkout }
        #endif
        CommandGroup(before: .importExport) {
            Button("Import…") { nav?.importRequested = true }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(nav == nil || !app.isConfigured)
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Log a Done Workout…") { go(.log) }
                .disabled(!app.isConfigured)
            Button("Sync Now") { app.engine.kick() }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(!app.isConfigured)
        }
        CommandGroup(before: .sidebar) {
            ForEach(Array(Self.numbered.enumerated()), id: \.element) { i, tab in
                Button(tab.title) { select(tab) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
                    .disabled(!app.isConfigured)
            }
            Divider()
            // A screen's own Refresh, where it has one, answers ⌘R first.
            Button("Refresh") { nav?.reload() }
                .keyboardShortcut("r")
                .disabled(nav == nil || nav?.canGoBack == true)
            Divider()
        }
        CommandMenu("Go") {
            Button("Back") { nav?.back() }
                .keyboardShortcut("[")
                .disabled(nav?.canGoBack != true)
            Divider()
            Button("Ask…") { ask() }
                .keyboardShortcut("k")
                .disabled(!app.showsAsk)
        }
    }

    private var newWorkout: some View {
        Button("New Workout") { go(.workout(id: Route.newWorkoutID)) }
            .keyboardShortcut("n")
            .disabled(!app.isConfigured)
    }

    /// Opens `route` in the key window, or in a window the link brings up.
    private func go(_ route: Route) {
        if let nav { nav.open(route) } else { openURL(route.url) }
    }

    private func select(_ tab: AppTab) {
        if let nav { nav.select(tab) } else { openURL(tab.root.url) }
    }

    private func ask() {
        #if os(macOS)
        openWindow(id: AskWindow.id)
        #else
        go(.ask)
        #endif
    }
}

/// The ids the Mac's scenes are opened by.
enum MainWindow {
    static let id = "main"
}

enum AskWindow {
    static let id = "ask"
}
