import DomestiqueCore

/// The app's sections. iPhone shows five in its tab bar, with Settings a
/// toolbar button; the iPad sidebar adds Sleep and Ask under Review and
/// Settings, and the Mac keeps Settings in its own window (⌘,).
enum AppTab: String, CaseIterable, Hashable, Sendable {
    case today, workouts, activities, sleep, trends, gear, ask, settings

    var title: String {
        switch self {
        case .today: "Today"
        case .workouts: "Workouts"
        case .activities: "Activities"
        case .sleep: "Sleep"
        case .trends: "Trends"
        case .gear: "Gear"
        case .ask: "Ask"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .today: "calendar"
        case .workouts: "dumbbell"
        case .activities: "list.bullet"
        case .sleep: "bed.double"
        case .trends: "chart.line.uptrend.xyaxis"
        case .gear: "bicycle"
        case .ask: "text.bubble"
        case .settings: "gearshape"
        }
    }

    /// The screen at the bottom of the tab's stack.
    var root: Route {
        switch self {
        case .today: .today
        case .workouts: .workouts
        case .activities: .activities
        case .sleep: .sleep
        case .trends: .trends
        case .gear: .gear
        case .ask: .ask
        case .settings: .settings
        }
    }

    /// Settings can be a tab on iOS (the iPad sidebar); the Mac has a Settings window.
    static var settingsIsTab: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }
}
