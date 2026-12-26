import DomestiqueCore
import Foundation
import Observation

/// What Settings shows from the server, loaded together so pull to refresh
/// can wait on all of it. One per Settings screen; on the Mac, each
/// Settings tab can share the same one.
@MainActor @Observable
final class SettingsModel {
    var athlete: Loaded<AthleteSettings>?
    var wake: Loaded<WakeTimes>?
    var nudges: Loaded<NotificationSettings>?
    var connections: Loaded<Connections>?
    /// This server run's background imports (Strava archives).
    var jobs: [ImportJob] = []
    /// One line at the top after connecting a provider.
    var flash: Flash?

    struct Flash: Equatable {
        var ok: Bool
        var text: String
    }

    /// Everything, in parallel.
    func loadAll(_ app: AppModel) async {
        async let me: Void = app.refreshMe()
        async let a = app.load(Endpoints.athlete())
        async let w = app.load(Endpoints.wakeTimes())
        async let n = app.load(Endpoints.notifications())
        async let c = app.load(Endpoints.connections())
        async let j: Bool = loadJobs(app)
        (athlete, wake, nudges, connections) = await (a, w, n, c)
        _ = await (me, j)
    }

    func loadAthlete(_ app: AppModel) async { athlete = await app.load(Endpoints.athlete()) }
    func loadWake(_ app: AppModel) async { wake = await app.load(Endpoints.wakeTimes()) }
    func loadNudges(_ app: AppModel) async { nudges = await app.load(Endpoints.notifications()) }
    func loadConnections(_ app: AppModel) async { connections = await app.load(Endpoints.connections()) }

    /// Reads the import jobs; true while one is still running. Not cached:
    /// a job's progress from last week means nothing.
    @discardableResult
    func loadJobs(_ app: AppModel) async -> Bool {
        if let j = try? await app.api.imports() { jobs = j.jobs }
        return jobs.contains { $0.state == .running }
    }

    /// The address the server says it is reached at, for the webhook and
    /// redirect URLs; the saved server until connections load.
    func publicBase(_ app: AppModel) -> String {
        if let b = connections?.data?.redirectBase, !b.isEmpty { return b }
        return app.serverURL?.absoluteString ?? ""
    }
}
