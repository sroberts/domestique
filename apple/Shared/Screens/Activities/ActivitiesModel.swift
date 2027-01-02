import DomestiqueCore
import DomestiqueDesign
import Foundation
import Observation

/// The Activities list's pages (Activities.svelte): 40 at a time, newest
/// first, through the offline cache, so the last pages seen still show
/// without a connection.
@MainActor @Observable
final class ActivitiesModel {
    private(set) var rows: [ActivityRow] = []
    /// `before` for the next page; 0 when this is the last.
    private(set) var next: Int64 = 0
    private(set) var loading = false
    /// The first page has answered, from the network or the cache.
    private(set) var loaded = false
    /// When the copy on screen was saved, if it isn't fresh.
    private(set) var stale: Date?
    /// The network failed and there was no copy.
    private(set) var failed = false
    /// The token was refused.
    private(set) var auth = false

    /// Bumped by every reset, so a reply for a filter the athlete has
    /// already left doesn't land.
    @ObservationIgnored private var generation = 0

    /// The first page for `filter`, replacing what's shown.
    func reload(_ app: AppModel, filter: ActivityFilter) async {
        generation += 1
        await fetch(app, filter: filter, before: nil, generation: generation)
    }

    /// The next page, added to the end.
    func more(_ app: AppModel, filter: ActivityFilter) async {
        guard !loading, next > 0, loaded else { return }
        await fetch(app, filter: filter, before: next, generation: generation)
    }

    private func fetch(_ app: AppModel, filter: ActivityFilter, before: Int64?, generation gen: Int) async {
        loading = true
        let res = await app.load(Endpoints.activities(filter: filter, before: before))
        guard gen == generation else { return }
        if let page = res.data {
            if before == nil {
                rows = page.activities
            } else {
                // A page can overlap the last when a ride lands meanwhile.
                let have = Set(rows.map(\.id))
                rows += page.activities.filter { !have.contains($0.id) }
            }
            next = page.nextBefore
        }
        stale = res.stale
        failed = res.error
        auth = res.auth
        loading = false
        loaded = true
    }

    /// A row gone from the server (a discarded session).
    func remove(_ id: String) {
        rows.removeAll { $0.id == id }
    }

    // MARK: Weeks

    /// One ISO week (Monday start) of rows, with its totals.
    struct Week: Identifiable {
        let id: Date
        let label: String
        var rows: [ActivityRow] = []
        var hours = 0.0
        var tss = 0.0
        var km = 0.0
        var load: [SportKind: Double] = [:]

        /// "6 h 10 · 120 km · 380 TSS".
        var totals: String {
            [Format.duration(hours * 3600), km >= 1 ? "\(Int(Format.jsRound(km))) km" : "", "\(Int(Format.jsRound(tss))) TSS"]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
        }

        /// The kit stripe's parts: the week's load by sport.
        var stripe: [(kind: SportKind, load: Double)] {
            SportKind.allCases.map { ($0, load[$0] ?? 0) }
        }
    }

    /// The week stripe is full at this load.
    static let weekFull = 500.0

    static func weeks(_ rows: [ActivityRow], now: Date = .now, calendar base: Calendar = .current) -> [Week] {
        var cal = base
        cal.firstWeekday = 2
        func monday(_ d: Date) -> Date { cal.dateInterval(of: .weekOfYear, for: d)?.start ?? cal.startOfDay(for: d) }
        let thisMonday = monday(now)
        let lastMonday = cal.date(byAdding: .day, value: -7, to: thisMonday) ?? thisMonday
        var out: [Week] = []
        for r in rows {
            let m = monday(Date(timeIntervalSince1970: Double(r.startAt) / 1000))
            if out.last?.id != m {
                let label = m == thisMonday ? "This week" : m == lastMonday ? "Last week" : "Week of \(Format.day(m, calendar: cal))"
                out.append(Week(id: m, label: label))
            }
            let i = out.count - 1
            out[i].rows.append(r)
            out[i].hours += Double(r.movingS > 0 ? r.movingS : r.elapsedS) / 3600
            out[i].tss += r.tss
            let kind = SportKind(sport: r.sport.rawValue)
            out[i].load[kind, default: 0] += r.tss
            if kind == .ride { out[i].km += r.distanceM / 1000 }
        }
        return out
    }
}
