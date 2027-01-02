import DomestiqueCore
import Foundation
import Observation
import Synchronization
#if os(iOS)
import WidgetKit
#endif

/// What a running copy of the app shares across its windows: the API, the
/// device's store and sync queue, the band, who's signed in. Where a window
/// is looking (tab, stacks, the live session) is its own `Navigator`.
///
/// Screens load through `load(_:)`, which falls back to the last copy when
/// the server can't be reached, and write sessions and sets to `store`, then
/// `engine.kick()`.
@MainActor @Observable
final class AppModel {
    @ObservationIgnored let api: APIClient
    @ObservationIgnored let store: LocalStore
    @ObservationIgnored let engine: SyncEngine
    @ObservationIgnored let loader: CacheLoader
    @ObservationIgnored let connectivity: ConnectivityTrigger
    /// The sync line's state, mirrored from `engine` once `start()` runs.
    let sync = SyncStatusModel()
    /// The Live Activity and notifications register here at launch.
    @ObservationIgnored let observers = SessionObservers()
    #if os(iOS)
    /// The Whoop band, on an iPhone; nil on an iPad.
    @ObservationIgnored let band: BandModel?
    #endif

    /// The saved server, or nil before sign-in.
    private(set) var serverURL: URL?
    private(set) var hasToken: Bool
    /// GET /v1/me, or its last copy; nil until it first loads.
    private(set) var me: Me?

    /// A server and a token are saved, so the screens can load.
    var isConfigured: Bool { serverURL != nil && hasToken }
    /// Outpost's models are on: Ask and the coach's notes show.
    var showsAsk: Bool { me?.ai == true }

    /// Read by the API client on every call, from any thread.
    @ObservationIgnored private let config: ConfigBox
    @ObservationIgnored private var started = false
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var loadingMe = false

    #if os(iOS)
    init(band: BandModel?) {
        self.band = band
        let p = Parts()
        (api, store, engine, loader, connectivity, config) = (p.api, p.store, p.engine, p.loader, p.connectivity, p.config)
        serverURL = p.server
        hasToken = p.hasToken
    }
    #else
    init() {
        let p = Parts()
        (api, store, engine, loader, connectivity, config) = (p.api, p.store, p.engine, p.loader, p.connectivity, p.config)
        serverURL = p.server
        hasToken = p.hasToken
    }
    #endif

    /// Everything the model owns, built from what's saved.
    private struct Parts {
        let api: APIClient
        let store: LocalStore
        let engine: SyncEngine
        let loader: CacheLoader
        let connectivity: ConnectivityTrigger
        let config: ConfigBox
        let server: URL?
        let hasToken: Bool

        init() {
            #if DEBUG
            AppModel.signInFromEnvironment()
            #endif
            server = AppSettings.currentServer()
            let token = TokenStore.read()
            hasToken = token?.isEmpty == false
            let config = ConfigBox(server.flatMap { s in token.map { ServerConfig(base: s, token: $0) } })
            self.config = config
            api = APIClient(config: { config.value })
            store = AppModel.openStore()
            engine = SyncEngine(
                store: store, transport: APISyncTransport(api: api), classify: AppModel.classify,
                clockOffset: { ClockOffset.shared.current })
            loader = CacheLoader(store: store, classify: AppModel.classify)
            connectivity = ConnectivityTrigger(engine: engine)
        }
    }

    /// The store on disk, or a throwaway one if that can't open, so the app
    /// still runs (online only) rather than crashing at launch.
    nonisolated fileprivate static func openStore() -> LocalStore {
        if let store = try? LocalStore() { return store }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("domestique-\(UUID().uuidString).sqlite")
        do { return try LocalStore(url: tmp) } catch {
            fatalError("Couldn't open a local store: \(error)")
        }
    }

    #if DEBUG
    /// Debug builds only: DOMESTIQUE_DEBUG_SERVER and DOMESTIQUE_DEBUG_TOKEN
    /// (SIMCTL_CHILD_… for `simctl launch`) sign in without typing, so a
    /// headless simulator can get past the sign-in screen.
    nonisolated fileprivate static func signInFromEnvironment() {
        let env = ProcessInfo.processInfo.environment
        guard let s = env["DOMESTIQUE_DEBUG_SERVER"], let url = AppSettings.normalize(s),
              let t = env["DOMESTIQUE_DEBUG_TOKEN"], !t.isEmpty
        else { return }
        try? TokenStore.save(t)
        AppSettings.save(url)
    }
    #endif

    /// How the queue and the cache treat an API failure.
    nonisolated static func classify(_ error: any Error) -> SyncFailure {
        guard let e = error as? APIError else { return .server }
        switch e {
        case .offline: return .offline
        case .auth, .notConfigured: return .auth
        case .http(let status, let message, _) where (400..<500).contains(status):
            return .rejected(status: status, message: message)
        case .mergedInto(let id): return .mergedInto(id)
        case .http, .decoding: return .server
        }
    }

    // MARK: - Lifecycle

    /// Starts sync and the network watch. Safe to call from every window.
    func start() {
        guard !started else { return }
        started = true
        connectivity.start()
        let (sync, engine) = (sync, engine)
        following = Task { await sync.follow(engine) }
        Task {
            await engine.start()
            await refreshMe()
        }
    }

    /// The app came to the front: drain, look for merges, and on a phone
    /// sync the band.
    func becameActive() {
        #if os(iOS)
        let hasBand = band != nil
        #else
        let hasBand = false
        #endif
        let work = ForegroundWork.becameActive(hasBand: hasBand, configured: isConfigured, haveMe: me != nil)
        #if os(iOS)
        if work.syncBand, let band { Task { await band.sync(.foreground) } }
        #endif
        if work.drainQueue {
            engine.kick()
            let engine = engine
            Task { await engine.followMerges() }
        }
        if work.loadMe { Task { await refreshMe() } }
    }

    /// A background refresh: the band, the queue, then Today for the widgets.
    func backgroundRefresh() async {
        #if os(iOS)
        if let band { await band.sync(.refresh) }
        #endif
        guard isConfigured else { return }
        await engine.flush()
        _ = await refreshToday()
    }

    // MARK: - Loading

    /// GETs `endpoint` through the read-through cache: fresh when the server
    /// answers, else the last copy with its date (`Loaded.stale`).
    func load<T: Codable & Sendable>(_ endpoint: Endpoint<T>) async -> Loaded<T> {
        let api = api
        return await loader.load(endpoint.path) { try await api.send(endpoint) }
    }

    func refreshMe() async {
        // Launch and coming to the front both ask; one call answers both.
        guard isConfigured, !loadingMe else { return }
        loadingMe = true
        defer { loadingMe = false }
        let loaded = await load(Endpoints.me())
        if let m = loaded.data, m != me { me = m }
    }

    /// Loads today's Today and hands a fresh one to the widgets.
    func refreshToday() async -> Loaded<Today> {
        let loaded = await load(Endpoints.today(date: localDate()))
        if let today = loaded.data, loaded.stale == nil {
            publishWidgets(today)
            DeviceServices.todayLoaded(today, app: self)
        }
        return loaded
    }

    /// Writes widget.json and reloads the widgets, only when what they show
    /// changed: reloads come out of a daily budget.
    func publishWidgets(_ today: Today) {
        let next = WidgetSnapshot(today: today)
        if var old = WidgetSnapshot.read() {
            old.updatedAt = next.updatedAt
            if old == next { return }
        }
        try? next.write()
        #if os(iOS)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    // MARK: - Server and token

    /// Saves the server and token and lets the queue go again. An empty
    /// token removes the saved one.
    func signIn(server: URL, token: String) throws {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        // The token first: a server saved without its token would be a
        // server nothing can reach.
        if t.isEmpty { TokenStore.delete() } else { try TokenStore.save(t) }
        AppSettings.save(server)
        config.value = t.isEmpty ? nil : ServerConfig(base: server, token: t)
        if serverURL != server {
            serverURL = server
            // Spotlight items name the old server's workouts and rides.
            Task { await SpotlightIndex.clear() }
        }
        hasToken = !t.isEmpty
        me = nil
        guard hasToken else { return }
        let engine = engine
        Task {
            await engine.resume()
            await refreshMe()
        }
        #if os(iOS)
        band?.upload()
        #endif
    }

    /// The outcome of checking a server and token before saving them.
    enum Check: Equatable {
        case ok(Me)
        case failed(String)
    }

    /// Asks `server` who `token` belongs to, without saving either.
    func check(server: URL, token: String) async -> Check {
        let cfg = ServerConfig(base: server, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        let client = APIClient(config: { cfg })
        do {
            return .ok(try await client.me())
        } catch let e as APIError {
            return .failed(Self.checkMessage(e))
        } catch {
            return .failed("Couldn't check. Try again.")
        }
    }

    static func checkMessage(_ e: APIError) -> String {
        switch e {
        case .notConfigured: "Enter the server and a token."
        case .offline: "Couldn't reach Domestique. Check the address, and that this device is on the tailnet."
        case .auth: "The token wasn't accepted. Make a new one on your Outpost account page."
        case .http(let status, _, _): "The server answered with an error (HTTP \(status))."
        case .mergedInto, .decoding: "Something answered, but not Domestique. Check the address."
        }
    }
}

/// The server and token as the API client reads them, from any thread.
private final class ConfigBox: Sendable {
    private let state: Mutex<ServerConfig?>

    init(_ value: ServerConfig?) {
        state = Mutex(value)
    }

    var value: ServerConfig? {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }
}

/// The sync queue's calls, over the API client.
private struct APISyncTransport: SyncTransport {
    let api: APIClient

    func putSession(_ s: Session, clockOffsetMs: Int64) async throws { _ = try await api.putSession(s) }
    func putSet(_ s: SetRecord) async throws { try await api.putSet(s) }
    func deleteSession(id: String) async throws { try await api.deleteSession(id: id) }
    func merges(since: Int64) async throws -> [Merge] { try await api.merges(since: since) }
    func summary(id: String) async throws -> Summary { try await api.summary(sessionID: id) }
}
