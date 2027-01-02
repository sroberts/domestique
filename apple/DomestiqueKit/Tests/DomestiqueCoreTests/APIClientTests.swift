import Foundation
import Synchronization
import Testing

@testable import DomestiqueCore

// APIClient against a stubbed server: a URLProtocol on the test's own
// ephemeral session, never URLSession.shared. Each test gets its own host so
// the suites can run in parallel.

/// What the stub server answers with.
struct StubReply: Sendable {
    var status: Int = 200
    var headers: [String: String] = ["Content-Type": "application/json"]
    var body = Data()
    /// Thrown instead of answering.
    var error: URLError?

    static func json(_ s: String, status: Int = 200, headers: [String: String] = [:]) -> StubReply {
        StubReply(status: status, headers: ["Content-Type": "application/json; charset=utf-8"].merging(headers) { $1 }, body: Data(s.utf8))
    }
}

/// A request as the server saw it, body included.
struct SeenRequest: Sendable {
    var method: String
    var url: URL
    var headers: [String: String]
    var body: Data
}

final class StubProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (SeenRequest) -> StubReply
    private static let handlers = Mutex<[String: Handler]>([:])

    static func register(host: String, _ handler: @escaping Handler) {
        handlers.withLock { $0[host] = handler }
    }

    static func unregister(host: String) {
        _ = handlers.withLock { $0.removeValue(forKey: host) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let handler = Self.handlers.withLock({ $0[url.host ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let seen = SeenRequest(
            method: request.httpMethod ?? "GET", url: url,
            headers: request.allHTTPHeaderFields ?? [:], body: Self.body(of: request)
        )
        let reply = handler(seen)
        if let e = reply.error {
            client?.urlProtocol(self, didFailWithError: e)
            return
        }
        let resp = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        if !reply.body.isEmpty { client?.urlProtocol(self, didLoad: reply.body) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func body(of r: URLRequest) -> Data {
        if let d = r.httpBody { return d }
        guard let stream = r.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 64 * 1024)
        while stream.hasBytesAvailable {
            let n = stream.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            out.append(buf, count: n)
        }
        return out
    }
}

/// The requests a stub host saw.
final class Recorder: Sendable {
    private let requests = Mutex<[SeenRequest]>([])
    func add(_ r: SeenRequest) { requests.withLock { $0.append(r) } }
    var last: SeenRequest? { requests.withLock { $0.last } }
}

/// A client on its own stub host, with the requests it made.
final class Harness: Sendable {
    let host = "t\(UUID().uuidString.prefix(8).lowercased()).example.test"
    let clock = ClockOffset(store: MemoryClockOffsetStore())
    let seen = Recorder()
    let client: APIClient

    init(token: String = "opat_test", _ reply: @escaping @Sendable (SeenRequest) -> StubReply) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let base = URL(string: "https://\(host)")!
        client = APIClient(config: { ServerConfig(base: base, token: token) }, session: NoRedirectSession.make(configuration: config), clock: clock)
        let seen = seen
        StubProtocol.register(host: host) { r in
            seen.add(r)
            return reply(r)
        }
    }

    convenience init(_ reply: StubReply) {
        self.init { _ in reply }
    }

    deinit { StubProtocol.unregister(host: host) }

    var last: SeenRequest? { seen.last }
}

@Suite struct APIClientTests {
    // MARK: Requests

    @Test func sendsBearerAndAcceptJSON() async throws {
        let h = Harness(.json(#"{"gateway":true,"ai":true}"#))
        let me = try await h.client.me()
        #expect(me.gateway)
        let r = try #require(h.last)
        #expect(r.method == "GET")
        #expect(r.url.path == "/v1/me")
        #expect(r.headers["Authorization"] == "Bearer opat_test")
        #expect(r.headers["Accept"] == "application/json")
    }

    @Test func keepsAPathOnTheBase() async throws {
        let h = Harness(.json("[]"))
        let base = URL(string: "https://\(h.host)/domestique/")!
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let client = APIClient(config: { ServerConfig(base: base, token: "t") }, session: NoRedirectSession.make(configuration: config), clock: h.clock)
        _ = try await client.templates()
        #expect(h.last?.url.path == "/domestique/v1/templates")
    }

    @Test func notConfiguredSendsNothing() async throws {
        let client = APIClient(config: { nil }, session: NoRedirectSession.make())
        await #expect(throws: APIError.notConfigured) { try await client.me() }
        let empty = APIClient(config: { ServerConfig(base: URL(string: "https://x.example.test")!, token: "") })
        await #expect(throws: APIError.notConfigured) { try await empty.me() }
    }

    @Test func sendsJSONBodies() async throws {
        let h = Harness(.json(#"{"id":"s_1"}"#))
        let draft = LoggedDraft(name: "Legs", startedAt: 1_700_000_000_000, minutes: 45, exercises: [])
        let r = try await h.client.saveLogged(draft)
        #expect(r.id == "s_1")
        let seen = try #require(h.last)
        #expect(seen.method == "POST")
        #expect(seen.headers["Content-Type"] == "application/json")
        let body = try #require(try JSONSerialization.jsonObject(with: seen.body) as? [String: Any])
        #expect(body["name"] as? String == "Legs")
        #expect(body["started_at"] as? Int64 == 1_700_000_000_000)
    }

    @Test func bodilessPostSendsNoContentType() async throws {
        let h = Harness(StubReply(status: 204, headers: [:]))
        try await h.client.dismissRunDown(date: "2026-01-05")
        let seen = try #require(h.last)
        #expect(seen.method == "POST")
        #expect(seen.headers["Content-Type"] == nil)
        #expect(seen.url.path == "/v1/run-down/2026-01-05/dismiss")
    }

    @Test func askHasTheLongTimeout() {
        #expect(Endpoints.ask(AskRequest(question: "q")).timeout == 120)
        #expect(Endpoints.today(date: "2026-01-05").timeout == 30)
    }

    // MARK: Answers

    @Test func decodesAFixture() async throws {
        let body = try Fixture.data("today")
        let h = Harness(StubReply(status: 200, headers: ["Content-Type": "application/json"], body: body))
        let t = try await h.client.today(date: "2026-01-05")
        #expect(t == (try JSONDecoder().decode(Today.self, from: body)))
        #expect(h.last?.url.query == "date=2026-01-05")
    }

    @Test func noContentIsSuccess() async throws {
        let h = Harness(StubReply(status: 204, headers: [:]))
        try await h.client.clearPlan(date: "2026-01-05")
        #expect(h.last?.method == "DELETE")
    }

    @Test func noContentIsNilForOptionalReads() async throws {
        let h = Harness(StubReply(status: 204, headers: [:]))
        #expect(try await h.client.pendingCheckIn() == nil)
        let n = Harness(.json("null"))
        #expect(try await n.client.bedtime(date: "2026-01-05") == nil)
        let b = Harness(StubReply(status: 200, headers: ["Content-Type": "application/json"], body: try Fixture.data("bedtime")))
        #expect(try await b.client.bedtime(date: "2026-01-05") != nil)
    }

    @Test func wrongShapeIsDecoding() async throws {
        let h = Harness(.json(#"{"nope":1}"#))
        await #expect {
            try await h.client.me()
        } throws: { e in
            if case APIError.decoding = e { return true }
            return false
        }
    }

    @Test func voidWritesIgnoreTheBody() async throws {
        // A changed answer must not make a saved write look failed.
        let h = Harness(.json(#"{"something":"else"}"#))
        try await h.client.savePlan(date: "2026-01-05", templateID: "t_1")
    }

    // MARK: Errors

    @Test func unauthorizedIsAuth() async throws {
        let h = Harness(.json(#"{"error":"sign in"}"#, status: 401))
        await #expect(throws: APIError.auth) { try await h.client.me() }
    }

    @Test(arguments: [301, 302, 303, 307, 308])
    func redirectIsAuth(status: Int) async throws {
        let h = Harness(StubReply(status: status, headers: ["Location": "/login"]))
        await #expect(throws: APIError.auth) { try await h.client.me() }
    }

    @Test func htmlOKIsAuth() async throws {
        let h = Harness(StubReply(status: 200, headers: ["Content-Type": "text/html; charset=utf-8"], body: Data("<html>Sign in</html>".utf8)))
        await #expect(throws: APIError.auth) { try await h.client.me() }
        // Even for a write whose answer is ignored.
        await #expect(throws: APIError.auth) { try await h.client.clearPlan(date: "2026-01-05") }
        // And for files and images.
        await #expect(throws: APIError.auth) { try await h.client.worldMap(slug: "watopia") }
    }

    @Test func emptyOKWithoutTypeIsAuth() async throws {
        let h = Harness(StubReply(status: 200, headers: [:]))
        await #expect(throws: APIError.auth) { try await h.client.clearPlan(date: "2026-01-05") }
    }

    @Test func serverErrorCarriesMessageAndBody() async throws {
        let h = Harness(.json(#"{"error":"x"}"#, status: 500))
        await #expect(throws: APIError.http(status: 500, message: "x", body: .object(["error": .string("x")]))) {
            try await h.client.me()
        }
    }

    @Test func errorWithoutJSONSaysTheStatus() async throws {
        let h = Harness(StubReply(status: 502, headers: ["Content-Type": "text/plain"], body: Data("bad gateway".utf8)))
        await #expect(throws: APIError.http(status: 502, message: "HTTP 502", body: nil)) { try await h.client.me() }
    }

    @Test func conflictKeepsTheMessage() async throws {
        let h = Harness(.json(#"{"error":"planned for 2026-01-06, 2026-01-08"}"#, status: 409))
        do {
            try await h.client.deleteTemplate(id: "t_1", date: "2026-01-05", clearPlans: false)
            Issue.record("expected a 409")
        } catch let APIError.http(status, message, _) {
            #expect(status == 409)
            #expect(message.contains("2026-01-08"))
        }
        #expect(h.last?.url.query == "date=2026-01-05")
    }

    @Test func deleteNotFoundIsSuccess() async throws {
        let h = Harness(.json(#"{"error":"no such session"}"#, status: 404))
        try await h.client.deleteSession(id: "s_gone")
        // Only for DELETE.
        await #expect(throws: APIError.http(status: 404, message: "no such session", body: .object(["error": .string("no such session")]))) {
            try await h.client.summary(sessionID: "s_gone")
        }
    }

    @Test func goneWithMergedIntoIsMergedInto() async throws {
        let h = Harness(.json(#"{"error":"this session was merged into another","merged_into":"s_keep"}"#, status: 410))
        await #expect(throws: APIError.mergedInto("s_keep")) { try await h.client.summary(sessionID: "s_old") }
        // 410 without it is a plain error.
        let g = Harness(.json(#"{"error":"gone"}"#, status: 410))
        await #expect(throws: APIError.http(status: 410, message: "gone", body: .object(["error": .string("gone")]))) {
            try await g.client.summary(sessionID: "s_old")
        }
    }

    @Test(arguments: [URLError.Code.notConnectedToInternet, .timedOut, .cannotConnectToHost, .networkConnectionLost])
    func transportFailureIsOffline(code: URLError.Code) async throws {
        let h = Harness(StubReply(error: URLError(code)))
        await #expect(throws: APIError.offline) { try await h.client.me() }
    }

    // MARK: Clock

    @Test func recordsServerTime() async throws {
        let ahead: Int64 = 90_000
        let h = Harness { _ in .json("[]", headers: ["X-Server-Time": String(ClockOffset.nowMs() + ahead)]) }
        _ = try await h.client.templates()
        let r = try #require(h.clock.readings.first)
        #expect(abs(r - ahead) < 1500)
        #expect(abs(h.clock.current - ahead) < 1500)
    }

    @Test func noHeaderNoReading() async throws {
        let h = Harness(.json("[]"))
        _ = try await h.client.templates()
        #expect(h.clock.readings.isEmpty)
        #expect(h.clock.current == 0)
    }

    // MARK: Paths

    @Test func escapesEverySuppliedValue() async throws {
        #expect(APIPath.escape("a b/c?d#e%f+g&h=i") == "a%20b%2Fc%3Fd%23e%25f%2Bg%26h%3Di")
        #expect(APIPath.escape("Ünïcödé") == "%C3%9Cn%C3%AFc%C3%B6d%C3%A9")
        #expect(APIPath.escape("a-b_c.d~e") == "a-b_c.d~e")
        #expect(Endpoints.undoAlias(name: "Back squat / pause").path == "/v1/exercise-aliases/Back%20squat%20%2F%20pause")
        #expect(Endpoints.rawSourcePath(id: "file:abc") == "/v1/sources/file%3Aabc/raw")
        #expect(Endpoints.activity(id: "a_1", source: "strava:9").path == "/v1/activities/a_1?source=strava%3A9")
        #expect(Endpoints.activity(id: "a_1").path == "/v1/activities/a_1")
    }

    @Test func buildsQueries() {
        #expect(Endpoints.activities().path == "/v1/activities?limit=40")
        #expect(Endpoints.activities(filter: .ride, before: 1_700_000_000_000).path == "/v1/activities?limit=40&sport=ride&before=1700000000000")
        #expect(Endpoints.deleteTemplate(id: "t 1", date: "2026-01-05", clearPlans: true).path
            == "/v1/templates/t%201?date=2026-01-05&clear_plans=1")
        #expect(Endpoints.previewMerge("s_2", with: "s_1").path == "/v1/sessions/s_2/merge?dry_run=1")
        #expect(Endpoints.merge("s_2", with: "s_1").path == "/v1/sessions/s_2/merge")
        #expect(Endpoints.rangeExportPath(from: "2026-01-01", to: "2026-01-31", files: .originals)
            == "/v1/export?from=2026-01-01&to=2026-01-31&files=originals")
        #expect(Endpoints.checkIn(.session("s_1")).path == "/v1/sessions/s_1/checkin")
        #expect(Endpoints.checkIn(.activity("a_1")).path == "/v1/activities/a_1/checkin")
        #expect(Endpoints.trends().cacheKey == "get:/v1/trends")
    }

    @Test func sendsEscapedPathOnTheWire() async throws {
        let h = Harness(StubReply(status: 204, headers: [:]))
        try await h.client.resetGroup(name: "Pull-up #2?")
        let url = try #require(h.last?.url)
        #expect(url.absoluteString.hasSuffix("/v1/exercise-groups/Pull-up%20%232%3F"))
        #expect(url.query == nil)
    }

    @Test func localDateIsTheCalendarDay() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "Pacific/Auckland"))
        // 2026-01-04 12:30 UTC is already the 5th in Auckland.
        #expect(localDate(Date(timeIntervalSince1970: 1_767_529_800), calendar: cal) == "2026-01-05")
    }

    // MARK: OAuth

    @Test func oauthStartReadsTheRedirect() async throws {
        let h = Harness(StubReply(status: 302, headers: ["Location": "https://provider.example.com/oauth/authorize?client_id=x&state=y"]))
        let url = try await h.client.oauthStart(.whoop)
        #expect(url.host == "provider.example.com")
        #expect(url.query == "client_id=x&state=y")
        #expect(h.last?.url.path == "/v1/oauth/whoop/start")
    }

    @Test func oauthStartBackToTheServerIsAuth() async throws {
        let h = Harness(StubReply(status: 302, headers: ["Location": "/.outpost/login?next=/v1/oauth/whoop/start"]))
        await #expect(throws: APIError.auth) { try await h.client.oauthStart(.whoop) }
        let u = Harness(.json(#"{"error":"sign in"}"#, status: 401))
        await #expect(throws: APIError.auth) { try await u.client.oauthStart(.whoop) }
    }

    @Test func oauthStartErrorKeepsTheMessage() async throws {
        let h = Harness(.json(#"{"error":"whoop isn't set up"}"#, status: 400))
        await #expect(throws: APIError.http(status: 400, message: "whoop isn't set up", body: .object(["error": .string("whoop isn't set up")]))) {
            try await h.client.oauthStart(.whoop)
        }
    }

    // MARK: Files

    @Test func dataReturnsBytes() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let h = Harness(StubReply(status: 200, headers: ["Content-Type": "image/png"], body: png))
        #expect(try await h.client.worldMap(slug: "watopia") == png)
        #expect(h.last?.url.path == "/v1/worlds/watopia/map")
    }

    @Test func downloadNamesTheFile() async throws {
        let csv = Data("set,reps\n1,5\n".utf8)
        let h = Harness(StubReply(status: 200, headers: [
            "Content-Type": "text/csv", "Content-Disposition": #"attachment; filename="2026-01-05-legs.csv""#,
        ], body: csv))
        let url = try await h.client.exportSession(id: "s_1", format: .csv)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(url.lastPathComponent == "2026-01-05-legs.csv")
        #expect(try Data(contentsOf: url) == csv)
        #expect(h.last?.url.query == "format=csv")
    }

    @Test func downloadErrorReadsTheMessage() async throws {
        let h = Harness(.json(#"{"error":"no recorded samples"}"#, status: 404))
        await #expect(throws: APIError.http(status: 404, message: "no recorded samples", body: .object(["error": .string("no recorded samples")]))) {
            try await h.client.exportActivity(id: "a_1", format: .fit)
        }
    }

    @Test func uploadSendsMultipart() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("ride-edge.tcx")
        let b = dir.appendingPathComponent("ride-bolt.tcx")
        try Data("<tcx>edge</tcx>".utf8).write(to: a)
        try Data("<tcx>bolt</tcx>".utf8).write(to: b)

        let h = Harness(StubReply(status: 200, headers: ["Content-Type": "application/json"], body: try Fixture.data("upload")))
        let res = try await h.client.upload(files: [a, b])
        #expect(res.results.count == 2)
        #expect(res.results[1].result?.merged == true)

        let seen = try #require(h.last)
        #expect(seen.method == "POST")
        #expect(seen.url.path == "/v1/imports")
        let type = try #require(seen.headers["Content-Type"])
        #expect(type.hasPrefix("multipart/form-data; boundary="))
        let boundary = String(type.dropFirst("multipart/form-data; boundary=".count))
        let body = String(decoding: seen.body, as: UTF8.self)
        #expect(body == """
            --\(boundary)\r
            Content-Disposition: form-data; name="file"; filename="ride-edge.tcx"\r
            Content-Type: application/octet-stream\r
            \r
            <tcx>edge</tcx>\r
            --\(boundary)\r
            Content-Disposition: form-data; name="file"; filename="ride-bolt.tcx"\r
            Content-Type: application/octet-stream\r
            \r
            <tcx>bolt</tcx>\r
            --\(boundary)--\r

            """)
    }

    @Test func uploadEscapesFileNames() {
        #expect(Multipart.header(for: "a\"b\r\n.fit", boundary: "B").contains(#"filename="a%22b%0D%0A.fit""#))
    }

    @Test func uploadOfAMissingFileFailsBeforeSending() async throws {
        let h = Harness(.json(#"{"results":[]}"#))
        await #expect(throws: (any Error).self) {
            try await h.client.upload(files: [URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).fit")])
        }
        #expect(h.last == nil)
    }
}

// MARK: - Clock offset (port of clock.ts)

@Suite struct ClockOffsetTests {
    @Test func offsetIsServerMinusMidpoint() {
        let c = ClockOffset(store: MemoryClockOffsetStore())
        c.observe(sent: 1000, received: 1200, header: "6100")
        #expect(c.readings == [5000])
        #expect(c.current == 5000)
    }

    @Test func zeroUntilMeasured() {
        #expect(ClockOffset(store: MemoryClockOffsetStore()).current == 0)
    }

    @Test func roundsHalvesUp() {
        let c = ClockOffset(store: MemoryClockOffsetStore())
        c.observe(sent: 0, received: 1, header: "10") // 10 − 0.5 → 9.5 → 10
        c.observe(sent: 0, received: 1, header: "-10") // −10.5 → −10
        #expect(c.readings == [10, -10])
    }

    @Test func slowOrBackwardRoundTripsDontCount() {
        let c = ClockOffset(store: MemoryClockOffsetStore())
        c.observe(sent: 0, received: 1501, header: "5000")
        c.observe(sent: 100, received: 99, header: "5000")
        #expect(c.readings.isEmpty)
        c.observe(sent: 0, received: 1500, header: "5750") // exactly the limit counts
        #expect(c.readings == [5000])
    }

    @Test func badHeadersAreIgnored() {
        let c = ClockOffset(store: MemoryClockOffsetStore())
        for h in [nil, "", "soon", "nan", "inf"] as [String?] {
            c.observe(sent: 0, received: 10, header: h)
        }
        #expect(c.readings.isEmpty)
    }

    @Test func keepsTheLastSevenAndTakesTheMedian() {
        let c = ClockOffset(store: MemoryClockOffsetStore())
        for v: Int64 in [900, 100, 200, 300, 400, 500, 600, 700] {
            c.observe(sent: 0, received: 0, header: String(v))
        }
        #expect(c.readings == [100, 200, 300, 400, 500, 600, 700])
        #expect(c.current == 400)
        // An outlier doesn't move it far.
        c.observe(sent: 0, received: 0, header: "1000000")
        #expect(c.current == 500)
    }

    @Test func evenCountTakesTheUpperMiddle() {
        let c = ClockOffset(store: MemoryClockOffsetStore())
        for v: Int64 in [40, 10, 30, 20] {
            c.observe(sent: 0, received: 0, header: String(v))
        }
        #expect(c.current == 30) // sorted [10,20,30,40][2]
    }

    @Test func persistsAndReloads() {
        let store = MemoryClockOffsetStore()
        let c = ClockOffset(store: store)
        c.observe(sent: 0, received: 0, header: "42")
        #expect(store.load() == [42])
        #expect(ClockOffset(store: store).current == 42)
        // A store holding more than seven keeps the newest.
        let long = MemoryClockOffsetStore(Array(1...10))
        #expect(ClockOffset(store: long).readings == Array(4...10))
    }

    @Test func defaultsStoreRoundTrips() throws {
        let suite = "net.domestique.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = DefaultsClockOffsetStore(suite: suite)
        #expect(store.load().isEmpty)
        store.save([1, -2, 3_000_000_000_000])
        #expect(store.load() == [1, -2, 3_000_000_000_000])
    }
}

// MARK: - Content-Disposition

@Suite struct ContentDispositionTests {
    @Test(arguments: [
        (#"attachment; filename="2026-01-05-legs.csv""#, "2026-01-05-legs.csv"),
        ("attachment; filename=ride.fit", "ride.fit"),
        (#"attachment; filename="a \"quoted\" name.fit""#, "a _quoted_ name.fit"),
        (#"attachment; filename="fallback.fit"; filename*=UTF-8''na%C3%AFve%20ride.fit"#, "naïve ride.fit"),
        ("attachment; filename*=utf-8'en'%E2%82%AC%20rates.csv", "€ rates.csv"),
        ("attachment; filename*=iso-8859-1''caf%E9.csv", "café.csv"),
        (#"attachment; FILENAME="Upper.FIT""#, "Upper.FIT"),
        (#"attachment; filename="../../etc/passwd""#, "passwd"),
        (#"attachment; filename="C:\\Users\\x\\ride.fit""#, "ride.fit"),
        (#"attachment; filename=".hidden""#, "hidden"),
        (#"attachment; filename="semi;colon.fit""#, "semi;colon.fit"),
    ])
    func parses(header: String, name: String) {
        #expect(ContentDisposition.filename(header) == name)
    }

    @Test func badExtendedFallsBackToPlain() {
        #expect(ContentDisposition.filename(#"attachment; filename*=UTF-8''bad%G1; filename="ok.fit""#) == "ok.fit")
        #expect(ContentDisposition.filename("attachment; filename*=koi8-r''x.fit; filename=ok.fit") == "ok.fit")
    }

    @Test func noNameIsNil() {
        #expect(ContentDisposition.filename(nil) == nil)
        #expect(ContentDisposition.filename("attachment") == nil)
        #expect(ContentDisposition.filename(#"attachment; filename="""#) == nil)
        #expect(ContentDisposition.filename(#"attachment; filename="..""#) == nil)
    }

    @Test func sanitizeLimitsLengthAndKeepsTheExtension() {
        let long = String(repeating: "a", count: 300) + ".fit"
        let s = ContentDisposition.sanitize(long)
        #expect(s.count == ContentDisposition.maxLength)
        #expect(s.hasSuffix(".fit"))
        #expect(ContentDisposition.sanitize("tab\there\u{0}.csv") == "tab_here_.csv")
        #expect(ContentDisposition.sanitize("   ") == "download")
    }
}
