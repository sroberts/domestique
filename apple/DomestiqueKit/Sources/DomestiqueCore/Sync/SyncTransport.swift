import Foundation

/// The calls the outbox needs, and nothing else, so the engine doesn't
/// depend on the API client. The app passes an adapter over APIClient.
public protocol SyncTransport: Sendable {
    /// PUT /v1/sessions/{id}: the session without its cursor. The engine has
    /// already set `s.clockOffsetMs` to `clockOffsetMs`.
    func putSession(_ s: Session, clockOffsetMs: Int64) async throws
    /// PUT /v1/sets/{id}.
    func putSet(_ s: SetRecord) async throws
    /// DELETE /v1/sessions/{id}; a 404 counts as done.
    func deleteSession(id: String) async throws
    /// GET /v1/sessions/merged?since=: merges made since this time, oldest first.
    func merges(since: Int64) async throws -> [Merge]
    /// GET /v1/sessions/{id}/summary, to refresh a session another was merged into.
    func summary(id: String) async throws -> Summary
}

/// How the outbox treats a failed call. The app maps its own errors with a
/// `classify` closure (APIError → SyncFailure).
public enum SyncFailure: Equatable, Sendable {
    /// No connection: wait for the network.
    case offline
    /// Signed out or the token was refused: wait for sign-in.
    case auth
    /// A 4xx: the server will never accept it as it is.
    case rejected(status: Int, message: String)
    /// 410 with merged_into: the session became that one.
    case mergedInto(String)
    /// A 5xx or anything else: try again later.
    case server
}

/// The engine's sense of time, swapped in tests.
public struct SyncClock: Sendable {
    /// Epoch ms.
    public var now: @Sendable () -> Int64
    public var sleep: @Sendable (Duration) async throws -> Void

    public init(now: @escaping @Sendable () -> Int64, sleep: @escaping @Sendable (Duration) async throws -> Void) {
        self.now = now
        self.sleep = sleep
    }

    public static let system = SyncClock(
        now: { Int64(Date().timeIntervalSince1970 * 1000) },
        sleep: { try await Task.sleep(for: $0) })
}
