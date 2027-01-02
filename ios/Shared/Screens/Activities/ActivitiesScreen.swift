import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Every ride and lift, newest first (Activities.svelte): a filter by sport,
/// weeks with their totals and load stripe, and older pages on request. A
/// list on iPhone; on iPad and the Mac, a table that sorts by any column.
/// Search narrows what's loaded by name.
struct ActivitiesScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @AppStorage("activities.filter") private var filterRaw = ActivityFilter.all.rawValue
    @State private var model = ActivitiesModel()
    @State private var actions = RowActions()
    @State private var search = ""
    @Environment(\.splitList) private var splitList

    private var filter: ActivityFilter { ActivityFilter(rawValue: filterRaw) ?? .all }

    private var filterBinding: Binding<ActivityFilter> {
        Binding(get: { filter }, set: { filterRaw = $0.rawValue })
    }

    static let filters: [PickerOption<ActivityFilter>] = [
        PickerOption(.all, "All"), PickerOption(.ride, "Rides"), PickerOption(.strength, "Strength"), PickerOption(.other, "Other"),
    ]

    /// A table where there's room for its columns. On the Mac the split's
    /// list column is the table too, its selection driving the detail; on
    /// iPad the list column stays a list, as a touch split expects.
    private var wide: Bool {
        #if os(macOS)
        return true
        #else
        return !splitList && sizeClass == .regular
        #endif
    }

    private var shown: [ActivityRow] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? model.rows : model.rows.filter { $0.name.localizedStandardContains(q) }
    }

    var body: some View {
        Group {
            if wide {
                ActivitiesTable(
                    rows: shown, model: model, actions: actions, selectionOpens: splitList,
                    header: { header }, empty: { emptyOrLoading }, open: open
                )
            } else {
                list
            }
        }
        .background(.bg)
        .navigationTitle("Activities")
        .searchable(text: $search, prompt: "Search by name")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await model.reload(app, filter: filter) }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.loading)
                .help("Refresh activities")
            }
        }
        .task(id: filter) { await model.reload(app, filter: filter) }
        .refreshable { await model.reload(app, filter: filter) }
        .modifier(RowActionsHost(actions: actions, app: app, removed: removed))
    }

    /// A discarded row goes from the list, and its screen closes if it's
    /// open (the Mac's and iPad's detail column).
    private func removed(_ id: String) {
        if let r = model.rows.first(where: { $0.id == id }) { nav.remove(RowActions.route(r)) }
        nav.remove(.activity(id: id))
        model.remove(id)
    }

    /// Pushes a row; in a split, it becomes the detail column's stack.
    private func open(_ route: Route) {
        nav.setPath(splitList ? [route] : nav.path(nav.tab) + [route], for: nav.tab)
    }

    // MARK: Above the rows

    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            RangePicker("Show", selection: filterBinding, options: Self.filters, size: .small, fill: true)
                .frame(maxWidth: wide ? 420 : .infinity)
            if model.auth {
                notice("The server didn't take the token, so this is the last copy saved here.", action: "Sign in again") {
                    nav.open(.settings)
                }
            } else if let stale = model.stale {
                StaleLine("activities", savedAt: stale)
            }
        }
    }

    private func notice(_ text: String, action: String, _ run: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text(text).font(.smallText).foregroundStyle(.ink)
            Button(action, action: run).buttonStyle(.standard)
        }
        .padding(Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
    }

    @ViewBuilder private var emptyOrLoading: some View {
        if !model.loaded {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, Space.s7)
                .accessibilityLabel("Loading activities")
        } else if model.rows.isEmpty {
            if model.auth {
                EmptyState("Sign in again", message: "The server didn't take the token, and nothing is saved on this device yet.") {
                    Button("Open Settings") { nav.open(.settings) }.buttonStyle(.standard)
                }
            } else if model.failed {
                EmptyState("No connection", message: "Domestique can't reach the server, and nothing is saved on this device yet.") {
                    Button("Try again") { Task { await model.reload(app, filter: filter) } }.buttonStyle(.standard)
                }
            } else if filter == .all {
                EmptyState(
                    "No activities yet",
                    message: "Connect Wahoo and Whoop, or import your Strava archive, and every ride and lift lands here on its own."
                ) {
                    Button("Set up imports") { nav.open(.settings) }.buttonStyle(.standard)
                }
            } else {
                EmptyState("Nothing in this filter", message: "Try All to see every activity.") {
                    Button("Show all") { filterRaw = ActivityFilter.all.rawValue }.buttonStyle(.standard)
                }
            }
        } else if shown.isEmpty {
            EmptyState("No matches", message: "Nothing loaded has “\(search)” in its name. Older weeks load from the end of the list.")
        }
    }

    // MARK: iPhone: weeks in a list

    private var list: some View {
        List {
            header
                .plainRow(top: Space.s2)
            if !model.loaded || shown.isEmpty {
                emptyOrLoading
                    .plainRow()
            }
            ForEach(ActivitiesModel.weeks(shown)) { week in
                Section {
                    ForEach(week.rows) { r in
                        RouteLink(RowActions.route(r)) {
                            ActivityRowView(r)
                        }
                        .listRowBackground(Color.bg)
                        .listRowSeparatorTint(.line)
                        .listRowInsets(EdgeInsets(top: 0, leading: Space.gutter, bottom: 0, trailing: Space.gutter))
                        .contextMenu { actions.menu(r, api: app.api, open: open) }
                        .swipeActions(edge: .trailing) {
                            if r.sessionID != nil {
                                Button("Discard", systemImage: "trash") { actions.discarding = r }
                                    .tint(.danger)
                            }
                        }
                    }
                } header: {
                    WeekHeader(week: week)
                }
            }
            if model.next > 0, !model.rows.isEmpty {
                older.plainRow(top: Space.s4)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// The next page: it loads as the end comes into view, or on the button
    /// when that failed.
    @ViewBuilder private var older: some View {
        HStack {
            Spacer()
            if model.loading {
                ProgressView().accessibilityLabel("Loading older activities")
            } else {
                Button("Show older") { Task { await model.more(app, filter: filter) } }
                    .buttonStyle(.standard)
            }
            Spacer()
        }
        .onAppear {
            guard search.isEmpty, model.stale == nil else { return }
            Task { await model.more(app, filter: filter) }
        }
    }
}

/// A week's heading: its name, totals, and the kit stripe of its load.
struct WeekHeader: View {
    let week: ActivitiesModel.Week

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    title
                    Spacer(minLength: Space.s2)
                    totals
                }
                VStack(alignment: .leading, spacing: Space.s1) {
                    title
                    totals
                }
            }
            KitStripe(week.stripe, full: ActivitiesModel.weekFull)
        }
        .padding(.top, Space.s5)
        .padding(.bottom, Space.s1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bg)
        .textCase(nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(week.label), \(week.totals.replacingOccurrences(of: " · ", with: ", "))")
        .accessibilityAddTraits(.isHeader)
    }

    private var title: some View {
        Text(week.label).font(.bodyStrong).foregroundStyle(.ink)
    }

    private var totals: some View {
        Text(week.totals).font(.monoSmall).foregroundStyle(.inkMuted)
    }
}

fileprivate extension View {
    /// A list row that is page content rather than a row: no separator, the
    /// page's background and gutters.
    func plainRow(top: CGFloat = 0) -> some View {
        listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: top, leading: Space.gutter, bottom: 0, trailing: Space.gutter))
    }
}
