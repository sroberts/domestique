import Foundation

/// Where the API lives and the Outpost token that opens it.
public struct ServerConfig: Sendable, Hashable {
    /// The server root, e.g. https://domestique.example.ts.net. A path on it
    /// is kept: /v1 goes after it.
    public var base: URL
    /// An `opat_…` token, sent as a bearer.
    public var token: String

    public init(base: URL, token: String) {
        self.base = base
        self.token = token
    }
}

/// Talks to /v1 the way web/src/lib/api.ts does, with a bearer token instead
/// of the gateway's cookie. Every answer's X-Server-Time goes to `clock`.
/// Errors are always `APIError`, except a file that can't be read for an
/// upload (its own error) and cancellation (`CancellationError`).
public actor APIClient {
    /// The default timeout; /v1/ask gets `askTimeout`.
    public static let timeout: TimeInterval = 30
    public static let askTimeout: TimeInterval = 120
    /// Exports are built on the fly and imports read whole files first.
    public static let transferTimeout: TimeInterval = 300

    public nonisolated let clock: ClockOffset
    private let config: @Sendable () -> ServerConfig?
    private let session: URLSession
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// `config` is read on every call, so a token saved in Settings takes
    /// effect on the next request. `session` must not follow redirects.
    public init(
        config: @escaping @Sendable () -> ServerConfig?,
        session: URLSession = NoRedirectSession.shared,
        clock: ClockOffset = .shared
    ) {
        self.config = config
        self.session = session
        self.clock = clock
    }

    // MARK: - JSON

    /// Sends `endpoint` and reads its answer.
    public func send<R>(_ endpoint: Endpoint<R>) async throws -> R {
        var req = try request(endpoint.method.rawValue, endpoint.path, timeout: endpoint.timeout)
        if let body = endpoint.body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do { req.httpBody = try encoder.encode(body) } catch { throw APIError.decoding("couldn't encode the body: \(error)") }
        }
        let (data, http) = try await exchange { [session, req] in try await session.data(for: req) }
        try Self.check(http, data: data, method: endpoint.method.rawValue, json: true)
        do {
            return try endpoint.read(http.statusCode, data, decoder)
        } catch {
            throw APIError.decoding("\(endpoint.method.rawValue) \(Self.route(endpoint.path)): \(error)")
        }
    }

    /// GET `path` (from `APIPath`) as `T`.
    public func get<T: Decodable & Sendable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        try await send(Endpoint<T>(.get, path))
    }

    // MARK: - Files

    /// The raw bytes at `path`: a Zwift world's map image.
    public func data(_ path: String) async throws -> Data {
        let req = try request("GET", path, timeout: Self.timeout)
        let (data, http) = try await exchange { [session, req] in try await session.data(for: req) }
        try Self.check(http, data: data, method: "GET", json: false)
        return data
    }

    /// Downloads `path` (an export, an original file) to a temporary file
    /// named from its Content-Disposition, ready for a share sheet or a save
    /// panel. The caller removes it when done.
    public func download(_ path: String) async throws -> URL {
        let req = try request("GET", path, timeout: Self.transferTimeout)
        let (file, http) = try await exchange { [session, req] in try await session.download(for: req) }
        defer { try? FileManager.default.removeItem(at: file) }
        if !(200..<300).contains(http.statusCode) {
            // An error answer is small JSON; read it for the message.
            let body = (try? Data(contentsOf: file)) ?? Data()
            try Self.check(http, data: body, method: "GET", json: false)
        }
        try Self.check(http, data: Data(), method: "GET", json: false)
        let name = ContentDisposition.filename(http.value(forHTTPHeaderField: "Content-Disposition"))
            ?? ContentDisposition.sanitize(Self.route(path).split(separator: "/").last.map(String.init) ?? "")
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Downloads", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(name)
        try FileManager.default.moveItem(at: file, to: dest)
        return dest
    }

    /// Imports activity files and Strava export zips: POST /v1/imports, one
    /// multipart `file` part each, as the PWA's form sends them. A zip comes
    /// back as a job; poll `imports()` until it's done.
    public func upload(files: [URL]) async throws -> UploadResponse {
        var req = try request("POST", "/v1/imports", timeout: Self.transferTimeout)
        let boundary = "domestique-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let body = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: body) }
        try Multipart.write(files: files, boundary: boundary, to: body)
        let (data, http) = try await exchange { [session, req, body] in try await session.upload(for: req, fromFile: body) }
        try Self.check(http, data: data, method: "POST", json: true)
        do { return try decoder.decode(UploadResponse.self, from: data) } catch {
            throw APIError.decoding("POST /v1/imports: \(error)")
        }
    }

    // MARK: - OAuth

    /// Where to send the athlete to connect `provider`: GET
    /// /v1/oauth/{provider}/start answers with a 302 to the provider's
    /// sign-in, which is read here and not followed. Open it in an
    /// ASWebAuthenticationSession and poll `connections()`.
    public func oauthStart(_ provider: Provider) async throws -> URL {
        let req = try request("GET", APIPath.v1("oauth", provider.rawValue, "start"), timeout: Self.timeout)
        let (data, http) = try await exchange { [session, req] in try await session.data(for: req) }
        if (300..<400).contains(http.statusCode) {
            guard let loc = http.value(forHTTPHeaderField: "Location"),
                  let url = URL(string: loc, relativeTo: req.url)?.absoluteURL
            else { throw APIError.auth }
            // Back to this server is the gateway's sign-in, not the provider.
            if url.host?.lowercased() == req.url?.host?.lowercased() { throw APIError.auth }
            return url
        }
        try Self.check(http, data: data, method: "GET", json: false)
        throw APIError.decoding("GET /v1/oauth/\(provider.rawValue)/start: no redirect")
    }

    // MARK: - Plumbing

    private func request(_ method: String, _ path: String, timeout: TimeInterval) throws -> URLRequest {
        guard let cfg = config(), !cfg.token.isEmpty else { throw APIError.notConfigured }
        var root = cfg.base.absoluteString
        while root.hasSuffix("/") { root.removeLast() }
        guard let url = URL(string: root + path) else { throw APIError.notConfigured }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(cfg.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        return req
    }

    /// Runs one round trip, timing it for the clock. Any transport failure
    /// is `.offline`, as a rejected fetch is in the PWA.
    private func exchange<T: Sendable>(_ run: @Sendable () async throws -> (T, URLResponse)) async throws -> (T, HTTPURLResponse) {
        let sent = ClockOffset.nowMs()
        let out: T
        let response: URLResponse
        do {
            (out, response) = try await run()
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw APIError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.offline }
        clock.observe(sent: sent, received: ClockOffset.nowMs(), header: http.value(forHTTPHeaderField: "X-Server-Time"))
        return (out, http)
    }

    /// Sorts an answer the way api.ts's request() does. `json` false is for
    /// files and images: any content type but HTML passes.
    static func check(_ http: HTTPURLResponse, data: Data, method: String, json: Bool) throws {
        let status = http.statusCode
        if status == 401 || (300..<400).contains(status) { throw APIError.auth }
        if !(200..<300).contains(status) {
            if method == "DELETE" && status == 404 { return } // already gone
            let body = try? JSONDecoder().decode(JSONValue.self, from: data)
            if status == 410, let into = body?["merged_into"]?.string { throw APIError.mergedInto(into) }
            throw APIError.http(status: status, message: body?["error"]?.string ?? "HTTP \(status)", body: body)
        }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if json {
            // Something answered that isn't Domestique (a sign-in page, a captive portal).
            if status != 204 && !type.contains("application/json") { throw APIError.auth }
        } else if type.contains("text/html") {
            throw APIError.auth
        }
    }

    /// The path without its query, for messages.
    static func route(_ path: String) -> String {
        String(path.prefix { $0 != "?" })
    }
}
