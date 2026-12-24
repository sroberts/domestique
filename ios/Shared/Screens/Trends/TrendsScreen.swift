import DomestiqueDesign
import SwiftUI

/// Load, curves and weekly volume over time. (S5)
struct TrendsScreen: View {
    var body: some View {
        PlaceholderScreen("Trends", message: "Fitness, fatigue, power curves and weekly volume.") {
            NavigationLink("Exercise names") { ExerciseAliasesScreen() }.buttonStyle(.standard)
            NavigationLink("Muscle groups") { ExerciseGroupsScreen() }.buttonStyle(.standard)
        }
    }
}
