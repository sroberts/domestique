import DomestiqueCore
import Foundation
import Observation

/// The Summary screen's state (Summary.svelte's script): the server's
/// summary with this device's unsynced edits laid over it, or, when the
/// server can't help, what the device has. Set edits go through the outbox
/// like the live session's; heart rate alignment and merging need the
/// server, as in the PWA.
@MainActor @Observable
final class SummaryModel {
    enum Source { case server, local }
    enum Problem { case offline, auth, unsynced, missing }

    let id: String
    private(set) var summary: Summary?
    private(set) var source: Source?
    private(set) var problem: Problem?
    /// When the server copy shown was fetched, if it's a saved one.
    private(set) var stale: Date?
    private(set) var checkIn: CheckInResponse?
    /// This session's sets and changes still to upload ("2 sets").
    private(set) var waiting = ""
    /// The first load has answered, one way or another.
    private(set) var loaded = false
    /// Merged into another session since: the screen moves there.
    private(set) var mergedInto: String?

    /// This device's copy of the session, and its sets (edits made here to
    /// a server session's sets are kept even when the session isn't).
    private var local: LocalSession?
    private var localSets: [SetRecord] = []
    private var aiPolls = 0
    private var loading = false

    init(id: String) {
        self.id = id
    }

    /// Fresh from the server: the buttons that need it can show.
    var isLive: Bool { source == .server && stale == nil }

    /// Lay a summary in, for previews.
    init(preview: Summary, source: Source = .server) {
        id = preview.session.id
        summary = preview
        self.source = source
        loaded = true
    }

    // MARK: Loading

    func load(_ app: AppModel) async {
        guard !loading else { return }
        loading = true
        defer {
            loading = false
            loaded = true
        }
        local = try? await app.store.session(id: id)
        localSets = (try? await app.store.sets(sessionID: id)) ?? []
        let endpoint = Endpoints.summary(sessionID: id)
        do {
            var s = try await app.api.send(endpoint)
            try? await app.store.putCacheValue(s, key: endpoint.cacheKey)
            overlay(&s)
            summary = s
            source = .server
            stale = nil
            problem = nil
            if s.session.finishedAt != nil, checkIn == nil {
                checkIn = try? await app.api.checkIn(.session(s.session.id))
            }
        } catch APIError.mergedInto(let into) {
            // That's where it lives now.
            await app.engine.followMerges(force: true)
            mergedInto = into
        } catch {
            let e = error as? APIError
            let notFound = e?.status == 404
            if local != nil {
                summary = localSummary()
                source = .local
                stale = nil
            } else if !notFound, summary == nil || stale != nil,
                      let cached = try? await app.store.cachedValue(Summary.self, key: endpoint.cacheKey) {
                var s = cached.value
                overlay(&s)
                summary = s
                source = .server
                stale = cached.savedAt
            }
            problem = switch e {
            case .auth, .notConfigured: .auth
            case .http(404, _, _): local != nil ? .unsynced : .missing
            default: .offline
            }
        }
        await countWaiting(app.store)
    }

    /// Poll while heart rate hasn't arrived or the server can't be reached,
    /// and for a few minutes while Outpost's models write the note and the
    /// set efforts.
    func shouldPoll() -> Bool {
        let aiPending = (summary?.note?.pending == true || summary?.effortsPending == true) && aiPolls < 18
        if aiPending && summary?.hrStatus != .pending { aiPolls += 1 }
        return summary?.hrStatus == .pending || problem != nil || aiPending
    }

    /// Local edits that haven't reached the server win; a finish the server
    /// hasn't heard of yet comes from the device, with its plan (an AMRAP
    /// round lined up but never started is cut when it finishes).
    private func overlay(_ s: inout Summary) {
        guard !localSets.isEmpty || local != nil else { return }
        let mine = Dictionary(localSets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        s.sets = s.sets.map { x in
            if let l = mine[x.id], l.updatedAt > x.updatedAt { return l }
            return x
        }
        let have = Set(s.sets.map(\.id))
        s.sets += localSets.filter { !have.contains($0.id) }
        s.sets.sort { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }
        if let local, let finished = local.session.finishedAt, s.session.finishedAt == nil {
            s.session.finishedAt = finished
            s.session.plan = local.session.plan
        }
        Self.recompute(&s)
        s.progress = WorkoutPlan.progressOf(s.session.plan, s.sets)
    }

    private static func recompute(_ s: inout Summary) {
        s.volumeKg = s.sets.reduce(0) { $0 + Double($1.reps) * $1.weightKg }
        s.totalReps = s.sets.reduce(0) { $0 + $1.reps }
    }

    /// What the device can build when the server can't help: the sets, no
    /// heart rate yet.
    private func localSummary() -> Summary? {
        guard let local else { return nil }
        let sets = localSets
        let start = local.session.startedAt
        let end = local.session.finishedAt ?? sets.last?.endedAt ?? start
        let body = LocalSummaryBody(
            session: local.session, sets: sets, durationS: Int(Format.jsRound(Double(end - start) / 1000)),
            volumeKg: sets.reduce(0) { $0 + Double($1.reps) * $1.weightKg }, totalReps: sets.reduce(0) { $0 + $1.reps },
            setStats: sets.indices.map { i in
                let next = sets.indices.contains(i + 1) ? sets[i + 1] : nil
                let rest = next.map { Int(Format.jsRound(Double($0.startedAt - sets[i].endedAt) / 1000)) } ?? 0
                return .init(setID: sets[i].id, restS: rest)
            },
            progress: WorkoutPlan.progressOf(local.session.plan, sets))
        // Summary has no public memberwise init: round-trip it as the server
        // would send it.
        guard let data = try? JSONEncoder().encode(body) else { return nil }
        return try? JSONDecoder().decode(Summary.self, from: data)
    }

    private func countWaiting(_ store: LocalStore) async {
        guard let entries = try? await store.outbox() else { return }
        let setIDs = Set((summary?.sets ?? localSets).map(\.id))
        let mine = entries.filter { e in
            e.rejected == nil && (e.kind == .set ? setIDs.contains(e.id) : e.id == id)
        }
        let w = Pending.countWaiting(mine.map { ($0.kind.rawValue, $0.id) }) { setIDs.contains($0) ? self.id : nil }
        let text = Pending.waitingNoun(w.sets, w.others)
        if waiting != text { waiting = text }
    }

    // MARK: Editing a set

    /// Steps a set's reps or weight, as the live session's correction does:
    /// 1 kg steps under 20 kg, 2.5 kg above. Saved on the device and queued.
    func step(_ setID: String, weight: Bool, by dir: Int, app: AppModel) async {
        guard var s = summary, let i = s.sets.firstIndex(where: { $0.id == setID }) else { return }
        var x = s.sets[i]
        if weight {
            let kgStep = x.weightKg + (dir < 0 ? -0.01 : 0) < 20 ? 1.0 : 2.5
            x.weightKg = min(1000, max(0, x.weightKg + Double(dir) * kgStep))
        } else {
            x.reps = min(100, max(0, x.reps + dir))
        }
        x.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        // Shown before the save, so a tap that lands while this one saves
        // steps from it, and a poll meanwhile lays it over the server's copy.
        let old = s.sets[i]
        let oldLocal = localSets.first { $0.id == x.id }
        if let j = localSets.firstIndex(where: { $0.id == x.id }) { localSets[j] = x } else { localSets.append(x) }
        s.sets[i] = x
        Self.recompute(&s)
        summary = s
        do {
            try await app.store.saveSet(x)
        } catch {
            // Not kept: back as it was, unless a later step changed it since.
            if var cur = summary, let k = cur.sets.firstIndex(where: { $0.id == setID }), cur.sets[k] == x {
                cur.sets[k] = old
                Self.recompute(&cur)
                summary = cur
            }
            if let j = localSets.firstIndex(where: { $0.id == setID }), localSets[j] == x {
                if let oldLocal { localSets[j] = oldLocal } else { localSets.remove(at: j) }
            }
            return
        }
        app.engine.kick()
        await countWaiting(app.store)
    }

    // MARK: Discarding

    /// Gone from this device now, and from the server when the queue drains.
    func discard(_ app: AppModel) async -> Bool {
        do {
            try await app.store.discardSession(id: id)
        } catch {
            return false
        }
        app.engine.kick()
        return true
    }
}

/// A summary as the server would send it, built on the device.
private struct LocalSummaryBody: Encodable {
    struct Stat: Encodable {
        let setID: String
        let restS: Int

        enum CodingKeys: String, CodingKey {
            case setID = "set_id"
            case restS = "rest_s"
            case hasHR = "has_hr"
            case peakBPM = "peak_bpm"
            case avgBPM = "avg_bpm"
            case zone
            case recoveryDrop = "recovery_drop"
            case recoveryWindowS = "recovery_window_s"
        }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(setID, forKey: .setID)
            try c.encode(restS, forKey: .restS)
            try c.encode(false, forKey: .hasHR)
            for k in [CodingKeys.peakBPM, .avgBPM, .zone, .recoveryDrop, .recoveryWindowS] { try c.encode(0, forKey: k) }
        }
    }

    let session: Session
    let sets: [SetRecord]
    let durationS: Int
    let volumeKg: Double
    let totalReps: Int
    let setStats: [Stat]
    let progress: SessionProgress

    enum CodingKeys: String, CodingKey {
        case session, sets, hr, zones, progress
        case hrStatus = "hr_status"
        case maxHR = "max_hr"
        case durationS = "duration_s"
        case volumeKg = "volume_kg"
        case totalReps = "total_reps"
        case peakBPM = "peak_bpm"
        case avgBPM = "avg_bpm"
        case zoneSeconds = "zone_seconds"
        case setStats = "set_stats"
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(session, forKey: .session)
        try c.encode(sets, forKey: .sets)
        try c.encode([HRSample](), forKey: .hr)
        // Heart rate needs the server; until then, the PWA's placeholders.
        try c.encode("pending", forKey: .hrStatus)
        try c.encode(190, forKey: .maxHR)
        try c.encode([95, 114, 133, 152, 171], forKey: .zones)
        try c.encode(durationS, forKey: .durationS)
        try c.encode(volumeKg, forKey: .volumeKg)
        try c.encode(totalReps, forKey: .totalReps)
        try c.encode(0, forKey: .peakBPM)
        try c.encode(0, forKey: .avgBPM)
        try c.encode([0, 0, 0, 0, 0, 0], forKey: .zoneSeconds)
        try c.encode(setStats, forKey: .setStats)
        try c.encode(progress, forKey: .progress)
    }
}
