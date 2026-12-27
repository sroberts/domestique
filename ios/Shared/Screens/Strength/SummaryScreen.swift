import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// A finished session: sets, heart rate, the coach's note (Summary.svelte).
/// Works from the server's summary, or from the device alone when the
/// session hasn't synced or there's no connection. (S3c)
struct SummaryScreen: View {
    let id: String
    /// Where no stack holds this summary (the session screen's, once the
    /// session finishes): shows `id`'s replacement instead, after a merge.
    var replaced: ((String) -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var model: SummaryModel
    @State private var selected: String?
    @State private var width: CGFloat = 0
    @State private var merge: MergeChoice?
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var discarding = false

    init(id: String, replaced: ((String) -> Void)? = nil) {
        self.id = id
        self.replaced = replaced
        _model = State(initialValue: SummaryModel(id: id))
    }

    /// Previews: a summary already loaded.
    init(preview: Summary, source: SummaryModel.Source = .server) {
        id = preview.session.id
        _model = State(initialValue: SummaryModel(preview: preview, source: source))
    }

    var body: some View {
        content
            .background(.bg)
            .navigationTitle(model.summary?.session.name ?? "Session")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .toolbar { toolbar }
            .task { await poll() }
            .refreshable { await model.load(app) }
            .onChange(of: model.mergedInto) { _, into in
                if let into { show(into) }
            }
            .sheet(item: $merge) { choice in
                MergeSheet(sessionID: id, sameDay: model.summary?.sameDay ?? [], suggested: choice.suggested) { kept in
                    if kept == id {
                        await model.load(app)
                    } else {
                        show(kept)
                    }
                }
            }
            .confirmationDialog("Delete this session?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete session", role: .destructive) { Task { await discard() } }
                Button("Keep it", role: .cancel) {}
            } message: {
                Text("It goes from history and training load on every device. This can't be undone.")
            }
    }

    // MARK: States

    @ViewBuilder private var content: some View {
        if let summary = model.summary {
            ScrollView {
                page(summary)
                    .padding(.horizontal, Space.gutter)
                    .padding(.top, Space.s2)
                    .padding(.bottom, Space.s7)
                    .frame(maxWidth: wide ? PageWidth.wide : PageWidth.narrow, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            .onWidthChange { width = $0 }
        } else if let problem = model.problem {
            ScrollView {
                gone(problem)
                    .padding(.horizontal, Space.gutter)
                    .frame(maxWidth: PageWidth.narrow, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Loading the session")
        }
    }

    @ViewBuilder private func gone(_ problem: SummaryModel.Problem) -> some View {
        switch problem {
        case .missing:
            EmptyState("Session not found", message: "It isn't on this device or on the server.") { EmptyView() }
        case .auth:
            EmptyState("Sign in to see this session", message: "The server didn't accept this device's token.") {
                Button("Sign in again") { nav.open(.settings) }.buttonStyle(.standard)
            }
        case .offline, .unsynced:
            EmptyState("No connection", message: "This session wasn't logged on this device, so it needs the server.") {
                Button("Try again") { Task { await model.load(app) } }.buttonStyle(.standard)
            }
        }
    }

    /// Sets beside zones once there's room for both.
    private var wide: Bool { width >= 900 }

    // MARK: The page

    private func page(_ s: Summary) -> some View {
        let empty = s.session.finishedAt != nil && WorkoutPlan.emptySession(s.progress)
        let hasHR = s.hrStatus == .ready
        return VStack(alignment: .leading, spacing: 0) {
            meta(s)
            if empty {
                nothingLifted(s.progress)
            } else {
                if WorkoutPlan.endedEarly(s.progress) {
                    Text(WorkoutPlan.earlyText(s.progress))
                        .font(.smallStrong)
                        .foregroundStyle(.inkMuted)
                        .padding(.top, Space.s1)
                }
                if s.progress.short > 0 {
                    Text("\(WorkoutPlan.shortText(s.progress)), under 5\u{a0}s or 2\u{a0}s a rep. It still counts.")
                        .font(.smallText)
                        .foregroundStyle(.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Space.s1)
                }
            }
            notices
            if model.isLive, let o = s.sameDay?.first(where: { $0.id == s.suggestMerge }) {
                mergeHint(o)
            }
            strip(s)
            ForEach(Rounds.amrapScores(s.session.plan, s.sets), id: \.letter) { a in
                amrapLine(a)
            }
            if let note = s.note?.text, !note.isEmpty {
                CoachNoteView(note)
                    .padding(.top, Space.s5)
            }
            // The sets lead when there is no heart rate yet: they are all there is to read.
            if !hasHR { sets(s).padding(.top, Space.s6) }
            heartRate(s)
                .padding(.top, Space.s6)
            // After the payoff: the session ends on the effort, then asks how it felt.
            if let c = model.checkIn, !empty {
                CheckInSection(.session(s.session.id), api: app.api, response: c, session: true, heading: "How did that go?")
                    .id(s.session.id)
                    .frame(maxWidth: 640, alignment: .leading)
                    .padding(.top, Space.s6)
            }
            if hasHR {
                if wide {
                    HStack(alignment: .top, spacing: Space.s6) {
                        sets(s).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
                        zones(s).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.top, Space.s6)
                } else {
                    zones(s).padding(.top, Space.s6)
                    sets(s).padding(.top, Space.s6)
                }
            }
            if model.isLive, let others = s.sameDay, !others.isEmpty {
                Button("Merge with another session from \(Format.day(s.session.startedAt))…") {
                    merge = MergeChoice(suggested: nil)
                }
                .buttonStyle(.quiet)
                .padding(.top, Space.s6)
            }
        }
    }

    private func meta(_ s: Summary) -> some View {
        let end = s.session.finishedAt ?? s.sets.last?.endedAt ?? s.session.startedAt
        return VStack(alignment: .leading, spacing: Space.s1) {
            Text("\(Format.day(s.session.startedAt)) · \(Format.time(s.session.startedAt))–\(Format.time(end)) · \(Format.duration(s.durationS))")
                .font(.monoSmall)
                .foregroundStyle(.inkMuted)
            if !model.waiting.isEmpty {
                // This session's own share of the queue, apart from the sync line.
                HStack(spacing: Space.s1) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                    Text("\(model.waiting) waiting to sync")
                }
                .font(.monoSmall)
                .foregroundStyle(.inkMuted)
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private var notices: some View {
        if model.source == .local {
            notice(localText)
        } else if let stale = model.stale {
            StaleLine("this session", savedAt: stale, note: "Changes to heart rate and merging need the server.")
                .padding(.top, Space.s4)
        }
    }

    private var localText: String {
        switch model.problem {
        case .unsynced: "Still syncing to the server. These are the sets on this device."
        case .auth: "Sign in again to sync and fetch heart rate. These are the sets on this device."
        default: "No connection. These are the sets on this device; heart rate needs the server."
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(.smallText)
            .foregroundStyle(.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.s4)
            .padding(.vertical, Space.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(.lineStrong, lineWidth: RuleWidth.hairline))
            .padding(.top, Space.s4)
    }

    /// A quiet line, not a card: admin stays out of the payoff's way.
    private func mergeHint(_ o: SessionRef) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                mergeHintText(o)
                mergeHintButton(o)
            }
            VStack(alignment: .leading, spacing: 0) {
                mergeHintText(o)
                mergeHintButton(o)
            }
        }
        .padding(.top, Space.s2)
    }

    private func mergeHintText(_ o: SessionRef) -> some View {
        Text("Looks like the rest of \(Text(o.name).font(.smallStrong).foregroundStyle(.ink)) at\u{a0}\(Format.time(o.startedAt)).")
            .font(.smallText)
            .foregroundStyle(.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func mergeHintButton(_ o: SessionRef) -> some View {
        Button("Merge them…") { merge = MergeChoice(suggested: o) }
            .buttonStyle(.quiet)
            .font(.smallStrong)
    }

    // MARK: Figures

    /// One ruled row, like splits on a clipboard.
    private func strip(_ s: Summary) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: Space.s3, alignment: .leading), count: typeSize.isAccessibilitySize ? 2 : 4)
        return VStack(spacing: 0) {
            Rule(strong: true)
            LazyVGrid(columns: columns, alignment: .leading, spacing: Space.s3) {
                figure("Volume", Format.thousands(s.volumeKg), unit: "kg")
                figure("Sets", "\(s.sets.count)")
                figure("Peak", s.peakBPM > 0 ? "\(s.peakBPM)" : nil, unit: "bpm")
                figure("Strain", s.session.strain.map { Format.fixed($0, 1) })
            }
            .padding(.vertical, Space.s3)
            Rule()
        }
        .padding(.top, Space.s5)
    }

    private func figure(_ label: String, _ value: String?, unit: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(label).dataLabel()
            HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                Text(value ?? "–")
                    .font(.stat)
                    .foregroundStyle(value == nil ? Color.lineStrong : .ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if value != nil, let unit { Text(unit).font(.smallText).foregroundStyle(.inkMuted) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value.map { v in unit.map { "\(v) \($0)" } ?? v } ?? "none")
    }

    /// An AMRAP's score is its rounds: named, under the session's figures.
    private func amrapLine(_ a: AmrapScore) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                Text("Circuit \(a.letter) · AMRAP\(a.circuit.cap > 0 ? " \(Format.clock(a.circuit.cap))" : "") ·")
                    .font(.bodyText)
                Text("\(a.rounds)").font(.stat)
                Text("\(a.rounds == 1 ? "round" : "rounds") in").font(.bodyText)
                Text(Format.clock(a.seconds)).font(.stat)
            }
            .foregroundStyle(.ink)
            .padding(.vertical, Space.s2)
            .accessibilityElement(children: .combine)
            Rule()
        }
    }

    // MARK: Sections

    private func sets(_ s: Summary) -> some View {
        SetTable(summary: s, selected: $selected, canEdit: model.source != nil) { setID, weight, dir in
            Task { await model.step(setID, weight: weight, by: dir, app: app) }
        }
    }

    private func heartRate(_ s: Summary) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text("Heart rate by set")
                .font(.lead)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
            readout(s)
                .frame(minHeight: 60, alignment: .topLeading)
            HrTrace(summary: s, selected: selected, onSelect: { selected = $0 }, onSetUpHR: { nav.open(.settings) })
            if s.hrStatus == .ready, model.isLive, let a = s.alignment {
                HrAlignmentControl(sessionID: id, alignment: a, api: app.api) { await model.load(app) }
            }
        }
    }

    @ViewBuilder private func readout(_ s: Summary) -> some View {
        let places = WorkoutPlan.roundsOf(s.session.plan, s.sets).places
        if let set = s.sets.first(where: { $0.id == selected }) {
            let p = places[set.id]
            let stat = s.setStats.first { $0.setID == set.id }
            VStack(alignment: .leading, spacing: Space.s1) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    Text(p.map { "Round \($0.round) · \($0.pos) \(set.exerciseName)" } ?? "Set \(set.setIndex + 1) · \(set.exerciseName)")
                        .font(.bodyStrong)
                        .foregroundStyle(.ink)
                    if let effort = s.efforts?[set.id] {
                        Text("looked \(effort.level.rawValue)").font(.monoSmall).foregroundStyle(.inkMuted)
                    }
                }
                if let stat, stat.hasHR {
                    FlowLayout(spacing: Space.s4) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                            Text("\(stat.peakBPM)").font(.screenNumeral)
                            Text("peak").font(.smallText).foregroundStyle(.inkMuted)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                            RoundedRectangle(cornerRadius: 2).fill(Color.zone(max(1, stat.zone))).frame(width: 10, height: 10)
                            Text("Z\(stat.zone)").font(.smallStrong)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                            Text(SetTable.dropText(stat.recoveryDrop)).font(.screenNumeral)
                            Text("in \(stat.recoveryWindowS) s").font(.smallText).foregroundStyle(.inkMuted)
                        }
                    }
                    .foregroundStyle(.ink)
                } else {
                    Text(Format.setText(set.reps, set.weightKg)).font(.smallText).foregroundStyle(.inkMuted)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            Text((s.hrStatus == .ready ? "Pick a set on the trace or in the table to read it." : "Each band is a set, in order. Pick one to read it.")
                + (places.isEmpty ? "" : " Wider, fainter bands are circuit rounds."))
                .font(.smallText)
                .foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Space.s2)
        }
    }

    private func zones(_ s: Summary) -> some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            FlowLayout(spacing: Space.s2) {
                Text("Time in zones")
                    .font(.lead)
                    .foregroundStyle(.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("avg \(s.avgBPM) bpm · zones from max \(s.maxHR)")
                    .font(.monoSmall)
                    .foregroundStyle(.inkMuted)
            }
            ZoneBarView(seconds: s.zoneSeconds.map(Double.init))
            if s.peakBPM > s.maxHR {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Peak \(s.peakBPM) is above the max HR of \(s.maxHR) that zones use.")
                        .font(.label)
                        .foregroundStyle(.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Change it in Settings") { nav.open(.settings) }
                        .buttonStyle(.quiet)
                        .font(.smallText)
                }
                .padding(.top, Space.s1)
            }
        }
    }

    /// Nothing in it counted: offer to throw it away, with one confirming tap.
    private func nothingLifted(_ p: SessionProgress) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Rule(strong: true)
                .padding(.bottom, Space.s2)
            Text("Nothing lifted")
                .font(.bodyStrong)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
            Text((p.done > 0
                ? "\(p.done == 1 ? "The set was" : "All \(p.done) sets were") too quick to be lifting: under 5\u{a0}s, or 2\u{a0}s a rep."
                : "No sets were logged.") + " If it was started by mistake, discard it.")
                .font(.bodyText)
                .foregroundStyle(.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            if confirmDiscard {
                FlowLayout(spacing: Space.s3) {
                    Button(discarding ? "Discarding…" : "Discard session") { Task { await discard() } }
                        .buttonStyle(.danger)
                        .disabled(discarding)
                    Button("Keep it") { confirmDiscard = false }
                        .buttonStyle(.quiet)
                }
                Text("It goes from history and training load on every device.")
                    .font(.smallText)
                    .foregroundStyle(.inkMuted)
            } else {
                Button("Discard this session…") { confirmDiscard = true }
                    .buttonStyle(.standard)
            }
        }
        .padding(.top, Space.s4)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if let s = model.summary {
            if model.isLive {
                ToolbarItem(placement: .primaryAction) {
                    ExportMenu(ExportItems.sessionExports(s.session.id, hasHR: s.hrStatus == .ready), api: app.api)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis.circle") {
                    if model.isLive, let others = s.sameDay, !others.isEmpty {
                        Button("Merge with another session…", systemImage: "arrow.triangle.merge") {
                            merge = MergeChoice(suggested: nil)
                        }
                    }
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.load(app) } }
                        .keyboardShortcut("r", modifiers: .command)
                    Divider()
                    Button("Delete session…", systemImage: "trash", role: .destructive) { confirmDelete = true }
                }
                .help("More for this session")
            }
        }
    }

    // MARK: Actions

    /// Loads, then polls every 10 s while something is still to come, and
    /// only while the window is in front.
    private func poll() async {
        await model.load(app)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            if scenePhase == .active, model.shouldPoll() { await model.load(app) }
        }
    }

    /// This session became `next`: its summary takes this one's place.
    private func show(_ next: String) {
        if !nav.replace(.summary(id: id), with: .summary(id: next)) { replaced?(next) }
    }

    private func discard() async {
        guard !discarding else { return }
        discarding = true
        defer { discarding = false }
        guard await model.discard(app) else { return }
        if !nav.remove(.summary(id: id)) { dismiss() }
    }
}

/// Which session the merge sheet opens on: nil for the list.
private struct MergeChoice: Identifiable {
    let suggested: SessionRef?
    var id: String { suggested?.id ?? "" }
}

private extension Font {
    /// The readout's figures: 24 pt numerals.
    static let screenNumeral = Font.figure
}

private extension Navigator {
    /// Swaps `route` for `next` wherever a stack shows it, so Back skips a
    /// session that has become another. False if no stack did.
    @discardableResult
    func replace(_ route: Route, with next: Route) -> Bool {
        var found = false
        for tab in AppTab.allCases {
            var p = path(tab)
            guard let i = p.lastIndex(of: route) else { continue }
            p[i] = next
            setPath(p, for: tab)
            found = true
        }
        return found
    }
}

#Preview("Summary") {
    NavigationStack {
        SummaryScreen(preview: HrTracePreview.summary())
    }
    #if os(iOS)
    .environment(AppModel(band: nil))
    #else
    .environment(AppModel())
    #endif
    .environment(Navigator())
}
