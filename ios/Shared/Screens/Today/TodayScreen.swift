import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Today: the call for the day on its recovery slab, the body's numbers,
/// the plan and the ride, the evening, then load and the latest workouts.
/// One action at the bottom: Start, Resume or the summary. Port of
/// Today.svelte.
struct TodayScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    @State private var model = TodayModel()
    @State private var now = Date()
    /// Bumped on every refresh so the cards that load their own data reload.
    @State private var reload = 0
    @State private var slow = false
    @State private var rideSheet: RideSheetRequest?
    @State private var rateOpen = false

    /// The page across two columns: a portrait iPad and up, and the Mac.
    private var wide: Bool {
        #if os(macOS)
        true
        #else
        sizeClass == .regular
        #endif
    }

    /// Late in the evening a session is unlikely: Start leaves the bottom bar
    /// for a quiet button by the plan, so the night's log is the one task.
    private var startInline: Bool {
        Calendar.current.component(.hour, from: now) >= 21 && model.active == nil && model.doneToday == nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s4) {
                notices
                content
            }
            .padding(.horizontal, Space.gutter)
            .padding(.bottom, Space.s6)
            .frame(maxWidth: wide ? PageWidth.wide : PageWidth.narrow, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(.bg)
        .navigationTitle("Today")
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
        .refreshable { await refresh() }
        .task { await refresh() }
        .task {
            // The loading line only after a beat, so a quick load doesn't flash it.
            try? await Task.sleep(for: .milliseconds(400))
            slow = true
        }
        .task {
            // The clock moves on while Today is open: bedtime, the evening
            // log, and Start stepping back at 21:00.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                now = Date()
            }
        }
        .onDisappear { model.stop() }
        .onChange(of: nav.session) { _, s in
            // Back from a session: Resume, Start or the summary may have changed.
            if s == nil { Task { await refresh() } }
        }
        .onChange(of: app.observers.endings) {
            // A session ended in its own window (the Mac): Resume is stale.
            Task { await refresh() }
        }
        .sheet(item: $rideSheet) { r in
            RideSheet(r, planned: model.planned) { msg in
                model.note = msg
                Task { await refresh() }
            }
        }
        .sensoryFeedback(.impact, trigger: model.starting) { _, new in new }
    }

    private func refresh() async {
        now = Date()
        reload += 1
        await model.refresh(app)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if app.showsAsk && !nav.askTab {
            ToolbarItem(placement: .primaryAction) {
                AskLink { q in
                    AskConversation.shared.prefill(q)
                    nav.open(.ask)
                }
            }
        }
        #if os(macOS)
        ToolbarItem(placement: .automatic) {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await refresh() } }
                .keyboardShortcut("r", modifiers: .command)
                .help("Refresh today")
        }
        #endif
    }

    // MARK: - Notices

    @ViewBuilder private var notices: some View {
        switch model.phase {
        case .stale(let at):
            StaleLine("today", savedAt: at)
        case .auth:
            HStack(spacing: Space.s3) {
                Text("Your Outpost sign-in has expired.")
                    .font(.smallText).foregroundStyle(.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Sign in again") { nav.open(.settings) }.buttonStyle(.standard)
            }
            .padding(.horizontal, Space.s4)
            .padding(.vertical, Space.s3)
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
        default:
            EmptyView()
        }
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        if let today = model.today {
            page(today)
        } else if model.phase == .loading {
            if slow {
                HStack(spacing: Space.s2) {
                    ProgressView()
                    Text("Loading today…").font(.bodyText).foregroundStyle(.inkMuted)
                }
                .padding(.top, Space.s6)
            }
        } else if model.phase == .none {
            EmptyState(
                "No connection",
                message: "Domestique can't reach the server and has nothing saved for today yet. Sessions you start still log on this device and sync later."
            ) {
                Button("Try again") { Task { await refresh() } }.buttonStyle(.standard)
            }
        }
    }

    private func page(_ today: Today) -> some View {
        let side = model.sideEmpty(now: now) ? nil : sideColumn(today)
        return VStack(alignment: .leading, spacing: Space.s4) {
            // The morning's read, across the page on wide screens.
            TodayCallSlab(today: today, wide: wide)
            if today.runDown == true {
                RunDownCard(date: model.date) { Task { await refresh() } }
            }
            VitalsRow(today: today) { nav.open(.sleep) }
            if wide, let side {
                HStack(alignment: .top, spacing: Space.s7) {
                    mainColumn(today)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(1.1)
                    side
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                mainColumn(today)
                    .frame(maxWidth: wide ? PageWidth.list : .infinity, alignment: .leading)
                if let side { side }
            }
        }
    }

    /// The plan, the ride, the evening and what's coming up.
    private func mainColumn(_ today: Today) -> some View {
        VStack(alignment: .leading, spacing: Space.s5) {
            BedtimeCard(now: now, reload: reload) { nav.open(.sleep) }
            EveningCard(now: now, reload: reload)
            if let plan = today.plan {
                PlanSection(
                    plan: plan, date: model.date, ease: today.ease, eased: today.eased == true, done: model.doneToday != nil,
                    startInline: startInline, starting: model.starting,
                    change: { nav.open(.workouts) },
                    start: { Task { await model.start(app, nav: nav) } },
                    changed: { Task { await refresh() } }
                )
            } else if today.ride == nil {
                EmptyPlanSection(chooseWorkout: { nav.open(.workouts) }, planRide: { openRide(date: model.date) })
            }
            if let ride = today.ride {
                RideSection(ride: ride) { openRide(ride.plan) }
                if today.plan == nil {
                    HStack(spacing: Space.s1) {
                        Text("No lift planned.").font(.smallText).foregroundStyle(.inkMuted)
                        Button("Choose a workout") { nav.open(.workouts) }.buttonStyle(.quiet)
                    }
                }
            }
            if let it = today.interference, !model.isStale {
                InterferenceCard(it: it) { Task { await refresh() } }
            }
            if !model.note.isEmpty {
                Text(model.note)
                    .font(.smallText)
                    .foregroundStyle(.ink)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            // After the plan: the check-in can run to 16 choices, and the plan comes first.
            if let p = today.checkin, !model.isStale, !model.checkInLater(now: now) {
                checkIn(p)
            }
            upcoming(today)
        }
    }

    @ViewBuilder private func upcoming(_ today: Today) -> some View {
        let next = model.upcoming
        let firstDay = today.ride != nil ? Rides.addDays(model.date, 1) : model.date
        if !next.isEmpty {
            UpcomingRides(
                rides: next, plan: { openRide(date: firstDay) }, open: { openRide($0) },
                remove: { p in Task { await removeRide(p) } }
            )
        } else if today.plan != nil || today.ride != nil {
            // Nothing coming up: one line, not an empty section.
            HStack(spacing: Space.s1) {
                Text("No rides coming up.").font(.smallText).foregroundStyle(.inkMuted)
                Button("Plan a ride") { openRide(date: firstDay) }.buttonStyle(.quiet)
            }
        }
    }

    /// Load, the latest workouts, a check-in that can wait, and gear that's due.
    private func sideColumn(_ today: Today) -> some View {
        VStack(alignment: .leading, spacing: Space.s5) {
            if model.hasLoad || today.steps != nil {
                LoadSection(today: today) { nav.open(.trends) }
            }
            if !today.latest.isEmpty {
                latest(today.latest)
            }
            if let p = today.checkin, !model.isStale, model.checkInLater(now: now) {
                if rateOpen {
                    checkIn(p)
                } else {
                    rateRow(p)
                }
            }
            GearReminderRow(reload: reload) { nav.open(.gear) }
        }
    }

    private func latest(_ rows: [ActivityRow]) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            SectionHead("Latest") {
                Button {
                    nav.open(.activities)
                } label: {
                    HStack(spacing: Space.s1) {
                        Text("All activities")
                        Image(systemName: "chevron.right").font(.smallStrong)
                    }
                }
                .buttonStyle(.quiet)
            }
            VStack(spacing: 0) {
                ForEach(rows.prefix(3)) { a in
                    NavigationLink(value: Self.route(a)) {
                        ActivityRowView(a)
                            .padding(.vertical, Space.s3)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .rowHover()
                    Rule()
                }
            }
            .overlay(alignment: .top) { Rule(strong: true) }
        }
    }

    /// A lifting session opens its summary; anything else, the activity.
    static func route(_ a: ActivityRow) -> Route {
        if a.sport == .strength, let id = a.sessionID, !id.isEmpty { return .summary(id: id) }
        return .activity(id: a.id)
    }

    private func checkIn(_ p: PendingCheckIn) -> some View {
        let a = p.activity
        return CheckInSection(
            .activity(a.id), api: app.api, questions: p.questions,
            session: a.sport == .strength && a.sessionID != nil,
            heading: CheckInText.askText(a.sport.rawValue, a.startAt),
            sub: "\(a.name) · \(Format.time(a.startAt)) · \(Format.duration(a.movingS != 0 ? a.movingS : a.elapsedS))",
            onDone: {
                Task {
                    try? await Task.sleep(for: .milliseconds(1200))
                    await refresh()
                }
            }
        )
        .id(a.id)
    }

    /// A check-in that can wait, as one row that opens it in place.
    private func rateRow(_ p: PendingCheckIn) -> some View {
        let a = p.activity
        return Button {
            rateOpen = true
        } label: {
            HStack(spacing: Space.s3) {
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(CheckInText.askText(a.sport.rawValue, a.startAt)).font(.bodyStrong).foregroundStyle(.ink)
                    Text("\(a.name) · \(Format.duration(a.movingS != 0 ? a.movingS : a.elapsedS))")
                        .font(.monoSmall).foregroundStyle(.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.smallStrong).foregroundStyle(.inkMuted)
            }
            .padding(.vertical, Space.s3)
            .frame(minHeight: Tap.min)
            .overlay(alignment: .top) { Rule() }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .rowHover()
        .accessibilityHint("Opens the check-in.")
    }

    // MARK: - Rides

    private func openRide(_ plan: RidePlan? = nil, date: String? = nil) {
        rideSheet = RideSheetRequest(plan: plan, date: date ?? model.date)
    }

    private func removeRide(_ p: RidePlan) async {
        do {
            try await app.api.clearRidePlan(date: p.date)
            model.note = "\(p.name) is off the plan."
        } catch {
            model.note = "Couldn't remove it. Check the connection and try again."
        }
        await refresh()
    }

    // MARK: - The one action

    @ViewBuilder private var actionBar: some View {
        if let today = model.today, model.active != nil || (today.plan != nil && (model.doneToday != nil || !startInline)) {
            let plan = today.plan
            Group {
                if let a = model.active {
                    Button(model.resumeText) { nav.open(.session(id: a.id)) }
                        .buttonStyle(.primary)
                        .keyboardShortcut(.return, modifiers: .command)
                } else if let plan, let done = model.doneToday {
                    VStack(spacing: Space.s2) {
                        NavigationLink(value: Route.summary(id: done.id)) {
                            Text("\(plan.name) \(WorkoutPlan.endedEarly(done.progress) ? "ended early" : "done") · View summary")
                        }
                        .buttonStyle(.primary)
                        Button("Start \(plan.name) again") { Task { await model.start(app, nav: nav) } }
                            .buttonStyle(.quiet)
                            .disabled(model.starting)
                    }
                } else if let plan, !startInline {
                    Button("Start \(plan.name)") { Task { await model.start(app, nav: nav) } }
                        .buttonStyle(.primary)
                        .disabled(model.starting)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .frame(maxWidth: wide ? PageWidth.list : .infinity)
            // Under the plan's column, as the page lays it out.
            .frame(maxWidth: wide ? PageWidth.wide : .infinity, alignment: .leading)
            // The bar stays put while the page scrolls: kept from eating the screen.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.horizontal, Space.gutter)
            .padding(.top, Space.s2)
            .padding(.bottom, Space.s2)
            .frame(maxWidth: .infinity)
            .background(.bg)
        }
    }
}
