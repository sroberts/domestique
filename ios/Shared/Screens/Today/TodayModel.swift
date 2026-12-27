import DomestiqueCore
import Foundation
import Observation

/// Today's data and the moves it offers (Today.svelte's script): the day
/// from the server or its last copy, the live session on this device, and
/// the rides planned after today.
@MainActor @Observable
final class TodayModel {
    enum Phase: Equatable {
        /// Nothing shown yet.
        case loading
        case fresh
        /// The server couldn't be reached; the last copy is showing.
        case stale(Date)
        /// No connection and nothing saved for today.
        case none
        /// The token was refused.
        case auth
    }

    private(set) var phase: Phase = .loading
    private(set) var today: Today?
    /// The day the screen was loaded for, "YYYY-MM-DD".
    private(set) var date = localDate()
    /// A session started on this device and not finished, with its sets so far.
    private(set) var active: LocalSession?
    private(set) var activeDone = 0
    /// Every ride planned from today on, and those after today.
    private(set) var planned: [RidePlan] = []
    var upcoming: [RidePlan] { planned.filter { $0.date > date } }
    /// What the last ride-sheet save said.
    var note = ""
    private(set) var starting = false

    @ObservationIgnored private var rechecks = 0
    @ObservationIgnored private var recheck: Task<Void, Never>?

    /// While Outpost's model writes the day's call, look again a few times;
    /// the rule-based call stands meanwhile, and for good if it never answers.
    private static let recheckDelay: Duration = .seconds(20)
    private static let recheckLimit = 9

    var plan: Template? { today?.plan }
    var ride: RideView? { today?.ride }
    var isStale: Bool { if case .stale = phase { true } else { false } }

    /// Today's planned session, already finished: done, or ended early with
    /// something lifted. One where nothing counted is left to discard.
    var doneToday: Session? {
        guard let today else { return nil }
        return Self.done(today, date: date)
    }

    /// `today`'s planned session, if it was finished on `date`.
    static func done(_ today: Today, date: String) -> Session? {
        guard let plan = today.plan else { return nil }
        return today.recent.first { r in
            r.templateID == plan.id && r.finishedAt != nil && !WorkoutPlan.emptySession(r.progress)
                && localDate(Date(timeIntervalSince1970: Double(r.startedAt) / 1000)) == date
        }
    }

    var hasLoad: Bool { (today?.load?.ctl ?? 0) > 1 }

    /// The pending check-in waits as one row after Latest when it's for a
    /// workout that ended over a day ago, or one too slight to say much (a
    /// walk), so it never takes the morning's first screen. A lifting
    /// session always asks.
    func checkInLater(now: Date = .now) -> Bool {
        guard let a = today?.checkin?.activity else { return false }
        let ended = Double(a.startAt) / 1000 + Double(a.elapsedS)
        let lifting = a.sport == .strength && a.sessionID != nil
        return now.timeIntervalSince1970 - ended > 24 * 3600 || (!lifting && a.tss < 15)
    }

    /// Nothing for the side column: wide screens keep to one column rather
    /// than leave half the page blank.
    func sideEmpty(now: Date = .now) -> Bool {
        guard let today else { return true }
        return !hasLoad && today.steps == nil && today.latest.isEmpty && !(today.checkin != nil && !isStale && checkInLater(now: now))
    }

    // MARK: - Loading

    func refresh(_ app: AppModel) async {
        date = localDate()
        await loadActive(app)
        async let rides: Void = loadRides(app)
        let loaded = await app.refreshToday()
        if let t = loaded.data { today = t }
        if loaded.auth {
            phase = .auth
        } else if let at = loaded.stale {
            phase = .stale(at)
        } else if loaded.data != nil {
            phase = .fresh
            scheduleRecheck(app)
            // Keeps the workouts on the device for a start with no connection.
            let api = app.api
            Task { _ = await app.loader.load(Endpoints.templates().path) { try await api.templates() } }
        } else {
            phase = today == nil ? .none : phase
        }
        await rides
    }

    /// The live session here, if any: Resume takes the bottom bar.
    func loadActive(_ app: AppModel) async {
        let store = app.store
        let a = try? await store.activeSession()
        active = a
        activeDone = a == nil ? 0 : ((try? await store.sets(sessionID: a!.id))?.count ?? 0)
    }

    private func loadRides(_ app: AppModel) async {
        let loaded = await app.load(Endpoints.ridePlans(from: date))
        planned = loaded.data ?? []
    }

    private func scheduleRecheck(_ app: AppModel) {
        recheck?.cancel()
        guard today?.readiness.pending == true, rechecks < Self.recheckLimit else { return }
        rechecks += 1
        recheck = Task { [weak self] in
            try? await Task.sleep(for: Self.recheckDelay)
            guard !Task.isCancelled else { return }
            await self?.refresh(app)
        }
    }

    func stop() {
        recheck?.cancel()
    }

    // MARK: - Starting

    /// Starts today's plan: saved on the device before the screen moves, so
    /// a session begun offline still logs.
    func start(_ app: AppModel, nav: Navigator) async {
        guard let plan, !starting else { return }
        starting = true
        defer { starting = false }
        do {
            let id = try await SessionModel.begin(plan, app: app)
            active = try await app.store.session(id: id)
            activeDone = 0
            nav.open(.session(id: id))
        } catch {
            note = "Couldn't start the session on this device. Try again."
        }
    }

    /// "set 3 of 12"; an AMRAP circuit always has a round lined up, so its
    /// total is no total.
    var resumeText: String {
        guard let a = active else { return "" }
        let plan = a.session.plan
        let total = plan.reduce(0) { $0 + $1.sets.count }
        let open = plan.contains { $0.circuit != nil && $0.amrap == true }
        let set = open ? "\(activeDone + 1)" : "\(min(activeDone + 1, total)) of \(total)"
        return "Resume \(a.session.name) · set \(set)"
    }
}

/// An API failure in the words Today's cards use.
func todayErrorText(_ error: any Error, offline: String = "No connection. Try again when online.") -> String {
    if case .http(_, let message, _) = error as? APIError, !message.isEmpty { return message }
    return offline
}
