import Foundation

/// A screen's data, fresh or the last copy seen (data.ts Loaded).
public struct Loaded<T> {
    public var data: T?
    /// When the cached copy was saved, if the network failed and it fell
    /// back to one.
    public var stale: Date?
    /// The failure was the sign-in.
    public var auth: Bool
    /// The network failed and there was no copy to show.
    public var error: Bool

    public init(data: T?, stale: Date? = nil, auth: Bool = false, error: Bool = false) {
        self.data = data
        self.stale = stale
        self.auth = auth
        self.error = error
    }
}

extension Loaded: Sendable where T: Sendable {}

/// Read-through cache, a port of data.ts cachedGet: every screen shows the
/// last copy it saw when the server can't be reached, and says how old it is.
public struct CacheLoader: Sendable {
    private let store: LocalStore
    private let classify: @Sendable (any Error) -> SyncFailure

    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    public init(store: LocalStore, classify: @escaping @Sendable (any Error) -> SyncFailure) {
        self.store = store
        self.classify = classify
    }

    /// The cache key for a GET path, as the PWA names it.
    public static func key(_ path: String) -> String {
        "get:\(path)"
    }

    /// Network first; on success the copy is saved for next time. On any
    /// failure, the saved copy with its date, flagged `auth` when that was
    /// the failure, and `error` when there's no copy.
    public func load<T: Codable & Sendable>(_ path: String, fetch: @Sendable () async throws -> T) async -> Loaded<T> {
        let key = Self.key(path)
        do {
            let data = try await fetch()
            if let bytes = try? Self.encoder.encode(data) {
                // A full disk is fine: we still have fresh data.
                try? await store.putCache(key, data: bytes)
            }
            return Loaded(data: data)
        } catch {
            return await fallback(T.self, key: key, error: error)
        }
    }

    /// The same, for a fetch that answers raw JSON: the bytes are cached as
    /// they came, so nothing a model doesn't know about is lost.
    public func loadData<T: Decodable & Sendable>(
        _ type: T.Type, _ path: String, fetch: @Sendable () async throws -> Data
    ) async -> Loaded<T> {
        let key = Self.key(path)
        do {
            let bytes = try await fetch()
            let data = try Self.decoder.decode(T.self, from: bytes)
            try? await store.putCache(key, data: bytes)
            return Loaded(data: data)
        } catch {
            return await fallback(T.self, key: key, error: error)
        }
    }

    private func fallback<T: Decodable>(_ type: T.Type, key: String, error: any Error) async -> Loaded<T> {
        let row = try? await store.cached(key)
        // A copy from an older build that no longer decodes is no copy.
        let value = row.flatMap { try? Self.decoder.decode(T.self, from: $0.data) }
        return Loaded(
            data: value, stale: value == nil ? nil : row?.savedAt, auth: classify(error) == .auth, error: value == nil)
    }
}
