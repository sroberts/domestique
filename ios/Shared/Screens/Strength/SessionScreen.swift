import DomestiqueDesign
import SwiftUI

/// The live lifting session, set by set. Presented, never pushed. (S3b)
struct SessionScreen: View {
    let id: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlaceholderScreen("Session", message: "The current set, its target and the rest clock.") {
            Button("Close") { dismiss() }.buttonStyle(.standard)
        }
    }
}
