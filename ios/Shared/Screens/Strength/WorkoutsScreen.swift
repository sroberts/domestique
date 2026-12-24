import DomestiqueDesign
import DomestiqueCore
import SwiftUI

/// The workout templates, with planning and logging a workout already done. (S3a)
struct WorkoutsScreen: View {
    var body: some View {
        PlaceholderScreen("Workouts", message: "Your workouts, to plan, edit and start.") {
            NavigationLink("New workout", value: Route.workout(id: Route.newWorkoutID)).buttonStyle(.standard)
            NavigationLink("Log a done workout", value: Route.log).buttonStyle(.standard)
        }
    }
}
