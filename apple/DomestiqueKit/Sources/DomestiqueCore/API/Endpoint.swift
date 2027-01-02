import Foundation

/// One /v1 call: its verb, escaped path and query, body, and how to read the
/// answer. Built by the factories in Endpoints.swift and sent with
/// `APIClient.send`. A GET's `cacheKey` is what the offline cache files it
/// under, the same `get:<path>` key the PWA's cachedGet uses.
public struct Endpoint<Response: Sendable>: Sendable {
    public enum Method: String, Sendable {
        case get = "GET", put = "PUT", post = "POST", delete = "DELETE"
    }

    public var method: Method
    /// Starts with /v1/, segments percent-encoded, query included.
    public var path: String
    public var body: (any Encodable & Sendable)?
    public var timeout: TimeInterval
    let read: @Sendable (_ status: Int, _ data: Data, _ decoder: JSONDecoder) throws -> Response

    public var cacheKey: String { "get:\(path)" }

    init(
        _ method: Method, _ path: String, body: (any Encodable & Sendable)? = nil,
        timeout: TimeInterval = APIClient.timeout,
        read: @escaping @Sendable (Int, Data, JSONDecoder) throws -> Response
    ) {
        self.method = method
        self.path = path
        self.body = body
        self.timeout = timeout
        self.read = read
    }
}

extension Endpoint where Response: Decodable {
    /// An answer decoded as `Response`.
    init(_ method: Method, _ path: String, body: (any Encodable & Sendable)? = nil, timeout: TimeInterval = APIClient.timeout) {
        self.init(method, path, body: body, timeout: timeout) { _, data, decoder in
            try decoder.decode(Response.self, from: data)
        }
    }
}

extension Endpoint where Response == Void {
    /// The answer, if any, is not read; it still has to be a success.
    static func ignoring(_ method: Method, _ path: String, body: (any Encodable & Sendable)? = nil) -> Self {
        Self(method, path, body: body) { _, _, _ in () }
    }
}

extension Endpoint {
    /// nil for 204, an empty body or JSON null (bedtime with too little
    /// history, no check-in pending).
    static func optional<T: Decodable & Sendable>(_ path: String) -> Self where Response == T? {
        Self(.get, path) { status, data, decoder in
            if status == 204 || data.isEmpty { return nil }
            return try decoder.decode(T?.self, from: data)
        }
    }
}

// MARK: - Paths

/// Builds escaped /v1 paths. Every value a caller supplies (ids, dates,
/// names) is percent-encoded with only RFC 3986's unreserved characters
/// left bare, so a `/`, `?`, `#`, `%` or `+` in a name can't change which
/// route it hits or what the query says.
public enum APIPath {
    static let unreserved: CharacterSet = {
        var s = CharacterSet()
        s.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return s
    }()

    /// One path segment or query value, percent-encoded.
    public static func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    /// "/v1/" and the segments, each escaped.
    public static func v1(_ segments: String...) -> String {
        "/v1/" + segments.map(escape).joined(separator: "/")
    }

    /// `path` with the query pairs whose value isn't nil, in order.
    public static func query(_ path: String, _ items: [(String, String?)]) -> String {
        let q = items.compactMap { k, v in v.map { "\(escape(k))=\(escape($0))" } }
        return q.isEmpty ? path : path + "?" + q.joined(separator: "&")
    }
}
