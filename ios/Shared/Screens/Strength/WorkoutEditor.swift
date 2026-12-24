import DomestiqueCore
import SwiftUI

/// Edits one workout; `Route.newWorkoutID` makes a new one. (S3a)
struct WorkoutEditor: View {
    let id: String

    var body: some View {
        PlaceholderScreen(id == Route.newWorkoutID ? "New workout" : "Edit workout",
                          message: "Exercises, sets and targets.")
    }
}
