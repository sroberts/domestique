import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The app's sections: a tab bar on iPhone, a sidebar on iPad and Mac. One
/// per window, each with its own `Navigator`.
struct MainTabs: View {
    @Environment(AppModel.self) private var app
    @State private var nav = Navigator()
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #else
    @Environment(\.openSettings) private var openSettings
    #endif

    /// Sleep and Ask get tabs where there's a sidebar to hold them.
    private var reviewTabs: Bool {
        #if os(macOS)
        true
        #else
        sizeClass == .regular
        #endif
    }

    var body: some View {
        TabView(selection: $nav.tab) {
            tab(.today)
            tab(.workouts)
            tab(.activities)
            tab(.trends)
            tab(.gear)
            if reviewTabs {
                TabSection("Review") {
                    tab(.sleep)
                    if app.showsAsk { tab(.ask) }
                }
            }
            if AppTab.settingsIsTab && reviewTabs { tab(.settings) }
        }
        .tabViewStyle(.sidebarAdaptable)
        // The sidebar draws its labels itself and breaks "Activities"
        // mid-word at accessibility sizes, so the chrome stops growing at
        // the largest standard size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        #if os(iOS)
        // iPad opens on the sidebar, where Review lives; iPhone keeps its bar.
        .defaultAdaptableTabBarPlacement(.sidebar)
        #endif
        .environment(nav)
        .sessionPresenter(nav)
        .fileImportTarget(nav)
        .focusedSceneValue(\.navigator, nav)
        #if os(iOS)
        .sheet(isPresented: $nav.settingsSheet) {
            NavigationStack {
                SettingsScreen()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { nav.settingsSheet = false }
                        }
                    }
            }
        }
        #endif
        .onOpenURL { nav.open(url: $0) }
        .receivesDeepLinks(nav)
        #if DEBUG
        // DOMESTIQUE_DEBUG_OPEN=domestique://… opens a link at launch, for
        // a headless simulator, where `simctl openurl` waits on a prompt.
        .task {
            if let s = ProcessInfo.processInfo.environment["DOMESTIQUE_DEBUG_OPEN"], let url = URL(string: s) {
                nav.open(url: url)
            }
        }
        #endif
        #if DEBUG
        // DOMESTIQUE_DEBUG_ANCHOR=0.6 opens scroll views that far down, for
        // a headless simulator that can't swipe.
        .defaultScrollAnchor(ProcessInfo.processInfo.environment["DOMESTIQUE_DEBUG_ANCHOR"]
            .flatMap(Double.init).map { UnitPoint(x: 0.5, y: $0) })
        #endif
        .onChange(of: [reviewTabs, app.showsAsk], initial: true) { _, v in
            nav.setReviewTabs(v[0], ask: v[1])
        }
        #if os(macOS)
        .onChange(of: nav.settingsRequested) { _, asked in
            guard asked else { return }
            openSettings()
            nav.settingsRequested = false
        }
        #endif
    }

    private func tab(_ t: AppTab) -> some TabContent<AppTab> {
        Tab(value: t) {
            // The content keeps the reader's own size; only the bar and
            // sidebar are capped, below.
            TabRoot(tab: t)
                .id(nav.reloads[t, default: 0])
                .dynamicTypeSize(typeSize)
        } label: {
            Label(t.title, systemImage: t.systemImage)
        }
    }
}

/// One tab: its stack, with every route reachable from it.
private struct TabRoot: View {
    let tab: AppTab
    @Environment(Navigator.self) private var nav
    #if os(iOS)
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showBand = false
    #endif

    /// Workouts and Activities are list and detail side by side where
    /// there's room; the rest, and every tab on iPhone, are one stack.
    private var splits: Bool {
        guard tab == .workouts || tab == .activities else { return false }
        #if os(iOS)
        return sizeClass == .regular
        #else
        return true
        #endif
    }

    /// The list column's width. The Mac's Activities column is the sortable
    /// table, so it takes room for its columns.
    private var listWidth: (min: CGFloat, ideal: CGFloat, max: CGFloat) {
        #if os(macOS)
        if tab == .activities { return (460, 620, 900) }
        #endif
        return (300, 380, 480)
    }

    var body: some View {
        if splits {
            NavigationSplitView {
                root
                    .environment(\.splitList, true)
                    .navigationSplitViewColumnWidth(min: listWidth.min, ideal: listWidth.ideal, max: listWidth.max)
            } detail: {
                // The tab's stack: the row picked is the detail's root (no
                // back button to an empty column), and links inside the
                // detail push above it.
                NavigationStack(path: detailPath) {
                    Group {
                        if let first = nav.path(tab).first {
                            RouteDestination(route: first)
                        } else {
                            SplitPlaceholder(tab: tab)
                        }
                    }
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
                }
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            stack
        }
    }

    /// The tab's stack above the detail's root, the row picked.
    private var detailPath: Binding<[Route]> {
        Binding {
            Array(nav.path(tab).dropFirst())
        } set: { rest in
            nav.setPath(nav.path(tab).prefix(1) + rest, for: tab)
        }
    }

    private var stack: some View {
        NavigationStack(path: nav.binding(tab)) {
            root
                #if os(iOS)
                .toolbar {
                    // No Settings tab on iPhone: every section's root reaches it.
                    if !nav.settingsTab, tab != .settings {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Settings", systemImage: "gearshape") { nav.open(.settings) }
                                .keyboardShortcut(",", modifiers: .command)
                                .help("Settings")
                        }
                    }
                }
                #endif
                .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
        }
        .modifier(SyncInset(shown: tab == .today || tab == .settings) { nav.open(.settings) })
    }

    @ViewBuilder private var root: some View {
        #if os(iOS)
        if tab == .today, app.band != nil {
            // The band's state sits on Today, where the phone is picked up.
            RouteDestination(route: tab.root)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        BandPlate(framed: false) { showBand = true }
                    }
                }
                .sheet(isPresented: $showBand) {
                    NavigationStack {
                        BandStatusView()
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Done") { showBand = false }
                                }
                            }
                    }
                }
        } else {
            RouteDestination(route: tab.root)
        }
        #else
        RouteDestination(route: tab.root)
        #endif
    }
}

/// The sync line under a tab's content, when there's something to say.
private struct SyncInset: ViewModifier {
    let shown: Bool
    let signIn: () -> Void

    func body(content: Content) -> some View {
        if shown {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                SyncStatusLine(signIn: signIn)
            }
        } else {
            content
        }
    }
}
