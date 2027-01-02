import Foundation

/// Why a /v1 call failed, sorted the way web/src/lib/api.ts sorts them, so
/// screens can say the same thing the PWA does.
public enum APIError: Error, Sendable, Hashable {
    /// No server address or token saved yet; nothing was sent.
    case notConfigured
    /// No answer at all: off the tailnet, server down, timed out.
    case offline
    /// The gateway wants a sign-in: 401, any redirect, or a 200 that isn't
    /// JSON (Outpost's sign-in page, a captive portal).
    case auth
    /// Any other non-2xx. `message` is the body's `error` when it has one,
    /// else "HTTP <status>"; `body` is the JSON the server sent, if any.
    case http(status: Int, message: String, body: JSONValue?)
    /// 410 for a session merged into another: the id it became.
    case mergedInto(String)
    /// A 2xx whose body isn't the shape expected.
    case decoding(String)

    /// The HTTP status, for the cases that have one.
    public var status: Int? {
        switch self {
        case .http(let s, _, _): s
        case .mergedInto: 410
        case .auth: 401
        default: nil
        }
    }
}

extension APIError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notConfigured: "No server set"
        case .offline: "offline"
        case .auth: "sign-in required"
        case .http(_, let message, _): message
        case .mergedInto: "this session was merged into another"
        case .decoding(let what): "Unexpected answer: \(what)"
        }
    }
}
