import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Load, curves and weekly volume over time. Port of Trends.svelte: the
/// week's coach note, fitness and fatigue, two weeks of sleep, weekly load,
/// the power curve, aerobic durability, rides against the plan, FTP by month,
/// sets by muscle group, and each lift's estimated one-rep max.
struct TrendsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav

    @State private var range = 90
    @State private var load: [LoadDay] = []
    @State private var trends: Trends?
    @State private var sleep: SleepTrends?
    @State private var week: WeekNote?
    /// When the copy shown was saved, if the server couldn't be reached.
    @State private var stale: Date?
    @State private var auth = false
    @State private var failed = false
    @State private var loaded = false

    private static let ranges: [PickerOption<Int>] = [.init(90, "3 months"), .init(182, "6 months"), .init(365, "1 year")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                notices
                content
            }
            .padding(.horizontal, Space.gutter)
            .padding(.bottom, Space.s7)
            .frame(maxWidth: PageWidth.wide, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(.bg)
        .navigationTitle("Trends")
        .toolbar {
            if app.showsAsk {
                ToolbarItem(placement: .primaryAction) {
                    AskLink { q in
                        AskConversation.shared.prefill(q)
                        nav.open(.ask)
                    }
                }
            }
        }
        .refreshable { await reload() }
        .task { await loadTrends() }
        .task { await loadSleep() }
        .task(id: range) { await loadLoad() }
        .task { await followWeekNote() }
    }

    // MARK: Content

    @ViewBuilder private var notices: some View {
        if let stale {
            StaleLine("trends", savedAt: stale)
                .padding(.top, Space.s3)
        }
        if let text = week?.note?.text, !text.isEmpty, let monday = week?.week {
            CoachNoteView(text, label: "Week of \(Format.day(ChartFormat.date(monday)))")
                .padding(.top, Space.s3)
        }
        if let recurring = week?.keepsComingUp, !recurring.isEmpty {
            VStack(alignment: .leading, spacing: Space.s1) {
                Text("Keeps coming up in your notes").dataLabel()
                Text(recurring.joined(separator: "; "))
                    .font(.smallText)
                    .foregroundStyle(.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(.top, Space.s3)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var content: some View {
        if let trends, isEmpty(trends) {
            EmptyState("Nothing to trend yet", message: "Fitness, fatigue and power curves build from your rides. Import your Strava archive to start with years of history.") {
                Button("Set up imports") { nav.open(.settings) }
                    .buttonStyle(.standard)
            }
        } else if trends == nil && auth {
            EmptyState("Sign in to see trends", message: "The server didn't accept this device's token. Save a new one in Settings.") {
                Button("Open Settings") { nav.open(.settings) }
                    .buttonStyle(.standard)
            }
        } else if trends == nil && failed {
            EmptyState("Couldn't load trends", message: "No connection, and nothing saved on this device yet. Try again when you can reach the server.") {
                Button("Try again") { Task { await reload() } }
                    .buttonStyle(.standard)
            }
        } else if trends == nil && !loaded {
            ProgressView("Loading trends")
                .frame(maxWidth: .infinity, minHeight: 200)
        } else {
            LoadBlock(days: load, range: $range, ranges: Self.ranges)
            if let sleep, sleep.last != nil, !sleep.nights.isEmpty {
                TrendsSleepRow(sleep: sleep)
            }
            if let trends {
                TrendsSections(trends: trends) { await refreshTrends() }
            }
        }
    }

    /// No weeks with anything in them and no lifts: say how it fills instead.
    private func isEmpty(_ t: Trends) -> Bool {
        t.weeks.allSatisfy { $0.count == 0 } && t.lifts.isEmpty
    }

    // MARK: Loading

    private func reload() async {
        async let a: Void = loadTrends()
        async let b: Void = loadLoad()
        async let c: Void = loadSleep()
        async let d = loadWeekNote()
        _ = await (a, b, c, d)
    }

    private func loadTrends() async {
        let r = await app.load(Endpoints.trends())
        if let data = r.data { trends = data }
        auth = r.auth
        failed = r.error
        loaded = true
        stale = r.stale
    }

    /// After a name or group changes elsewhere: the new lifts, keeping what's
    /// shown if the server can't be reached.
    private func refreshTrends() async {
        let r = await app.load(Endpoints.trends())
        if let data = r.data, r.stale == nil { trends = data }
    }

    private func loadLoad() async {
        let r = await app.load(Endpoints.load(days: range))
        guard !Task.isCancelled else { return }
        if let data = r.data { load = data.days }
        if let s = r.stale { stale = s }
    }

    private func loadSleep() async {
        let r = await app.load(Endpoints.sleepTrends(weeks: 2))
        if let data = r.data { sleep = data }
    }

    /// Returns whether the note is still being written by a fresh server.
    @discardableResult
    private func loadWeekNote() async -> Bool {
        let r = await app.load(Endpoints.weekNote())
        if let data = r.data { week = data }
        return r.data?.note?.pending == true && r.stale == nil
    }

    /// While Outpost's model writes the week's note, ask again a few times
    /// (recheck.ts: every 20 s, nine times); what's shown stands meanwhile.
    private func followWeekNote() async {
        var pending = await loadWeekNote()
        var tries = 0
        while pending && tries < 9 {
            tries += 1
            try? await Task.sleep(for: .seconds(20))
            if Task.isCancelled { return }
            pending = await loadWeekNote()
        }
    }
}

// MARK: - Blocks

/// A section: its heading (with a quieter aside), then what it holds.
struct TrendsBlock<Content: View>: View {
    let title: String
    var aside: String?
    var asideMono = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            // One Text, so the aside wraps after the title like words do.
            heading
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Space.s6)
    }

    private var heading: Text {
        let head = Text(title).font(.bodyStrong).foregroundStyle(.ink)
        guard let aside else { return head }
        let rest = Text(aside).font(asideMono ? .monoSmall : .smallText).foregroundStyle(.inkMuted)
        return Text("\(head)  \(rest)")
    }
}

enum TrendsStyle {
    /// The largest text size Trends draws its charts at.
    static let chartType = DynamicTypeSize.xxxLarge
}

/// Figures side by side, wrapping like words; one under another at
/// accessibility sizes, where a single figure can be wider than the row.
struct TrendsFlow<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.s2) { content }
        } else {
            FlowRow(spacing: Space.s5, lineSpacing: Space.s2) { content }
        }
    }
}

/// A quiet line of explanation under a block.
struct TrendsNote: View {
    let text: String
    var size: Font = .smallText

    init(_ text: String, size: Font = .smallText) {
        self.text = text
        self.size = size
    }

    var body: some View {
        Text(text)
            .font(size)
            .foregroundStyle(.inkMuted)
            .frame(maxWidth: 620, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A big number and its unit, on one baseline: "7 h 12 a night".
struct TrendsFigure: View {
    let value: String
    let unit: String

    init(_ value: String, _ unit: String) {
        self.value = value
        self.unit = unit
    }

    var body: some View {
        // One Text, so a long unit wraps under the number at large sizes.
        let number = Text(value).font(.stat).foregroundStyle(.ink)
        Text("\(number) \(unit)")
            .font(.smallText)
            .foregroundStyle(.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Fitness, fatigue and form, with its range.
private struct LoadBlock: View {
    let days: [LoadDay]
    @Binding var range: Int
    let ranges: [PickerOption<Int>]

    /// Under four weeks of history, fitness (a six-week average) is a line
    /// hugging zero that reads as "no fitness" rather than "not enough yet".
    private static let shortDays = 28

    /// Days exist but carry no load: a flat line at zero says nothing.
    private var flat: Bool { days.allSatisfy { $0.ctl == 0 && $0.atl == 0 && $0.tsb == 0 } }

    /// Days since the first day with any load in range.
    private var historyDays: Int {
        guard let i = days.firstIndex(where: { $0.tss > 0 }) else { return 0 }
        return days.count - i
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            Text("Fitness, fatigue and form")
                .font(.bodyStrong)
                .foregroundStyle(.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            RangePicker("Range", selection: $range, options: ranges)
            if days.count > 1 && flat {
                TrendsNote("No training load in this range yet. It builds from rides with power and lifts with heart rate or Whoop strain, so it fills in as those sync.")
            } else if days.count > 1 && historyDays < Self.shortDays {
                TrendsNote("\(historyDays) \(historyDays == 1 ? "day" : "days") of training load so far. Fitness is a six-week average, so its chart appears once there are four weeks to draw. Weekly load below shows what's in so far.")
            } else if days.count > 1 {
                // Charts stop growing at xxxLarge: past it their axis labels,
                // legends and plot no longer fit a phone. VoiceOver reads
                // their descriptors at any size.
                LoadChart(days: days)
                    .dynamicTypeSize(...TrendsStyle.chartType)
                TrendsNote("Fitness is a 42-day average of daily load, fatigue a 7-day one, and form is yesterday's fitness minus yesterday's fatigue (how fresh you start the day), so it can differ from today's two numbers. Rides count by power, lifts by Whoop strain or heart rate.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Space.s5)
    }
}

/// Two weeks of sleep, as a row that opens Sleep.
private struct TrendsSleepRow: View {
    let sleep: SleepTrends

    var body: some View {
        TrendsBlock(title: "Sleep", aside: "last 2 weeks") {
            NavigationLink(value: Route.sleep) {
                HStack(alignment: .center, spacing: Space.s3) {
                    TrendsFlow {
                        TrendsFigure(Format.hm(sleep.avgAsleepS), "a night")
                        if let usual = sleep.avgBaselineS, usual > 0 {
                            TrendsFigure(Format.hm(usual), "your usual need")
                        }
                        if sleep.debt.nights > 0 {
                            TrendsFigure(Format.hm(sleep.debt.s), "short, last 7 nights")
                        }
                    }
                    HStack(spacing: Space.s1) {
                        Text("Sleep")
                        Image(systemName: "chevron.right").imageScale(.small)
                    }
                    .font(.smallStrong)
                    .foregroundStyle(.inkMuted)
                    .accessibilityHidden(true)
                }
                .padding(.vertical, Space.s2)
                .frame(minHeight: Tap.min)
                .overlay(alignment: .top) { Rule() }
                .overlay(alignment: .bottom) { Rule() }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .rowHover()
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens Sleep.")
        }
    }
}

#if DEBUG
#Preview("Trends blocks") {
    ScrollView {
        VStack(alignment: .leading) {
            TrendsBlock(title: "Weekly load") { TrendsNote("A note under a block.") }
            TrendsFigure("7 h 12", "a night")
        }
        .padding(Space.gutter)
    }
    .background(.bg)
}
#endif
