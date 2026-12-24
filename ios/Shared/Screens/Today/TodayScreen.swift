import DomestiqueDesign
import DomestiqueCore
import SwiftUI

/// Today: recovery, the plan, the ride, the evening. (S1)
struct TodayScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav

    var body: some View {
        PlaceholderScreen("Today", message: "Recovery, today's plan and the ride land here.") {
            // On iPhone, Sleep and Ask push from Today; iPad and Mac have tabs.
            if !nav.reviewTabs {
                NavigationLink("Sleep", value: Route.sleep).buttonStyle(.standard)
                if app.showsAsk { NavigationLink("Ask", value: Route.ask).buttonStyle(.standard) }
            }
        }
    }
}
