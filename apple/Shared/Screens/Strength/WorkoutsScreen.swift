import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The workout templates, with planning and logging a workout already done. (S3a)
/// Port of Workouts.svelte: today's plan leads with the one Start, the rest
/// keep the server's order. Swipe right to plan one for today, left to
/// delete; everything is also in each row's context menu.
struct WorkoutsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    @Environment(\.splitList) private var splitList
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    @State private var rows: [TemplateRow] = []
    @State private var planID: String?
    @State private var loaded = false
    @State private var stale: Date?
    @State private var failed = false
    @State private var auth = false
    @State private var active: LocalSession?
    @State private var busy: String?
    @State private var status = ""
    @State private var search = ""
    @State private var deleting: TemplateRow?
    @State private var deletePlanned = ""
    @State private var deleteBusy = false
    @State private var duplicate: DuplicateRequest?
    @State private var started = 0

    /// A phone starts today's plan from the bar in the thumb zone; wider,
    /// the row carries its own Start.
    private var compact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    private var planRow: TemplateRow? { rows.first { $0.id == planID } }

    private var shown: [TemplateRow] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return rows }
        return rows.filter { r in
            r.name.localizedStandardContains(q) || r.exercises.contains { $0.name.localizedStandardContains(q) }
        }
    }

    var body: some View {
        List {
            notices
            if loaded && rows.isEmpty {
                empty
            } else if !rows.isEmpty {
                sections
            }
            if app.showsAsk {
                Section {
                    logDone
                }
                .listRowBackground(Color.bg)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(.bg)
        .frame(maxWidth: PageWidth.list)
        .frame(maxWidth: .infinity)
        .background(.bg)
        .navigationTitle("Workouts")
        .searchable(text: $search, prompt: "Workouts and lifts")
        .refreshable { await load() }
        .onAppear {
            if let flash = WorkoutsFlash.take() { status = flash }
            Task { await load() }
        }
        .onChange(of: nav.path(.workouts).first) {
            // In a split this list stays on screen while the editor beside
            // it saves or deletes, so it never appears again to reload.
            guard splitList else { return }
            if let flash = WorkoutsFlash.take() { status = flash }
            Task { await load() }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New workout", systemImage: "plus") {
                    nav.open(.workout(id: Route.newWorkoutID))
                }
                .keyboardShortcut("n", modifiers: .command)
                .help("New workout")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        .confirmationDialog(
            deleting.map { "Delete \($0.name)?" } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { row in
            Button(deleteClears(row) ? "Delete and clear plan" : "Delete workout", role: .destructive) {
                Task { await delete(row) }
            }
            Button("Keep it", role: .cancel) {}
        } message: { row in
            Text(deleteMessage(row))
        }
        .sheet(item: $duplicate) { d in
            NavigationStack {
                WorkoutEditor(id: Route.newWorkoutID, from: d.id, inSheet: true)
            }
        }
        .sensoryFeedback(.success, trigger: started)
    }

    // MARK: - Sections

    @ViewBuilder private var notices: some View {
        let items = noticeItems
        if !items.isEmpty || !status.isEmpty {
            Section {
                ForEach(items, id: \.self) { text in
                    if text == Self.authText {
                        VStack(alignment: .leading, spacing: Space.s2) {
                            Text(text).font(.smallText).foregroundStyle(.ink)
                            Button("Sign in again") { nav.open(.settings) }.buttonStyle(.standard)
                        }
                        .strengthNotice()
                    } else {
                        Text(text).font(.smallText).foregroundStyle(.ink).strengthNotice()
                    }
                }
                if !status.isEmpty {
                    Text(status)
                        .font(.smallText)
                        .foregroundStyle(.ink)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .listRowBackground(Color.bg)
            .listRowSeparator(.hidden)
        }
    }

    private static let authText = "Your Outpost sign-in has expired."

    private var noticeItems: [String] {
        var out: [String] = []
        if let stale {
            out.append(StaleLine.message("workouts", savedAt: stale, note: "You can start one; editing needs the server."))
        } else if auth {
            out.append(Self.authText)
        }
        if let active {
            out.append("\(active.session.name) is in progress. Finish it before starting another.")
        }
        return out
    }

    @ViewBuilder private var empty: some View {
        Section {
            if failed {
                EmptyState("No connection", message: "Domestique can't reach the server, and no workouts are saved on this device yet.") {
                    Button("Try again") { Task { await load() } }.buttonStyle(.standard)
                }
            } else {
                EmptyState("No workouts yet", message: "Make one here, or ask Claude to write one.") {
                    Button("New workout") { nav.open(.workout(id: Route.newWorkoutID)) }.buttonStyle(.standard)
                }
            }
        }
        .listRowBackground(Color.bg)
        .listRowSeparator(.hidden)
    }

    @ViewBuilder private var sections: some View {
        let list = shown
        if !search.isEmpty {
            if list.isEmpty {
                Section {
                    EmptyState("No workouts match", message: "Try another name, or a lift in it.")
                }
                .listRowBackground(Color.bg)
                .listRowSeparator(.hidden)
            } else {
                Section {
                    ForEach(list) { row($0, hero: false) }
                } header: {
                    heading("Workouts")
                }
            }
        } else {
            Section {
                if let p = planRow {
                    row(p, hero: true)
                } else {
                    Text("Nothing planned today. Swipe a workout right, or open it, to make it today's plan.")
                        .font(.smallText)
                        .foregroundStyle(.inkMuted)
                        .padding(.vertical, Space.s3)
                        .listRowBackground(Color.bg)
                }
            } header: {
                heading("Today's plan")
            }
            let others = list.filter { $0.id != planID }
            if !others.isEmpty {
                Section {
                    ForEach(others) { row($0, hero: false) }
                } header: {
                    heading(planRow != nil ? "Other workouts" : "All workouts")
                }
            }
        }
    }

    private func heading(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text(text)
                .font(.bodyStrong)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
            Rule(strong: true)
        }
        .padding(.top, Space.s4)
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 0, leading: Space.gutter, bottom: 0, trailing: Space.gutter))
    }

    private func row(_ t: TemplateRow, hero: Bool) -> some View {
        WorkoutRow(
            row: t, hero: hero, showsStart: !(hero && compact), busy: busy == t.id,
            canStart: busy == nil && active == nil
        ) {
            Task { await start(t) }
        }
        .listRowBackground(Color.bg)
        .listRowSeparatorTint(.line)
        .listRowInsets(EdgeInsets(top: 0, leading: Space.gutter, bottom: 0, trailing: Space.gutter))
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(t.id == planID ? "Clear plan" : "Plan today", systemImage: t.id == planID ? "calendar.badge.minus" : "calendar.badge.plus") {
                Task { await togglePlan(t) }
            }
            .tint(.graphite)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { askDelete(t) }
        }
        .contextMenu {
            Button("Start \(t.name)", systemImage: "play") { Task { await start(t) } }
                .disabled(busy != nil || active != nil)
            Button("Edit", systemImage: "pencil") { nav.open(.workout(id: t.id)) }
            Button("Duplicate", systemImage: "plus.square.on.square") { duplicate = DuplicateRequest(id: t.id) }
            Button(t.id == planID ? "Clear today's plan" : "Make it today's plan",
                   systemImage: t.id == planID ? "calendar.badge.minus" : "calendar.badge.plus") {
                Task { await togglePlan(t) }
            }
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive) { askDelete(t) }
        }
    }

    private var logDone: some View {
        HStack(spacing: Space.s1) {
            Text("Lifted without the app?")
                .foregroundStyle(.inkMuted)
            Button("Log a finished workout from text") { nav.open(.log) }
                .buttonStyle(.plain)
                .foregroundStyle(.ink)
                .fontWeight(.semibold)
        }
        .font(.smallText)
        .padding(.vertical, Space.s3)
    }

    /// Resume what's running, or on a phone start today's plan.
    @ViewBuilder private var bar: some View {
        if let active {
            Button("Resume \(active.session.name)") { nav.open(.session(id: active.id)) }
                .buttonStyle(.primary)
                .padding(.horizontal, Space.gutter)
                .padding(.vertical, Space.s3)
                .frame(maxWidth: PageWidth.list)
                .frame(maxWidth: .infinity)
                .background(.bg)
                .accessibilityLabel("Session in progress. Resume \(active.session.name)")
        } else if compact, search.isEmpty, let p = planRow {
            Button(busy == p.id ? "Starting…" : "Start \(p.name)") { Task { await start(p) } }
                .buttonStyle(.primary)
                .disabled(busy != nil)
                .padding(.horizontal, Space.gutter)
                .padding(.vertical, Space.s3)
                .background(.bg)
        }
    }

    // MARK: - Loading and actions

    private func load() async {
        active = try? await app.store.activeSession()
        async let t = app.load(Endpoints.templates())
        async let p = app.load(Endpoints.plan(date: localDate()))
        let (templates, plan) = await (t, p)
        if let data = templates.data { rows = data }
        planID = plan.data?.templateID
        stale = templates.stale
        failed = templates.error
        auth = templates.auth
        loaded = true
    }

    private func start(_ t: TemplateRow) async {
        guard busy == nil, active == nil else { return }
        busy = t.id
        defer { busy = nil }
        do {
            let s = try await WorkoutActions.start(t.template, app: app)
            started += 1
            active = s
            nav.open(.session(id: s.id))
        } catch {
            status = "Couldn't start \(t.name). Try again."
            WorkoutActions.say(status)
        }
    }

    private func togglePlan(_ t: TemplateRow) async {
        let date = localDate()
        let was = t.id == planID
        let other = was ? nil : planRow?.name
        do {
            if was {
                try await app.api.clearPlan(date: date)
            } else {
                try await app.api.savePlan(date: date, templateID: t.id)
            }
            planID = was ? nil : t.id
            status = was ? "Today's plan cleared." : other.map { "\(t.name) is today's plan now, in place of \($0)." } ?? "\(t.name) is today's plan."
            // Refresh the offline copy.
            _ = await app.load(Endpoints.plan(date: date))
        } catch {
            status = WorkoutActions.planFailText(error)
        }
        WorkoutActions.say(status)
    }

    private func askDelete(_ t: TemplateRow) {
        deletePlanned = ""
        deleting = t
    }

    private func deleteClears(_ t: TemplateRow) -> Bool {
        !deletePlanned.isEmpty || (stale == nil && t.id == planID)
    }

    private func deleteMessage(_ t: TemplateRow) -> String {
        var m = "Past sessions keep their own copy, so your history stays."
        if !deletePlanned.isEmpty {
            m += " \(deletePlanned) Deleting clears those plans too."
        } else if stale == nil, t.id == planID {
            m += " It's today's plan, so today's plan is cleared too."
        }
        return m
    }

    private func delete(_ t: TemplateRow) async {
        guard !deleteBusy else { return }
        deleteBusy = true
        defer { deleteBusy = false }
        do {
            if let refused = try await WorkoutActions.delete(t.id, clearPlans: deleteClears(t), api: app.api) {
                // Planned on a later day: say so, and ask again.
                deletePlanned = refused
                deleting = t
                return
            }
            rows.removeAll { $0.id == t.id }
            if planID == t.id { planID = nil }
            status = "Deleted \(t.name)."
            _ = await app.load(Endpoints.templates())
        } catch {
            status = WorkoutActions.failText(error)
        }
        WorkoutActions.say(status)
    }
}

/// One workout: its name, its size and shape, when it was last done, and Start.
private struct WorkoutRow: View {
    let row: TemplateRow
    let hero: Bool
    let showsStart: Bool
    let busy: Bool
    let canStart: Bool
    let onStart: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Space.s4) {
            RouteLink(Route.workout(id: row.id)) {
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(row.name)
                        .font(hero ? .screenTitle : .lead)
                        .foregroundStyle(.ink)
                    if hero { figures } else {
                        Text("\(WorkoutPlan.sizeText(row.exercises)) · \(Templates.shapeText(row.exercises))")
                            .font(.monoSmall)
                            .foregroundStyle(.inkMuted)
                    }
                    Text(lifts)
                        .font(.smallText)
                        .foregroundStyle(.inkMuted)
                        .lineLimit(2)
                }
                .padding(.vertical, Space.s3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the workout to edit or plan it")
            if showsStart {
                Button(busy ? "Starting…" : "Start", action: onStart)
                    .buttonStyle(StartButtonStyle(primary: hero))
                    .disabled(!canStart)
                    .accessibilityLabel("Start \(row.name)")
            }
        }
    }

    private var lifts: String {
        let names = row.exercises.prefix(3).map(\.name).joined(separator: ", ")
        let more = row.exercises.count - 3
        return "\(WorkoutActions.lastDoneText(row.lastDoneAt)) · \(names)\(more > 0 ? ", +\(more) more" : "")"
    }

    /// Today's plan: the numbers lead. An AMRAP circuit has no set count:
    /// its rounds come on top; open-ended, the minutes are a floor.
    private var figures: some View {
        let size = WorkoutPlan.sizeOf(row.exercises)
        let amrap = size.cap != 0 ? "AMRAP \(Format.numberText(size.cap)) min" : "AMRAP"
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s4) { figureParts(size, amrap: amrap) }
            VStack(alignment: .leading, spacing: Space.s1) { figureParts(size, amrap: amrap) }
        }
    }

    @ViewBuilder private func figureParts(_ size: PlanSize, amrap: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
            if size.sets != 0 || !size.amrap {
                Text("\(size.sets)").font(.stat).foregroundStyle(.ink)
                Text(size.sets == 1 ? "set" : "sets")
            }
            if size.amrap { Text(size.sets != 0 ? "+ \(amrap)" : amrap) }
        }
        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
            if !size.open { Text("about") }
            Text("\(size.minutes)\(size.open ? "+" : "")").font(.stat).foregroundStyle(.ink)
            Text("min")
        }
        Text(Templates.shapeText(row.exercises)).font(.monoSmall)
    }
}

/// Start in a row: outlined, or the signal fill on today's plan, with the
/// 56 pt floor for sweaty hands.
private struct StartButtonStyle: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        StartBody(primary: primary, configuration: configuration)
    }

    private struct StartBody: View {
        @Environment(\.isEnabled) private var isEnabled
        let primary: Bool
        let configuration: Configuration

        var body: some View {
            let pressed = configuration.isPressed && isEnabled
            configuration.label
                .font(.bodyStrong)
                .foregroundStyle(primary ? Color.onSignal : .ink)
                .padding(.horizontal, Space.s4)
                .frame(minWidth: primary ? 128 : 80, minHeight: Tap.workout)
                .background(primary ? (pressed ? Color.signalPress : .signalFill) : (pressed ? .band : .clear), in: .rect(cornerRadius: Radius.m))
                .overlay {
                    if !primary {
                        RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Color.lineStrong, lineWidth: RuleWidth.hairline)
                    }
                }
                .contentShape(.rect(cornerRadius: Radius.m))
                .opacity(isEnabled ? 1 : 0.4)
        }
    }
}

extension View {
    /// The PWA's .notice: a strong outline around a sentence or two.
    func strengthNotice() -> some View {
        padding(.horizontal, Space.s4)
            .padding(.vertical, Space.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Color.lineStrong, lineWidth: RuleWidth.hairline))
    }
}
