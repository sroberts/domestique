import Foundation

// Every /v1 route the apps call, typed: web/src/lib/api.ts, data.ts,
// templates.ts, gear.ts and the screens' own calls, plus the few reads the
// PWA never needed (sessions, recovery, sleep, one ride plan, the pending
// check-in). `Endpoints` builds the call, so the offline cache can key a GET
// by its path; the APIClient methods below send it. Writes the PWA sends
// with putJSON/postJSON don't read the answer here either: a body that
// changed shape must not turn a saved write into a failure. Band frames go
// through BandSync's Uploader, not here.

/// Activities list filter, as the Activities screen's chips.
public enum ActivityFilter: String, Sendable, CaseIterable {
    case all, ride, strength, other
}

/// Which workout a check-in is for.
public enum CheckInTarget: Hashable, Sendable {
    case session(String)
    case activity(String)

    var path: String {
        switch self {
        case .session(let id): APIPath.v1("sessions", id, "checkin")
        case .activity(let id): APIPath.v1("activities", id, "checkin")
        }
    }
}

/// What a range export holds: files made from the merged data, or the
/// originals as imported.
public enum ExportFiles: String, Sendable, CaseIterable {
    case generated, originals
}

extension Calendar {
    /// The Gregorian calendar in `calendar`'s time zone. Dates on the wire
    /// ("YYYY-MM-DD") are Gregorian whatever calendar the device is set to:
    /// on a Buddhist or Japanese one, the year would otherwise be 2569 or 8.
    public static func gregorian(like calendar: Calendar = .current) -> Calendar {
        if calendar.identifier == .gregorian { return calendar }
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        g.locale = calendar.locale
        g.firstWeekday = calendar.firstWeekday
        g.minimumDaysInFirstWeek = calendar.minimumDaysInFirstWeek
        return g
    }
}

/// The local calendar date, "YYYY-MM-DD", as api.ts's localDate.
public func localDate(_ date: Date = Date(), calendar: Calendar = .current) -> String {
    let c = Calendar.gregorian(like: calendar).dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

public enum Endpoints {
    private static func q(_ path: String, _ items: [(String, String?)]) -> String { APIPath.query(path, items) }

    // MARK: Today

    public static func today(date: String) -> Endpoint<Today> { .init(.get, q("/v1/today", [("date", date)])) }
    public static func me() -> Endpoint<Me> { .init(.get, "/v1/me") }
    /// nil with too little sleep history.
    public static func bedtime(date: String) -> Endpoint<Bedtime?> { .optional(q("/v1/bedtime", [("date", date)])) }
    public static func evening(date: String) -> Endpoint<Evening> { .init(.get, APIPath.v1("evenings", date)) }
    public static func saveEvening(date: String, _ body: EveningUpdate) -> Endpoint<Void> {
        .ignoring(.put, APIPath.v1("evenings", date), body: body)
    }
    public static func clearEvening(date: String) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("evenings", date)) }
    public static func ease(date: String, _ body: EaseRequest) -> Endpoint<Void> {
        .ignoring(.post, APIPath.v1("plans", date, "ease"), body: body)
    }
    public static func undoEase(date: String) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("plans", date, "ease")) }
    public static func dismissRunDown(date: String) -> Endpoint<Void> { .ignoring(.post, APIPath.v1("run-down", date, "dismiss")) }
    /// `week`: a Monday, or nil for this week.
    public static func weekNote(week: String? = nil) -> Endpoint<WeekNote> { .init(.get, q("/v1/week-note", [("week", week)])) }
    /// `days`: 1 to 365; the server's default is 14.
    public static func recovery(days: Int? = nil) -> Endpoint<RecoveryHistory> {
        .init(.get, q("/v1/recovery", [("days", days.map(String.init))]))
    }
    /// nil when there's nothing to ask about.
    public static func pendingCheckIn() -> Endpoint<PendingCheckIn?> { .optional("/v1/checkin/pending") }

    // MARK: Rides

    /// Rides planned from `from`, two weeks on unless `to` says otherwise.
    public static func ridePlans(from: String, to: String? = nil) -> Endpoint<[RidePlan]> {
        .init(.get, q("/v1/ride-plans", [("from", from), ("to", to)]))
    }
    public static func ridePlan(date: String) -> Endpoint<RidePlan> { .init(.get, APIPath.v1("ride-plans", date)) }
    public static func saveRidePlan(_ plan: RidePlan) -> Endpoint<Void> { .ignoring(.put, APIPath.v1("ride-plans", plan.date), body: plan) }
    public static func clearRidePlan(date: String) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("ride-plans", date)) }
    /// The same plan on another day, so a calendar block linked to it follows.
    public static func moveRidePlan(from: String, to: String) -> Endpoint<Void> {
        .ignoring(.post, APIPath.v1("ride-plans", from, "move"), body: MoveRequest(to: to))
    }

    // MARK: Workouts and plans

    public static func templates() -> Endpoint<[TemplateRow]> { .init(.get, "/v1/templates") }
    public static func template(id: String) -> Endpoint<Template> { .init(.get, APIPath.v1("templates", id)) }
    public static func saveTemplate(_ t: Template) -> Endpoint<Void> { .ignoring(.put, APIPath.v1("templates", t.id), body: t) }
    /// 409 when it's planned for `date` or later and `clearPlans` is false;
    /// the message names the dates.
    public static func deleteTemplate(id: String, date: String, clearPlans: Bool) -> Endpoint<Void> {
        .ignoring(.delete, q(APIPath.v1("templates", id), [("date", date), ("clear_plans", clearPlans ? "1" : nil)]))
    }
    /// The workout progressed from history and held or trimmed for the day.
    public static func prescribed(templateID: String, date: String) -> Endpoint<Prescribed> {
        .init(.get, q(APIPath.v1("templates", templateID, "prescribed"), [("date", date)]))
    }
    public static func parseTemplate(text: String) -> Endpoint<ParsedTemplate> {
        .init(.post, "/v1/templates/parse", body: TextRequest(text: text))
    }
    public static func exercises() -> Endpoint<[ExerciseSuggestion]> { .init(.get, "/v1/exercises") }
    public static func plan(date: String) -> Endpoint<PlanDay> { .init(.get, APIPath.v1("plans", date)) }
    public static func savePlan(date: String, templateID: String) -> Endpoint<Void> {
        .ignoring(.put, APIPath.v1("plans", date), body: PlanRequest(templateID: templateID))
    }
    public static func clearPlan(date: String) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("plans", date)) }
    public static func movePlan(from: String, to: String) -> Endpoint<Void> {
        .ignoring(.post, APIPath.v1("plans", from, "move"), body: MoveRequest(to: to))
    }

    // MARK: Sessions and sets

    /// Recent finished sessions with their progress; `limit` 1 to 200.
    public static func sessions(limit: Int? = nil) -> Endpoint<[Session]> {
        .init(.get, q("/v1/sessions", [("limit", limit.map(String.init))]))
    }
    /// The body is the session without its cursor, with `clockOffsetMs` set.
    public static func putSession(_ session: Session) -> Endpoint<SessionPutResult> {
        .init(.put, APIPath.v1("sessions", session.id), body: session)
    }
    public static func deleteSession(id: String) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("sessions", id)) }
    /// 410 (`.mergedInto`) when its session was merged away.
    public static func putSet(_ set: SetRecord) -> Endpoint<Void> { .ignoring(.put, APIPath.v1("sets", set.id), body: set) }
    public static func summary(sessionID: String) -> Endpoint<Summary> { .init(.get, APIPath.v1("sessions", sessionID, "summary")) }
    /// ms heart rate moves earlier; nil goes back to automatic.
    public static func setHRShift(sessionID: String, shiftMs: Int64?) -> Endpoint<Void> {
        .ignoring(.put, APIPath.v1("sessions", sessionID, "hr-shift"), body: HRShiftRequest(shiftMs: shiftMs))
    }
    /// What merging two sessions would make, without making it.
    public static func previewMerge(_ id: String, with other: String) -> Endpoint<MergePreview> {
        .init(.post, q(APIPath.v1("sessions", id, "merge"), [("dry_run", "1")]), body: MergeRequest(with: other))
    }
    /// Merges two sessions; the earlier is kept and named in the answer.
    public static func merge(_ id: String, with other: String) -> Endpoint<MergeResult> {
        .init(.post, APIPath.v1("sessions", id, "merge"), body: MergeRequest(with: other))
    }
    /// Merges made since `since` (epoch ms).
    public static func merges(since: Int64) -> Endpoint<[Merge]> { .init(.get, q("/v1/sessions/merged", [("since", String(since))])) }
    public static func parseLog(text: String) -> Endpoint<LoggedDraft> { .init(.post, "/v1/sessions/parse-log", body: TextRequest(text: text)) }
    public static func saveLogged(_ draft: LoggedDraft) -> Endpoint<IDResult> { .init(.post, "/v1/sessions/logged", body: draft) }

    // MARK: Exercise names and groups

    public static func exerciseAliases() -> Endpoint<[ExerciseAlias]> { .init(.get, "/v1/exercise-aliases") }
    public static func undoAlias(name: String) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("exercise-aliases", name)) }
    public static func exerciseGroups() -> Endpoint<ExerciseGroups> { .init(.get, "/v1/exercise-groups") }
    /// nil: no group.
    public static func setGroup(name: String, group: MuscleGroup?) -> Endpoint<Void> {
        .ignoring(.put, APIPath.v1("exercise-groups", name), body: GroupRequest(group: group))
    }
    /// Back to the group the name suggests.
    public static func resetGroup(name: String) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("exercise-groups", name)) }

    // MARK: Check-ins

    public static func checkIn(_ target: CheckInTarget) -> Endpoint<CheckInResponse> { .init(.get, target.path) }
    public static func saveCheckIn(_ target: CheckInTarget, _ c: CheckIn) -> Endpoint<CheckInResponse> { .init(.put, target.path, body: c) }

    // MARK: Activities

    /// A page, newest first: `before` is the last page's `nextBefore`.
    public static func activities(
        filter: ActivityFilter = .all, limit: Int = 40, before: Int64? = nil, from: Int64? = nil
    ) -> Endpoint<ActivityPage> {
        .init(.get, q("/v1/activities", [
            ("limit", String(limit)), ("sport", filter == .all ? nil : filter.rawValue),
            ("before", before.map(String.init)), ("from", from.map(String.init)),
        ]))
    }
    /// `source`: one recording alone, instead of the merged activity.
    public static func activity(id: String, source: String? = nil) -> Endpoint<ActivityDetail> {
        .init(.get, q(APIPath.v1("activities", id), [("source", source)]))
    }
    /// A stray entry kept after all.
    public static func keepActivity(id: String) -> Endpoint<Void> { .ignoring(.post, APIPath.v1("activities", id, "keep")) }
    /// The athlete says the data that looked wrong is fine.
    public static func dataOK(id: String) -> Endpoint<Void> { .ignoring(.post, APIPath.v1("activities", id, "data-ok")) }
    public static func rename(activityID: String, name: String) -> Endpoint<Void> {
        .ignoring(.put, APIPath.v1("activities", activityID, "name"), body: NameRequest(name: name))
    }
    public static func dismissNameSuggestion(activityID: String) -> Endpoint<Void> {
        .ignoring(.post, APIPath.v1("activities", activityID, "name-suggestion", "dismiss"))
    }
    public static func activityBike(id: String) -> Endpoint<ActivityBike> { .init(.get, APIPath.v1("activities", id, "bike")) }
    /// nil: on no bike of mine.
    public static func setActivityBike(id: String, bikeID: String?) -> Endpoint<Void> {
        .ignoring(.put, APIPath.v1("activities", id, "bike"), body: ActivityBikeUpdate(bikeID: bikeID))
    }
    /// Back to the bike picked automatically.
    public static func resetActivityBike(id: String) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("activities", id, "bike")) }

    // MARK: Trends and sleep

    public static func load(days: Int) -> Endpoint<LoadSeries> { .init(.get, q("/v1/load", [("days", String(days))])) }
    public static func trends() -> Endpoint<Trends> { .init(.get, "/v1/trends") }
    public static func sleepTrends(weeks: Int) -> Endpoint<SleepTrends> { .init(.get, q("/v1/sleep/trends", [("weeks", String(weeks))])) }
    /// Nights and naps from `from` to `to` (both "YYYY-MM-DD"; the server
    /// defaults to the last two weeks).
    public static func sleep(from: String? = nil, to: String? = nil) -> Endpoint<SleepRange> {
        .init(.get, q("/v1/sleep", [("from", from), ("to", to)]))
    }

    // MARK: Gear

    public static func gear() -> Endpoint<GearView> { .init(.get, "/v1/gear") }
    public static func saveBike(_ b: Bike) -> Endpoint<Void> { .ignoring(.put, APIPath.v1("gear", "bikes", b.id), body: b) }
    public static func deleteBike(id: String) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("gear", "bikes", id)) }
    /// `replaces`: the component this one takes over from, "" for none.
    public static func saveComponent(_ c: Component, replaces: String = "") -> Endpoint<Void> {
        .ignoring(.put, APIPath.v1("gear", "components", c.id), body: ComponentUpdate(component: c, replaces: replaces))
    }
    public static func deleteComponent(id: String) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("gear", "components", id)) }
    public static func saveSensor(_ s: Sensor) -> Endpoint<Void> { .ignoring(.put, APIPath.v1("gear", "sensors", s.id), body: s) }
    public static func deleteSensor(id: String) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("gear", "sensors", id)) }
    public static func gearSuggestions() -> Endpoint<GearSuggestions> { .init(.get, "/v1/gear/suggestions") }
    public static func acceptGearSuggestion(id: String) -> Endpoint<Void> { .ignoring(.post, APIPath.v1("gear", "suggestions", id, "accept")) }
    public static func dismissGearSuggestion(id: String) -> Endpoint<Void> { .ignoring(.post, APIPath.v1("gear", "suggestions", id, "dismiss")) }

    // MARK: Ask

    /// One JSON answer, not a stream; the model can take a while.
    public static func ask(_ request: AskRequest) -> Endpoint<AskResult> {
        .init(.post, "/v1/ask", body: request, timeout: APIClient.askTimeout)
    }

    // MARK: Settings

    public static func athlete() -> Endpoint<AthleteSettings> { .init(.get, "/v1/athlete") }
    public static func saveAthlete(_ o: AthleteOverrides) -> Endpoint<Void> { .ignoring(.put, "/v1/athlete", body: o) }
    public static func wakeTimes() -> Endpoint<WakeTimes> { .init(.get, "/v1/wake-times") }
    public static func saveWakeTimes(_ w: WakeTimesUpdate) -> Endpoint<Void> { .ignoring(.put, "/v1/wake-times", body: w) }
    public static func notifications() -> Endpoint<NotificationSettings> { .init(.get, "/v1/notifications") }
    public static func saveNotifications(_ n: NotificationSettings) -> Endpoint<Void> { .ignoring(.put, "/v1/notifications", body: n) }
    public static func imports() -> Endpoint<ImportJobs> { .init(.get, "/v1/imports") }
    public static func connections() -> Endpoint<Connections> { .init(.get, "/v1/connections") }
    /// Starts a sync in the background (202); poll `connections()`.
    public static func syncNow(_ p: Provider) -> Endpoint<Void> { .ignoring(.post, APIPath.v1("connections", p.rawValue, "sync")) }
    /// Data already imported stays.
    public static func disconnect(_ p: Provider) -> Endpoint<Void> { .ignoring(.delete, APIPath.v1("oauth", p.rawValue)) }
    public static func saveCredentials(_ p: Provider, _ c: CredentialsRequest) -> Endpoint<Void> {
        .ignoring(.put, APIPath.v1("connections", p.rawValue, "credentials"), body: c)
    }
    public static func deleteCredentials(_ p: Provider) -> Endpoint<Void> {
        .ignoring(.delete, APIPath.v1("connections", p.rawValue, "credentials"))
    }
    /// A new webhook token (the server has one for Wahoo only).
    public static func regenerateWebhookToken(_ p: Provider) -> Endpoint<Void> {
        .ignoring(.post, APIPath.v1("connections", p.rawValue, "webhook-token"))
    }

    // MARK: Files (for APIClient.download / data)

    public static func activityExportPath(id: String, format: ExportFormat) -> String {
        q(APIPath.v1("activities", id, "export"), [("format", format.rawValue)])
    }
    public static func sessionExportPath(id: String, format: ExportFormat) -> String {
        q(APIPath.v1("sessions", id, "export"), [("format", format.rawValue)])
    }
    public static func rawSourcePath(id: String) -> String { APIPath.v1("sources", id, "raw") }
    /// Every workout from `from` to `to` ("YYYY-MM-DD"), as one zip.
    public static func rangeExportPath(from: String, to: String, files: ExportFiles) -> String {
        q("/v1/export", [("from", from), ("to", to), ("files", files.rawValue)])
    }
    public static func worldMapPath(slug: String) -> String { APIPath.v1("worlds", slug, "map") }
}

// MARK: - Calls

extension APIClient {
    // MARK: Today

    public func today(date: String) async throws -> Today { try await send(Endpoints.today(date: date)) }
    public func me() async throws -> Me { try await send(Endpoints.me()) }
    public func bedtime(date: String) async throws -> Bedtime? { try await send(Endpoints.bedtime(date: date)) }
    public func evening(date: String) async throws -> Evening { try await send(Endpoints.evening(date: date)) }
    public func saveEvening(date: String, items: [String]) async throws {
        try await send(Endpoints.saveEvening(date: date, EveningUpdate(items: items)))
    }
    public func clearEvening(date: String) async throws { try await send(Endpoints.clearEvening(date: date)) }
    public func ease(date: String, _ body: EaseRequest) async throws { try await send(Endpoints.ease(date: date, body)) }
    public func undoEase(date: String) async throws { try await send(Endpoints.undoEase(date: date)) }
    public func dismissRunDown(date: String) async throws { try await send(Endpoints.dismissRunDown(date: date)) }
    public func weekNote(week: String? = nil) async throws -> WeekNote { try await send(Endpoints.weekNote(week: week)) }
    public func recovery(days: Int? = nil) async throws -> RecoveryHistory { try await send(Endpoints.recovery(days: days)) }
    public func pendingCheckIn() async throws -> PendingCheckIn? { try await send(Endpoints.pendingCheckIn()) }

    // MARK: Rides

    public func ridePlans(from: String, to: String? = nil) async throws -> [RidePlan] {
        try await send(Endpoints.ridePlans(from: from, to: to))
    }
    public func ridePlan(date: String) async throws -> RidePlan { try await send(Endpoints.ridePlan(date: date)) }
    public func saveRidePlan(_ plan: RidePlan) async throws { try await send(Endpoints.saveRidePlan(plan)) }
    public func clearRidePlan(date: String) async throws { try await send(Endpoints.clearRidePlan(date: date)) }
    public func moveRidePlan(from: String, to: String) async throws { try await send(Endpoints.moveRidePlan(from: from, to: to)) }

    // MARK: Workouts and plans

    public func templates() async throws -> [TemplateRow] { try await send(Endpoints.templates()) }
    public func template(id: String) async throws -> Template { try await send(Endpoints.template(id: id)) }
    public func saveTemplate(_ t: Template) async throws { try await send(Endpoints.saveTemplate(t)) }
    public func deleteTemplate(id: String, date: String, clearPlans: Bool) async throws {
        try await send(Endpoints.deleteTemplate(id: id, date: date, clearPlans: clearPlans))
    }
    public func prescribed(templateID: String, date: String) async throws -> Prescribed {
        try await send(Endpoints.prescribed(templateID: templateID, date: date))
    }
    public func parseTemplate(text: String) async throws -> ParsedTemplate { try await send(Endpoints.parseTemplate(text: text)) }
    public func exercises() async throws -> [ExerciseSuggestion] { try await send(Endpoints.exercises()) }
    public func plan(date: String) async throws -> PlanDay { try await send(Endpoints.plan(date: date)) }
    public func savePlan(date: String, templateID: String) async throws {
        try await send(Endpoints.savePlan(date: date, templateID: templateID))
    }
    public func clearPlan(date: String) async throws { try await send(Endpoints.clearPlan(date: date)) }
    public func movePlan(from: String, to: String) async throws { try await send(Endpoints.movePlan(from: from, to: to)) }

    // MARK: Sessions and sets

    public func sessions(limit: Int? = nil) async throws -> [Session] { try await send(Endpoints.sessions(limit: limit)) }
    @discardableResult
    public func putSession(_ session: Session) async throws -> SessionPutResult { try await send(Endpoints.putSession(session)) }
    public func deleteSession(id: String) async throws { try await send(Endpoints.deleteSession(id: id)) }
    public func putSet(_ set: SetRecord) async throws { try await send(Endpoints.putSet(set)) }
    public func summary(sessionID: String) async throws -> Summary { try await send(Endpoints.summary(sessionID: sessionID)) }
    public func setHRShift(sessionID: String, shiftMs: Int64?) async throws {
        try await send(Endpoints.setHRShift(sessionID: sessionID, shiftMs: shiftMs))
    }
    public func previewMerge(_ id: String, with other: String) async throws -> MergePreview {
        try await send(Endpoints.previewMerge(id, with: other))
    }
    public func merge(_ id: String, with other: String) async throws -> MergeResult { try await send(Endpoints.merge(id, with: other)) }
    public func merges(since: Int64) async throws -> [Merge] { try await send(Endpoints.merges(since: since)) }
    public func parseLog(text: String) async throws -> LoggedDraft { try await send(Endpoints.parseLog(text: text)) }
    public func saveLogged(_ draft: LoggedDraft) async throws -> IDResult { try await send(Endpoints.saveLogged(draft)) }

    // MARK: Exercise names and groups

    public func exerciseAliases() async throws -> [ExerciseAlias] { try await send(Endpoints.exerciseAliases()) }
    public func undoAlias(name: String) async throws { try await send(Endpoints.undoAlias(name: name)) }
    public func exerciseGroups() async throws -> ExerciseGroups { try await send(Endpoints.exerciseGroups()) }
    public func setGroup(name: String, group: MuscleGroup?) async throws { try await send(Endpoints.setGroup(name: name, group: group)) }
    public func resetGroup(name: String) async throws { try await send(Endpoints.resetGroup(name: name)) }

    // MARK: Check-ins

    public func checkIn(_ target: CheckInTarget) async throws -> CheckInResponse { try await send(Endpoints.checkIn(target)) }
    public func saveCheckIn(_ target: CheckInTarget, _ c: CheckIn) async throws -> CheckInResponse {
        try await send(Endpoints.saveCheckIn(target, c))
    }

    // MARK: Activities

    public func activities(
        filter: ActivityFilter = .all, limit: Int = 40, before: Int64? = nil, from: Int64? = nil
    ) async throws -> ActivityPage {
        try await send(Endpoints.activities(filter: filter, limit: limit, before: before, from: from))
    }
    public func activity(id: String, source: String? = nil) async throws -> ActivityDetail {
        try await send(Endpoints.activity(id: id, source: source))
    }
    public func keepActivity(id: String) async throws { try await send(Endpoints.keepActivity(id: id)) }
    public func dataOK(id: String) async throws { try await send(Endpoints.dataOK(id: id)) }
    public func rename(activityID: String, name: String) async throws { try await send(Endpoints.rename(activityID: activityID, name: name)) }
    public func dismissNameSuggestion(activityID: String) async throws {
        try await send(Endpoints.dismissNameSuggestion(activityID: activityID))
    }
    public func activityBike(id: String) async throws -> ActivityBike { try await send(Endpoints.activityBike(id: id)) }
    public func setActivityBike(id: String, bikeID: String?) async throws { try await send(Endpoints.setActivityBike(id: id, bikeID: bikeID)) }
    public func resetActivityBike(id: String) async throws { try await send(Endpoints.resetActivityBike(id: id)) }
    public func exportActivity(id: String, format: ExportFormat) async throws -> URL {
        try await download(Endpoints.activityExportPath(id: id, format: format))
    }
    public func rawSource(id: String) async throws -> URL { try await download(Endpoints.rawSourcePath(id: id)) }
    /// A Zwift world's map image.
    public func worldMap(slug: String) async throws -> Data { try await data(Endpoints.worldMapPath(slug: slug)) }

    // MARK: Trends and sleep

    public func load(days: Int) async throws -> LoadSeries { try await send(Endpoints.load(days: days)) }
    public func trends() async throws -> Trends { try await send(Endpoints.trends()) }
    public func sleepTrends(weeks: Int) async throws -> SleepTrends { try await send(Endpoints.sleepTrends(weeks: weeks)) }
    public func sleep(from: String? = nil, to: String? = nil) async throws -> SleepRange { try await send(Endpoints.sleep(from: from, to: to)) }

    // MARK: Gear

    public func gear() async throws -> GearView { try await send(Endpoints.gear()) }
    public func saveBike(_ b: Bike) async throws { try await send(Endpoints.saveBike(b)) }
    public func deleteBike(id: String) async throws { try await send(Endpoints.deleteBike(id: id)) }
    public func saveComponent(_ c: Component, replaces: String = "") async throws {
        try await send(Endpoints.saveComponent(c, replaces: replaces))
    }
    public func deleteComponent(id: String) async throws { try await send(Endpoints.deleteComponent(id: id)) }
    public func saveSensor(_ s: Sensor) async throws { try await send(Endpoints.saveSensor(s)) }
    public func deleteSensor(id: String) async throws { try await send(Endpoints.deleteSensor(id: id)) }
    public func gearSuggestions() async throws -> GearSuggestions { try await send(Endpoints.gearSuggestions()) }
    public func acceptGearSuggestion(id: String) async throws { try await send(Endpoints.acceptGearSuggestion(id: id)) }
    public func dismissGearSuggestion(id: String) async throws { try await send(Endpoints.dismissGearSuggestion(id: id)) }

    // MARK: Ask

    public func ask(_ question: String, history: [AskTurn] = []) async throws -> AskResult {
        try await send(Endpoints.ask(AskRequest(question: question, history: history)))
    }

    // MARK: Settings

    public func athlete() async throws -> AthleteSettings { try await send(Endpoints.athlete()) }
    public func saveAthlete(_ o: AthleteOverrides) async throws { try await send(Endpoints.saveAthlete(o)) }
    public func wakeTimes() async throws -> WakeTimes { try await send(Endpoints.wakeTimes()) }
    public func saveWakeTimes(_ w: [String: String]) async throws { try await send(Endpoints.saveWakeTimes(WakeTimesUpdate(wakeTimes: w))) }
    public func notifications() async throws -> NotificationSettings { try await send(Endpoints.notifications()) }
    public func saveNotifications(_ n: NotificationSettings) async throws { try await send(Endpoints.saveNotifications(n)) }
    public func imports() async throws -> ImportJobs { try await send(Endpoints.imports()) }
    public func connections() async throws -> Connections { try await send(Endpoints.connections()) }
    public func syncNow(_ p: Provider) async throws { try await send(Endpoints.syncNow(p)) }
    public func disconnect(_ p: Provider) async throws { try await send(Endpoints.disconnect(p)) }
    public func saveCredentials(_ p: Provider, clientID: String, clientSecret: String) async throws {
        try await send(Endpoints.saveCredentials(p, CredentialsRequest(clientID: clientID, clientSecret: clientSecret)))
    }
    public func deleteCredentials(_ p: Provider) async throws { try await send(Endpoints.deleteCredentials(p)) }
    public func regenerateWebhookToken(_ p: Provider) async throws { try await send(Endpoints.regenerateWebhookToken(p)) }
    public func exportSession(id: String, format: ExportFormat) async throws -> URL {
        try await download(Endpoints.sessionExportPath(id: id, format: format))
    }
    public func exportRange(from: String, to: String, files: ExportFiles) async throws -> URL {
        try await download(Endpoints.rangeExportPath(from: from, to: to, files: files))
    }
}
