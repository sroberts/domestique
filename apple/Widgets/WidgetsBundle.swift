import DomestiqueDesign
import SwiftUI
import WidgetKit

/// The extension's widgets: today's readiness and plan from the App Group
/// snapshot, and the open session's Live Activity.
@main
struct WidgetsBundle: WidgetBundle {
    init() {
        // The extension is its own process: its fonts are registered here.
        DomestiqueDesign.registerFonts()
    }

    var body: some Widget {
        ReadinessWidget()
        PlanWidget()
        SessionLiveActivity()
    }
}
