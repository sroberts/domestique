import DomestiqueCore
import DomestiqueDesign
import SwiftUI

extension EnvironmentValues {
    /// The screen is the list column of a two-column split (Workouts and
    /// Activities in regular width): its rows fill the detail column
    /// instead of pushing, and it lays out as a list, not a table.
    @Entry var splitList = false
}

/// A row that opens `route`: a push in a stack, or, in a split's list
/// column, the detail column's whole stack, with the open row marked.
struct RouteLink<Label: View>: View {
    let route: Route
    @ViewBuilder let label: () -> Label

    @Environment(\.splitList) private var split
    @Environment(Navigator.self) private var nav

    init(_ route: Route, @ViewBuilder label: @escaping () -> Label) {
        self.route = route
        self.label = label
    }

    var body: some View {
        if split {
            let open = nav.path(nav.tab).first == route
            Button {
                nav.open(route)
            } label: {
                label()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .rowHover()
            .background(open ? Color.bandActive : .clear)
            .accessibilityAddTraits(open ? .isSelected : [])
        } else {
            NavigationLink(value: route, label: label)
        }
    }
}

/// The detail column before a row is picked.
struct SplitPlaceholder: View {
    let tab: AppTab

    private var message: String {
        tab == .workouts
            ? "Pick a workout to edit it, or start one from the list."
            : "Pick a ride or a session to see it here."
    }

    var body: some View {
        Text(message)
            .font(.bodyText)
            .foregroundStyle(.inkMuted)
            .multilineTextAlignment(.center)
            .padding(Space.gutter)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.bg)
    }
}
