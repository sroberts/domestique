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
