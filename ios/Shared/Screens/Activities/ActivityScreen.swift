import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// One activity (Activity.svelte): its headline numbers, the route, the
/// streams on one cursor that also moves the map's marker, zones, the power
/// curve, the bike, the check-in, and where it was recorded. A workout more
/// than one app recorded can be seen as each recording alone.
struct ActivityScreen: View {
    let id: String

    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var model: ActivityModel

    init(id: String) {
        self.id = id
        _model = State(initialValue: ActivityModel(id: id))
    }

    private var regular: Bool {
        #if os(macOS)
        true
        #else
        sizeClass == .regular
        #endif
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let d = model.detail {
                    content(d)
                } else if model.failed {
                    EmptyState(
                        "Activity not available",
                        message: "It isn't on the Mac Mini, or there's no connection and it hasn't been opened on this device before."
                    ) {
                        Button("Try again") { model.reload() }.buttonStyle(.standard)
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, Space.s7)
                        .accessibilityLabel("Loading the activity")
                }
            }
            .padding(.horizontal, Space.gutter)
            .padding(.bottom, Space.s7)
            .frame(maxWidth: PageWidth.wide, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(.bg)
        .navigationTitle(model.detail?.activity.name ?? "Activity")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if let d = model.detail, model.stale == nil, d.view == nil {
                ToolbarItem(placement: .primaryAction) {
                    ExportMenu(ExportItems.activityExports(d), api: app.api)
                }
            }
        }
        .refreshable { model.reload() }
        .task(id: model.key) {
            await model.load(app)
            await model.recheckLater()
        }
        .onChange(of: model.redirect) { _, to in
            if let to { replace(with: to) }
        }
    }

    /// Swaps this page for `route` in the stack, so Back skips it.
    private func replace(with route: Route) {
        var path = nav.path(nav.tab)
        if let i = path.lastIndex(of: .activity(id: id)) {
            path[i] = route
        } else {
            path.append(route)
        }
        nav.setPath(path, for: nav.tab)
    }

    // MARK: The page

    @ViewBuilder private func content(_ d: ActivityDetail) -> some View {
        let a = d.activity
        let kind = SportKind(sport: a.sport.rawValue)
        let isRide = kind == .ride
        let live = model.stale == nil && d.view == nil
        let versions = ActivityText.sorted(d.versions ?? [])
        let names = ActivityText.names(versions)

        heading(d)

        if let s = d.nameSuggestion?.text, d.view == nil {
            rename(s)
        }

        if d.versions != nil {
            SegmentPicker(
                "Show this workout as", selection: $model.view,
                options: [PickerOption(String?.none, "Combined")] + versions.map { PickerOption(Optional($0.id), names[$0.id] ?? $0.source) }
            )
            .padding(.top, Space.s3)
            .disabled(model.loading)
            if let v = d.view {
                note("\(names[v] ?? "This recording")'s own recording, before merging with the others.")
            }
        } else {
            SourcesList(d.sources).padding(.top, Space.s2)
        }

        if let stale = model.stale {
            StaleLine("this activity", savedAt: stale).padding(.top, Space.s3)
        }

        if let route = d.stream.route, route.count > 1 {
            map(d, route: route, kind: kind)
        }

        StatGrid(stats(d), compact: true)
            .overlay(alignment: .top) { Rule(strong: true) }
            .padding(.top, Space.s4)

        if d.stray == true {
            notice(
                "This looks like a stray entry rather than a workout, so it isn't counted in training load.",
                action: "It was real: count it", busy: model.keeping, error: model.keepError
            ) { Task { await model.keep(app) } }
        } else {
            loadLine(d)
        }
        if let dur = d.metrics.durability, d.stray != true {
            note(DurabilityText.driftLine(dur))
        }
        if let p = d.planned, d.stray != true {
            (Text("PLANNED  ").font(.tag).foregroundStyle(.inkMuted)
                + Text("\(p.plan.name): \(Rides.rideMeta(p.plan, withKind: false))"))
                .font(.label)
                .foregroundStyle(.inkMuted)
                .padding(.top, Space.s3)
            note([p.line, Rides.zoneText(p)].filter { !$0.isEmpty }.joined(separator: " "))
        }
        let bad = ActivityText.badLines(d)
        if !bad.isEmpty, d.view == nil {
            notice(
                "\(bad.joined(separator: ". ")), so it's left out of load and zones.",
                action: "It's fine: use it", busy: model.restoring, error: model.restoreError
            ) { Task { await model.dataOK(app) } }
        }
        if let text = d.note?.text, !text.isEmpty {
            CoachNoteView(text).padding(.top, Space.s4)
        }
        tags(d)

        if let c = d.checkin, live {
            CheckInSection(.activity(a.id), api: app.api, response: c, session: a.sessionID != nil)
                .id(a.id)
                .padding(.top, Space.s4)
        }
        if isRide, live {
            BikePickerMenu(activityID: a.id, api: app.api).padding(.top, Space.s3)
        }

        if let s = d.strength, let sid = a.sessionID {
            block("Lifting") {
                ViewThatFits(in: .horizontal) {
                    HStack { liftLine(s); Spacer(); openSession(sid) }
                    VStack(alignment: .leading, spacing: Space.s2) { liftLine(s); openSession(sid) }
                }
            }
        }

        if d.stream.t.count > 1 {
            block("Over the ride") {
                StreamPanels(stream: d.stream, hrZones: ActivityText.hrBounds(d), cursor: $model.cursor)
            }
        }

        if isRide, d.metrics.powerCurve.contains(where: { $0 > 0 }) {
            block("Power curve") {
                CurveChart(
                    durations: d.curveDurations,
                    series: [CurveSeries(label: "This ride", values: d.metrics.powerCurve, style: .primary)]
                        + (d.bestCurve.isEmpty ? [] : [CurveSeries(label: "Best before", values: d.bestCurve, style: .compare)]),
                    markPRs: !d.bestCurve.isEmpty
                )
            }
        }

        if d.powerZones.contains(where: { $0 > 0 }) {
            block("Time in power zones", aside: "FTP \(a.ftp) W") {
                ZoneRowsView(ActivityText.powerZones(d))
                    .modifier(ZoneRowsFit())
            }
        }

        if d.hrZones.dropFirst().contains(where: { $0 > 0 }) {
            block("Time in heart rate zones", aside: "max \(d.maxHR)") {
                VStack(alignment: .leading, spacing: Space.s3) {
                    if d.hrZonesFrom == "whoop" {
                        Text("As Whoop measured them; there's no second-by-second heart rate for this one.")
                            .font(.smallText).foregroundStyle(.inkMuted)
                    }
                    ZoneRowsView(ActivityText.hrZones(d))
                        .modifier(ZoneRowsFit())
                }
            }
        }

        if let all = d.versions {
            block("Versions", aside: "\(all.count) recordings") {
                VStack(alignment: .leading, spacing: 0) {
                    VersionsTable(versions: versions, names: names, view: $model.view)
                    note(versionsNote(d))
                }
            }
        } else {
            block("Recorded by") {
                VStack(alignment: .leading, spacing: 0) {
                    Rule()
                    ForEach(d.sources) { s in
                        source(s)
                        Rule()
                    }
                    if d.sources.count > 1 {
                        note("Merged into one: \(ActivityText.channelNote(d).joined(separator: "; ")). Every original file is kept.")
                    }
                }
            }
        }
    }

    // MARK: Parts

    private func heading(_ d: ActivityDetail) -> some View {
        let a = d.activity
        return VStack(alignment: .leading, spacing: Space.s1) {
            Text(a.name)
                .font(.screenTitle)
                .foregroundStyle(.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                SportTag(sport: a.sport.rawValue)
                Text(([Format.day(a.startAt), Format.time(a.startAt)] + (a.route.isEmpty ? [] : [a.route])).joined(separator: " · "))
                    .font(.monoSmall)
                    .foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.top, Space.s3)
    }

    private func rename(_ suggestion: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            (Text("Call it ") + Text(suggestion).bold() + Text("?"))
                .font(.bodyText)
                .foregroundStyle(.ink)
            HStack(spacing: Space.s2) {
                Button("Use this name") { Task { await model.useName(true, app: app) } }
                    .buttonStyle(.standard)
                Button("Dismiss") { Task { await model.useName(false, app: app) } }
                    .buttonStyle(.quiet)
            }
            .disabled(model.naming)
            if let e = model.nameError {
                Text(e).font(.smallText).foregroundStyle(.dangerInk)
            }
        }
        .padding(.horizontal, Space.s3)
        .padding(.vertical, Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: Radius.s).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
        .padding(.top, Space.s3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggested name")
    }

    @ViewBuilder private func map(_ d: ActivityDetail, route: [LatLng], kind: SportKind) -> some View {
        let m = RouteMapView(route: route, cursor: cursorPoint(d, route: route), world: d.stream.world, kind: kind, api: app.api)
            .id(d.view ?? "") // a recording's own route starts framed afresh
        if regular {
            m.frame(height: 352)
                .clipShape(.rect(cornerRadius: Radius.m))
                .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.line, lineWidth: RuleWidth.hairline))
                .padding(.top, Space.s4)
        } else {
            // Edge to edge on a phone, ruled above and below.
            m.frame(height: 256)
                .overlay(alignment: .top) { Rule() }
                .overlay(alignment: .bottom) { Rule() }
                .padding(.horizontal, -Space.gutter)
                .padding(.top, Space.s4)
        }
    }

    /// The route point at the cursor's share of the ride.
    private func cursorPoint(_ d: ActivityDetail, route: [LatLng]) -> LatLng? {
        guard let c = model.cursor, !d.stream.t.isEmpty else { return nil }
        let frac = Double(c) / Double(max(1, d.stream.t.count - 1))
        return ActivityText.at(route, Int((frac * Double(route.count - 1)).rounded()))
    }

    private func versionsNote(_ d: ActivityDetail) -> String {
        let channels = ActivityText.channelNote(d)
        let combined = d.view == nil && !channels.isEmpty ? "Combined: \(channels.joined(separator: "; ")). " : ""
        return combined + "Every original file is kept. Pick a version to see its own charts"
            + (d.view == nil ? "." : ", or Combined for all of them merged.")
    }

    private func stats(_ d: ActivityDetail) -> [Stat] {
        let a = d.activity, m = d.metrics
        var s: [Stat] = []
        if a.distanceM > 0 { s.append(Stat("Distance", Format.km(a.distanceM), unit: "km")) }
        s.append(Stat("Moving", Format.duration(a.movingS > 0 ? a.movingS : a.elapsedS)))
        if m.ascentM > 0, a.sport != .virtualRide { s.append(Stat("Climbing", Format.thousands(m.ascentM), unit: "m")) }
        if m.np > 0 {
            s.append(Stat("Norm. power", "\(m.np)", unit: "W"))
            s.append(Stat("Avg power", "\(m.avgPower)", unit: "W"))
        }
        if a.tss > 0 {
            s.append(Stat("TSS", "\(Int(Format.jsRound(a.tss)))", unit: a.intensity > 0 ? "IF \(Format.fixed(a.intensity, 2))" : nil))
        }
        if m.avgHR > 0 { s.append(Stat("Avg HR", "\(m.avgHR)", unit: "max \(m.maxHR)")) }
        if let dur = m.durability {
            s.append(Stat("Efficiency", Format.fixed(dur.ef, 2), unit: "W a beat"))
            s.append(Stat("Drift", Format.fixed(dur.decouplingPct, 1), unit: "%"))
        }
        if m.kj > 0 { s.append(Stat("Work", Format.thousands(m.kj), unit: "kJ")) }
        if m.avgCadence > 0 { s.append(Stat("Cadence", "\(m.avgCadence)", unit: "rpm")) }
        if let strain = a.strain { s.append(Stat("Strain", Format.fixed(strain, 1))) }
        return s
    }

    private func loadLine(_ d: ActivityDetail) -> some View {
        let type = d.rideType.map { Text($0).font(.monoSmall).foregroundStyle(.inkMuted) + Text("  ") } ?? Text("")
        return (type + Text(ActivityText.loadNote(d)))
            .font(.label)
            .foregroundStyle(.inkMuted)
            .frame(maxWidth: 560, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, Space.s3)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.label)
            .foregroundStyle(.inkMuted)
            .frame(maxWidth: 560, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, Space.s3)
    }

    /// A boxed note with the one action that overrules it.
    private func notice(_ text: String, action: String, busy: Bool, error: String?, _ run: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text(text).font(.smallText).foregroundStyle(.ink).fixedSize(horizontal: false, vertical: true)
            Button(action, action: run).buttonStyle(.standard).disabled(busy)
            if let error { Text(error).font(.smallText).foregroundStyle(.dangerInk) }
        }
        .padding(.horizontal, Space.s4)
        .padding(.vertical, Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
        .padding(.top, Space.s3)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func tags(_ d: ActivityDetail) -> some View {
        let tags = d.tags ?? []
        let tagNote = d.tagNote ?? ""
        if !tags.isEmpty || !tagNote.isEmpty {
            VStack(alignment: .leading, spacing: Space.s1) {
                if !tags.isEmpty {
                    Text(tags.joined(separator: " · ")).font(.monoSmall).foregroundStyle(.inkMuted)
                }
                if !tagNote.isEmpty {
                    Text(tagNote).font(.smallText).foregroundStyle(.inkMuted)
                }
            }
            .padding(.top, Space.s3)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("From your description: \(tags.joined(separator: ", ")) \(tagNote)")
        }
    }

    private func block<C: View>(_ title: String, aside: String? = nil, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    blockTitle(title)
                    Spacer(minLength: Space.s2)
                    if let aside { Text(aside).font(.monoSmall).foregroundStyle(.inkMuted) }
                }
                VStack(alignment: .leading, spacing: Space.s1) {
                    blockTitle(title)
                    if let aside { Text(aside).font(.monoSmall).foregroundStyle(.inkMuted) }
                }
            }
            content()
        }
        .padding(.top, Space.s6)
    }

    private func blockTitle(_ title: String) -> some View {
        Text(title)
            .font(.bodyStrong)
            .foregroundStyle(.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func liftLine(_ s: Summary) -> some View {
        Text("\(s.sets.count) sets · \(s.totalReps) reps · \(Format.thousands(s.volumeKg)) kg")
            .font(.monoBody)
            .foregroundStyle(.ink)
    }

    private func openSession(_ sid: String) -> some View {
        Button("Open the session") {
            nav.setPath(nav.path(nav.tab) + [.summary(id: sid)], for: nav.tab)
        }
        .buttonStyle(.standard)
    }

    private func source(_ s: SourceRecord) -> some View {
        let name = Format.sourceLabel[s.source] ?? s.source
        let device = !s.device.isEmpty && s.device.lowercased() != name.lowercased() ? s.device : nil
        var facts = [Format.time(s.startAt), Format.duration(s.elapsedS)]
        if s.hasPower { facts.append("power") }
        if s.hasHR { facts.append("HR") }
        if s.hasGPS { facts.append("GPS") }
        return VStack(alignment: .leading, spacing: 2) {
            (Text(name).font(.bodyStrong).foregroundStyle(.ink)
                + Text(device.map { " · \($0)" } ?? "").font(.bodyText).foregroundStyle(.inkMuted))
            Text(facts.joined(separator: " · ")).font(.monoSmall).foregroundStyle(.inkMuted)
        }
        .padding(.vertical, Space.s2)
        .accessibilityElement(children: .combine)
    }
}

/// ZoneRowsView's columns are fixed widths scaled with the text, so past the
/// first accessibility size they outgrow a phone. Until it reflows, it stops
/// growing there where space is short.
private struct ZoneRowsFit: ViewModifier {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        if sizeClass == .compact {
            content.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else {
            content
        }
        #else
        content
        #endif
    }
}
