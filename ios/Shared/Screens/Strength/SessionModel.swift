import DomestiqueCore
import Foundation
import Observation
import SwiftUI

/// The live session on screen: a `LiveWorkout` and the device it's kept on.
/// Every step changes a copy, writes what changed to the LocalStore, and
/// only then shows the copy, so the screen never shows a set the phone
/// hasn't kept. Set and session saves kick the sync queue; the cursor alone
/// never syncs.
@MainActor @Observable
final class SessionModel {
    enum Status: Equatable {
        case loading
        /// Not on this device: sessions are logged on the phone that started them.
        case missing
        case live
        /// Finished, here or before it opened: the summary shows instead.
        case finished
        /// Thrown away: the screen closes.
        case discarded
    }

    let id: String
    private(set) var status: Status = .loading
    /// The session, once loaded.
    private(set) var w: LiveWorkout?
    /// A step is being written; the controls wait for it.
    private(set) var busy = false
    /// The last step didn't go through.
    var failed: String?
    /// The clock the screen reads, in epoch ms, ticking while it's open.
    private(set) var now = SessionModel.clockNow()
    /// What the last End circuit did ("Circuit A ended."), shown with its undo.
    private(set) var ended: String?
    private var endedName = ""
    /// Bumped when a set is logged and when rest runs out, for haptics.
    private(set) var setsLogged = 0
    private(set) var restOverCount = 0
    /// Live heart rate from the band, when it's streaming.
    var bpm: Int? {
        didSet { if bpm != oldValue { publishLive() } }
    }

    @ObservationIgnored private let store: LocalStore
    @ObservationIgnored private let engine: SyncEngine
    @ObservationIgnored private let observers: SessionObservers
    @ObservationIgnored private let chime: RestChime
    /// The rest period (its phase start) already signalled as over.
    @ObservationIgnored private var alerted: Int64?
    /// The cap deadline already called as time.
    @ObservationIgnored private var timeCalled: Int64?

    init(id: String, app: AppModel, chime: RestChime = .shared) {
        self.id = id
        store = app.store
        engine = app.engine
        observers = app.observers
        self.chime = chime
    }

    static func clockNow() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }

    // MARK: - Loading and the clock

    func load() async {
        do {
            guard let s = try await store.session(id: id) else {
                status = .missing
                return
            }
            if s.session.finishedAt != nil {
                status = .finished
                return
            }
            w = LiveWorkout(session: s, sets: try await store.sets(sessionID: id))
            // A rest that ran out while the screen was closed was signalled then.
            if let w, w.restOver(now: Self.clockNow()) { alerted = w.cursor.phaseStartedAt }
            status = .live
            Self.openModels[id] = WeakSessionModel(model: self)
            publishLive()
        } catch {
            status = .missing
        }
    }

    /// Ticks the clock until the screen goes, a few times a second so the
    /// rest bar drains smoothly, and acts on what time does: rest running
    /// out, a capped AMRAP's time coming up.
    func runClock() async {
        while !Task.isCancelled {
            now = Self.clockNow()
            await tick()
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private func tick() async {
        guard status == .live, let w else { return }
        let c = w.cursor
        if w.restOver(now: now), alerted != c.phaseStartedAt {
            alerted = c.phaseStartedAt
            restOverCount &+= 1
            chime.play()
            announce(w.restOverAnnouncement)
        }
        // A capped AMRAP's time is up mid-set: the set is finished first.
        if let cap = w.capClock, let deadline = cap.deadline, now >= deadline, c.phase == .active, timeCalled != deadline {
            timeCalled = deadline
            restOverCount &+= 1
            chime.play()
            announce("Time. Finish this set: \(w.circuitName(cap.circuit)) ends after it.")
        }
        if !busy, w.capDue(now) {
            await act { w, now in w.endAtCap(now: now) }
        }
    }

    // MARK: - Steps

    func startSet() async { await act { w, now in w.startSet(now: now) } }

    func finishSet() async {
        chime.prepare() // a tap: the rest-over chime is ready when it's due
        let before = w?.sets.count ?? 0
        await act { w, now in w.finishSet(now: now) }
        if (w?.sets.count ?? 0) > before { setsLogged &+= 1 }
    }

    /// Logs a set lifted without Start set being tapped (the Lock Screen's
    /// Set done): it's taken to have started when the athlete was free to
    /// lift, as rest ran out (or when the rest began, if Set done came
    /// sooner), so it isn't logged as a zero-length tap that never counts.
    func logLifted() async {
        chime.prepare()
        let before = w?.sets.count ?? 0
        await act { w, now in
            let c = w.cursor
            let restEnd = c.phase == .rest ? c.phaseStartedAt + Int64(c.restS) * 1000 : c.phaseStartedAt
            let began = restEnd < now ? restEnd : min(c.phaseStartedAt, now)
            let started = w.startSet(now: began)
            guard !started.isEmpty else { return started }
            // The start is a cursor write; finishing writes at least as much.
            let finished = w.finishSet(now: now)
            return finished.isEmpty ? started : finished
        }
        if (w?.sets.count ?? 0) > before { setsLogged &+= 1 }
    }

    func adjustLast(_ field: LiveWorkout.Field, by delta: Double) async {
        await act { w, now in w.adjustLast(field, by: delta, now: now) }
    }

    func adjustNext(_ dir: Int) async { await act { w, _ in w.adjustNext(dir) } }

    func addRest(_ seconds: Int) async { await act { w, _ in w.addRest(seconds) } }

    func skipExercise() async { await act { w, now in w.skipExercise(now: now) } }

    func addRound() async {
        guard let circ = w?.roundsDone, let name = w?.circuitName(circ) else { return }
        if await act({ w, now in w.addRound(now: now) }) {
            announce("\(name): round \(circ.rounds + 1) added.")
        }
    }

    func endCircuit() async {
        guard let e = w?.endable, let name = w?.circuitName(e.circuit) else { return }
        if await act({ w, now in w.endCircuit(now: now) }) {
            endedName = name
            ended = "\(name) ended."
            announce("\(name) ended after \(Format.roundsText(e.rounds)). Undo is offered until the next set starts.")
        }
    }

    func undoEndCircuit() async {
        if await act({ w, now in w.undoEndCircuit(now: now) }) {
            announce("\(endedName) is back on.")
            ended = nil
        }
    }

    func finish() async {
        if await act({ w, now in w.finish(now: now) }) {
            status = .finished
            await observers.ended(id)
        }
    }

    func discard() async {
        if await act({ w, _ in w.discard() }) {
            status = .discarded
            await observers.ended(id)
        }
    }

    /// Runs one step: on a copy, written to the store, then shown. A step
    /// that fails leaves the screen as the store has it. True when it went
    /// through.
    @discardableResult
    private func act(_ step: (inout LiveWorkout, Int64) -> SessionWrites) async -> Bool {
        guard !busy, var next = w else { return false }
        busy = true
        defer { busy = false }
        failed = nil
        let writes = step(&next, Self.clockNow())
        do {
            try await write(writes, next)
        } catch {
            // Kept on this device either way: say so, so nothing looks lost.
            let message = "That didn't go through. Your sets are still here; try again."
            failed = message
            announce(message)
            await reload()
            return false
        }
        w = next
        if writes.kicks { engine.kick() }
        // Any step can be where a capped AMRAP runs out.
        if next.capEnded != nil { capEnded() }
        // A later change to the plan: the undo is gone.
        if next.unended == nil { ended = nil }
        publishLive()
        return true
    }

    private func write(_ writes: SessionWrites, _ next: LiveWorkout) async throws {
        if writes.discard {
            try await store.discardSession(id: id)
            return
        }
        for s in writes.sets { try await store.saveSet(s) }
        switch writes.record {
        case .session: try await store.saveSession(next.session)
        case .cursor: try await store.saveCursor(next.session)
        case .none: break
        }
    }

    /// Back to what the store has, after a write that failed part way.
    private func reload() async {
        guard let s = try? await store.session(id: id), let sets = try? await store.sets(sessionID: id) else { return }
        w = LiveWorkout(session: s, sets: sets)
    }

    /// Says a capped AMRAP ended at its cap, and how it scored.
    private func capEnded() {
        guard var w, let k = w.capEnded else { return }
        let name = w.circuitName(k)
        let score = w.amrapRounds.first { $0.circuit.start == k.start }
        endedName = name
        ended = "Time: \(name) ended."
        announce("Time. \(name) ended after \(Format.roundsText(score?.rounds ?? 0)). Undo to keep going past the cap, until the next set starts.")
        if timeCalled != w.capClock?.deadline {
            restOverCount &+= 1
            chime.play()
        }
        w.capEnded = nil
        self.w = w
    }

    // MARK: - Telling others

    /// Hands the Live Activity and notifications where the session is.
    private func publishLive() {
        guard status == .live, let state = w?.liveState(bpm: bpm) else { return }
        let observers = observers
        Task { await observers.update(state) }
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    #if DEBUG
    /// Debug builds only: DOMESTIQUE_DEBUG_STEPS (a comma list: start,
    /// finish, rest+, rest-, next+, next-, fix+, reps-, skip, end, undo,
    /// round, done) taps through the session a step every
    /// DOMESTIQUE_DEBUG_STEP_SECONDS (default 3), so a headless simulator
    /// can be walked through it and screenshotted.
    func runDebugSteps() async {
        let env = ProcessInfo.processInfo.environment
        guard let list = env["DOMESTIQUE_DEBUG_STEPS"] else { return }
        let gap = Double(env["DOMESTIQUE_DEBUG_STEP_SECONDS"] ?? "") ?? 3
        for step in list.split(separator: ",") {
            try? await Task.sleep(for: .seconds(gap))
            guard !Task.isCancelled, status == .live else { return }
            switch step {
            case "start": await startSet()
            case "finish": await finishSet()
            case "rest+": await addRest(15)
            case "rest-": await addRest(-15)
            case "next+": await adjustNext(1)
            case "next-": await adjustNext(-1)
            case "fix+": await adjustLast(.weight, by: 2.5)
            case "reps-": await adjustLast(.reps, by: -1)
            case "skip": await skipExercise()
            case "end": await endCircuit()
            case "undo": await undoEndCircuit()
            case "round": await addRound()
            case "done": await finish()
            default: break
            }
        }
    }
    #endif

    // MARK: - Open sessions

    /// The live models by session id, held weakly, so a Live Activity button
    /// steps the model the session screen shows rather than a second copy.
    private static var openModels: [String: WeakSessionModel] = [:]

    /// The live model for `id`, if one is loaded (its screen is open).
    static func loaded(_ id: String) -> SessionModel? {
        guard let m = openModels[id]?.model, m.status == .live else {
            openModels[id] = nil
            return nil
        }
        return m
    }

    // MARK: - Starting

    /// Starts a workout: the session is saved (and queued) before anything
    /// shows it. Returns its id, for `Navigator.open(.session(id:))`.
    static func begin(_ t: Template, app: AppModel, id: String = WorkoutPlan.newId()) async throws -> String {
        let s = WorkoutPlan.newSession(t, now: clockNow(), id: id)
        try await app.store.saveSession(s)
        app.engine.kick()
        return s.id
    }
}

private struct WeakSessionModel {
    weak var model: SessionModel?
}
