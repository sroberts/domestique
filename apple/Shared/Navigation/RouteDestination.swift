import DomestiqueCore
import SwiftUI

/// The screen for a route. Every stack's `navigationDestination` and every
/// tab's root come through here, so a route always means one screen.
struct RouteDestination: View {
    let route: Route

    var body: some View {
        switch route {
        case .today: TodayScreen()
        case .activities: ActivitiesScreen()
        case .activity(let id): ActivityScreen(id: id).id(id)
        case .trends: TrendsScreen()
        case .settings: SettingsScreen()
        case .gear: GearScreen()
        case .session(let id): SessionScreen(id: id).id(id)
        case .summary(let id): SummaryScreen(id: id).id(id)
        case .workouts: WorkoutsScreen()
        case .workout(let id): WorkoutEditor(id: id).id(id)
        case .ask: AskScreen()
        case .sleep: SleepScreen()
        case .log: LogDoneWorkoutScreen()
        case .notFound: PlaceholderScreen("Not found", message: "That link doesn't go anywhere in Domestique.")
        }
    }
}
