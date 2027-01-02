import DomestiqueDesign
import SwiftUI

/// A screen still to be built: its title and what it will hold. The screen
/// stubs use it until their units fill them in; delete it with the last one.
struct PlaceholderScreen<Actions: View>: View {
    let title: String
    let message: String
    let actions: Actions

    init(_ title: String, message: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        ScrollView {
            EmptyState(title, message: message) { actions }
                .padding(.horizontal, Space.gutter)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bg)
        .navigationTitle(title)
    }
}

extension PlaceholderScreen where Actions == EmptyView {
    init(_ title: String, message: String) {
        self.init(title, message: message) { EmptyView() }
    }
}
