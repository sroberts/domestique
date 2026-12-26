import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Sleep: last night against need and the athlete's usual, then the last 2,
/// 4 or 12 weeks: time asleep, when they slept, the week's debt, and how
/// sleep lines up with recovery and training. Numbers only; nothing here
/// claims a cause. Port of Sleep.svelte.
struct SleepScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav

    /// The range is remembered on this device; it's only a view.
    @AppStorage("sleep-weeks") private var storedWeeks = 2
    /// The night picked on either chart; both show it. nil is last night.
    @State private var picked: Int?
    @State private var data: SleepTrends?
    @State private var stale: Date?
    @State private var failed = false
    @State private var signedOut = false

    static let ranges = [PickerOption(2, "2 weeks"), PickerOption(4, "4 weeks"), PickerOption(12, "12 weeks")]

    /// A stored value from an older build that isn't a range reads as two weeks.
    private var weeks: Binding<Int> {
        Binding {
            [2, 4, 12].contains(storedWeeks) ? storedWeeks : 2
        } set: {
            storedWeeks = $0
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content
                }
                .frame(maxWidth: PageWidth.wide, alignment: .leading)
                .padding(.horizontal, Space.gutter)
                .padding(.bottom, Space.s7)
                .frame(maxWidth: .infinity)
            }
            #if DEBUG
            // DOMESTIQUE_DEBUG_SCROLL=nights|debt|evenings scrolls there once
            // loaded, for a headless simulator that can't swipe.
            .onChange(of: data != nil) { _, loaded in
                if loaded, let id = ProcessInfo.processInfo.environment["DOMESTIQUE_DEBUG_SCROLL"] {
                    Task { proxy.scrollTo(id, anchor: .top) }
                }
            }
            #endif
        }
        .background(.bg)
        .navigationTitle("Sleep")
        .refreshable { await load() }
        .task(id: weeks.wrappedValue) {
            picked = nil
            await load()
        }
    }

    @ViewBuilder private var content: some View {
        if let stale, data != nil {
            StaleLine("sleep", savedAt: stale)
                .padding(.top, Space.s3)
        }
        if let data {
            if let last = data.last {
                SleepLastNight(last: last, data: data)
                    .padding(.top, Space.s2)
                RangePicker("Range", selection: weeks, options: Self.ranges)
                    .padding(.top, Space.s6)
                if data.nights.count > 1 {
                    SleepNightsSection(data: data, picked: $picked)
                        .id("nights")
                    SleepWindowSection(data: data, picked: $picked)
                }
                SleepDebtSection(data: data, baseline: last.need?.baselineS ?? 0)
                    .id("debt")
                SleepRecoverySection(data: data)
                SleepEveningsSection(data: data)
                    .id("evenings")
            } else {
                EmptyState("No sleep yet", message: "Sleep comes from Whoop. Connect it in Settings, and each night appears here the morning after.") {
                    Button("Connect Whoop") { nav.open(.settings) }
                        .buttonStyle(.standard)
                }
            }
        } else if signedOut {
            EmptyState("Signed out", message: "The server didn't accept this device's token, and there's no earlier copy of your sleep here.") {
                Button("Sign in again") { nav.open(.settings) }
                    .buttonStyle(.standard)
            }
        } else if failed {
            EmptyState("Couldn't load sleep", message: "The Mac Mini didn't answer, and there's no earlier copy on this device.") {
                Button("Try again") { Task { await load() } }
                    .buttonStyle(.standard)
            }
        } else {
            ProgressView("Loading sleep")
                .frame(maxWidth: .infinity)
                .padding(.top, Space.s7)
        }
    }

    /// Keeps what's shown while a new range loads, as the PWA does.
    private func load() async {
        let loaded = await app.load(Endpoints.sleepTrends(weeks: weeks.wrappedValue))
        if Task.isCancelled { return }
        if let d = loaded.data { data = d }
        stale = loaded.stale
        failed = loaded.data == nil
        signedOut = loaded.data == nil && loaded.auth
    }
}

