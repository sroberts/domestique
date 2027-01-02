import DomestiqueCore
import Observation
import SwiftUI

/// The live session a window is showing.
struct SessionPresentation: Identifiable, Hashable, Sendable {
    let id: String

    /// The Mac's workout window.
    static let windowID = "session"
}

/// Where one window is looking: its tab, each tab's stack, and the live
/// session. Every way in (a deep link, a widget, an intent, a notification)
/// goes through `open(_:)`, so they all land the same way.
@MainActor @Observable
final class Navigator {
    var tab: AppTab = .today
    /// Each tab's stack above its root.
    private var paths: [AppTab: [Route]] = [:]
    /// The live session, when one is up (full screen on iOS; on the Mac the
    /// presenter hands it to a window and clears this).
    var session: SessionPresentation?
    /// The Mac's Settings window was asked for; the window opens it.
    var settingsRequested = false
    /// Settings as a sheet: the iPhone, whose tab bar holds five.
    var settingsSheet = false
    /// File › Import… was chosen; the window shows its file picker.
    var importRequested = false
    /// Bumped per tab by View › Refresh, to rebuild a root that has no
    /// refresh of its own.
    private(set) var reloads: [AppTab: Int] = [:]

    /// Sleep and Ask have tabs of their own (the iPad and Mac sidebar);
    /// otherwise they push from Today. Set by `MainTabs`.
    private(set) var reviewTabs = false
    private(set) var askTab = false
    /// Settings has a tab (the iPad sidebar); set by `MainTabs`.
    private(set) var settingsTab = false

    func path(_ tab: AppTab) -> [Route] {
        paths[tab] ?? []
    }

    func setPath(_ path: [Route], for tab: AppTab) {
        if paths[tab] ?? [] != path { paths[tab] = path }
    }

    func binding(_ tab: AppTab) -> Binding<[Route]> {
        Binding(get: { self.path(tab) }, set: { self.setPath($0, for: tab) })
    }

    /// Shows `route`: picks its tab, makes it that tab's whole stack, or
    /// presents it if it's a live session.
    func open(_ route: Route) {
        switch route {
        case .session(let id):
            session = SessionPresentation(id: id)
        case .settings where !settingsTab:
            #if os(macOS)
            settingsRequested = true
            #else
            settingsSheet = true
            #endif
        default:
            let (tab, path) = Self.place(route, reviewTabs: reviewTabs, askTab: askTab)
            setPath(path, for: tab)
            if self.tab != tab { self.tab = tab }
        }
    }

    /// Shows `tab` as it was left, stack and all. Sleep and Ask without a
    /// tab of their own open on Today's stack instead.
    func select(_ tab: AppTab) {
        switch tab {
        case .sleep where !reviewTabs, .ask where !(reviewTabs && askTab), .settings where !settingsTab:
            open(tab.root)
        default:
            if self.tab != tab { self.tab = tab }
        }
    }

    /// Takes `route`, and anything above it, off whatever stack shows it:
    /// a deleted thing's screen closes, a split's detail column included,
    /// where it's the root and `dismiss` can't. False if no stack did.
    @discardableResult
    func remove(_ route: Route) -> Bool {
        var found = false
        for tab in AppTab.allCases {
            var p = path(tab)
            guard let i = p.lastIndex(of: route) else { continue }
            p.removeSubrange(i...)
            setPath(p, for: tab)
            found = true
        }
        return found
    }

    /// There's a screen to go back to on the tab showing.
    var canGoBack: Bool { !path(tab).isEmpty }

    /// Go › Back: one screen up the tab showing.
    func back() {
        var p = path(tab)
        guard !p.isEmpty else { return }
        p.removeLast()
        setPath(p, for: tab)
    }

    /// View › Refresh: rebuilds the tab's root, which loads again. Only at
    /// the root, so an editor up the stack keeps what's been typed.
    func reload() {
        guard !canGoBack else { return }
        reloads[tab, default: 0] += 1
    }

    /// Opens a `domestique://` or PWA link. False if it isn't one.
    @discardableResult
    func open(url: URL) -> Bool {
        guard let route = Route(url: url) else { return false }
        open(route)
        return true
    }

    /// The window's layout changed. A Sleep or Ask tab that went away moves
    /// onto Today's stack, so the screen stays put.
    func setReviewTabs(_ on: Bool, ask: Bool) {
        if reviewTabs != on { reviewTabs = on }
        if askTab != ask { askTab = ask }
        let settings = AppTab.settingsIsTab && on
        if settingsTab != settings { settingsTab = settings }
        if tab == .settings && !settings { tab = .today; settingsSheet = true }
        if tab == .sleep && !on { open(.sleep) }
        if tab == .ask && !(on && ask) { open(.ask) }
    }

    /// The tab and stack a route lives in.
    static func place(_ route: Route, reviewTabs: Bool, askTab: Bool) -> (AppTab, [Route]) {
        switch route {
        case .today, .notFound: (.today, [])
        case .sleep: reviewTabs ? (.sleep, []) : (.today, [.sleep])
        case .ask: reviewTabs && askTab ? (.ask, []) : (.today, [.ask])
        case .workouts: (.workouts, [])
        case .workout, .log: (.workouts, [route])
        case .activities: (.activities, [])
        case .activity, .summary: (.activities, [route])
        // Presented, not pushed; here only for completeness.
        case .session: (.today, [route])
        case .trends: (.trends, [])
        case .gear: (.gear, [])
        case .settings: (.settings, [])
        }
    }
}
