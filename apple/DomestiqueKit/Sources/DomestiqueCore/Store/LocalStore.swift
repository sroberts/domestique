import Foundation

/// The device's source of truth, a port of the PWA's db.ts: a set is durable
/// here the moment it's logged, before any network is involved. Writes that
/// must upload queue an outbox entry in the same transaction as the record.
///
/// The database lives in the app's own Application Support, never the App
/// Group: a suspended app holding a lock on a shared file is killed
/// (0xdead10cc).
public actor LocalStore {
    private let db: SQLiteDB
    private let cacheRows: Int
    private let cacheBytes: Int
    private let now: @Sendable () -> Int64
    private var seqCounter: Int64

    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    /// Where the app keeps its database.
    public static var defaultURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Domestique", isDirectory: true).appendingPathComponent("domestique.sqlite")
    }

    /// - Parameters:
    ///   - cacheRows, cacheBytes: the read-through cache's bounds; past either,
    ///     the least recently used copies go.
    ///   - now: epoch ms, for queue order and cache dates.
    public init(
        url: URL = LocalStore.defaultURL, cacheRows: Int = 300, cacheBytes: Int = 64 << 20,
        now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) throws {
        db = try SQLiteDB(url: url)
        try db.migrate(Self.migrations)
        self.cacheRows = cacheRows
        self.cacheBytes = cacheBytes
        self.now = now
        // Like db.ts, seq starts from the clock; past any entry already
        // queued too, in case the clock went back.
        let maxSeq = try db.query("SELECT MAX(seq) FROM outbox").first?.first?.int ?? 0
        seqCounter = max(now(), maxSeq)
    }

    static let migrations = [
        """
        CREATE TABLE sessions (
            id TEXT PRIMARY KEY, started_at INTEGER NOT NULL, finished_at INTEGER, json BLOB NOT NULL);
        CREATE INDEX sessions_started_at ON sessions (started_at);
        CREATE TABLE sets (
            id TEXT PRIMARY KEY, session_id TEXT NOT NULL, started_at INTEGER NOT NULL, json BLOB NOT NULL);
        CREATE INDEX sets_session_id ON sets (session_id);
        CREATE TABLE outbox (
            key TEXT PRIMARY KEY, kind TEXT NOT NULL, id TEXT NOT NULL,
            rev INTEGER NOT NULL, seq INTEGER NOT NULL, rejected TEXT);
        CREATE INDEX outbox_seq ON outbox (seq);
        CREATE TABLE cache (
            key TEXT PRIMARY KEY, at INTEGER NOT NULL, used INTEGER NOT NULL,
            size INTEGER NOT NULL, json BLOB NOT NULL);
        CREATE INDEX cache_used ON cache (used);
        CREATE TABLE meta (key TEXT PRIMARY KEY, value BLOB);
        """
    ]

    // MARK: - Sessions and sets

    private func nextSeq() -> Int64 {
        seqCounter += 1
        return seqCounter
    }

    private func enqueue(_ kind: OutboxKind, _ id: String, rev: Int64) throws {
        // A re-queue clears any old refusal: the record changed.
        try db.run(
            "INSERT OR REPLACE INTO outbox (key, kind, id, rev, seq, rejected) VALUES (?, ?, ?, ?, ?, NULL)",
            .text(OutboxEntry.key(kind, id)), .text(kind.rawValue), .text(id), .int(rev), .int(nextSeq()))
    }

    private func putSession(_ s: LocalSession) throws {
        try db.run(
            "INSERT OR REPLACE INTO sessions (id, started_at, finished_at, json) VALUES (?, ?, ?, ?)",
            .text(s.id), .int(s.session.startedAt), s.session.finishedAt.map { .int($0) } ?? .null,
            .blob(try Self.encoder.encode(s)))
    }

    private func putSet(_ x: SetRecord) throws {
        try db.run(
            "INSERT OR REPLACE INTO sets (id, session_id, started_at, json) VALUES (?, ?, ?, ?)",
            .text(x.id), .text(x.sessionID), .int(x.startedAt), .blob(try Self.encoder.encode(x)))
    }

    /// Saves a session and queues it for upload, in one transaction.
    public func saveSession(_ s: LocalSession) throws {
        try db.transaction {
            try putSession(s)
            try enqueue(.session, s.id, rev: s.session.updatedAt)
        }
    }

    /// Saves cursor-only changes (position in the workout), which never sync.
    public func saveCursor(_ s: LocalSession) throws {
        try putSession(s)
    }

    /// Saves a set and queues it for upload, in one transaction.
    public func saveSet(_ x: SetRecord) throws {
        try db.transaction {
            try putSet(x)
            try enqueue(.set, x.id, rev: x.updatedAt)
        }
    }

    /// Discards a session started by mistake: gone from this device now, and
    /// from the server when the queue next drains.
    public func discardSession(id: String) throws {
        try db.transaction {
            for row in try db.query("SELECT id FROM sets WHERE session_id = ?", .text(id)) {
                guard let setID = row[0].text else { continue }
                try db.run("DELETE FROM outbox WHERE key = ?", .text(OutboxEntry.key(.set, setID)))
            }
            try db.run("DELETE FROM sets WHERE session_id = ?", .text(id))
            try db.run("DELETE FROM sessions WHERE id = ?", .text(id))
            try db.run("DELETE FROM outbox WHERE key = ?", .text(OutboxEntry.key(.session, id)))
            try enqueue(.sessionDelete, id, rev: now())
        }
    }

    /// Whether anything of these sessions (the sessions or their sets) is
    /// still waiting to upload. Entries the server refused never will, so
    /// they don't count.
    public func pendingFor(_ ids: [String]) throws -> Bool {
        let wanted = Set(ids)
        for e in try liveEntries() {
            if e.kind != .set {
                if wanted.contains(e.id) { return true }
            } else if let owner = try setOwner(e.id), wanted.contains(owner) {
                return true
            }
        }
        return false
    }

    private func setOwner(_ setID: String) throws -> String? {
        try db.query("SELECT session_id FROM sets WHERE id = ?", .text(setID)).first?.first?.text
    }

    /// Follows a merge made elsewhere: the merged-away session goes from this
    /// device, and the kept one, if this device has it, takes the server's
    /// copy (plan, finish and sets) but keeps its own cursor. Only call it
    /// with nothing of either waiting to upload (pendingFor), or a local edit
    /// would be lost; `applyMergeIfSettled` checks that in the same step.
    public func applyMerge(from: String, into: Summary?) throws {
        try db.transaction {
            try db.run("DELETE FROM sets WHERE session_id = ?", .text(from))
            try db.run("DELETE FROM sessions WHERE id = ?", .text(from))
            guard let into, var local = try session(id: into.session.id) else { return }
            var server = into.session
            server.progress = nil
            local.session = server
            try putSession(local)
            try db.run("DELETE FROM sets WHERE session_id = ?", .text(server.id))
            for s in into.sets { try putSet(s) }
        }
    }

    /// applyMerge, unless something of either session is waiting to upload
    /// by now. Returns whether it applied.
    public func applyMergeIfSettled(from: String, intoID: String, summary: Summary?) throws -> Bool {
        guard try !pendingFor([from, intoID]) else { return false }
        try applyMerge(from: from, into: summary)
        return true
    }

    /// Merges up to this time (epoch ms) have been followed on this device.
    public func mergesSince() throws -> Int64 {
        try db.query("SELECT value FROM meta WHERE key = 'merges_since'").first?.first?.int ?? 0
    }

    public func setMergesSince(_ at: Int64) throws {
        try db.run("INSERT OR REPLACE INTO meta (key, value) VALUES ('merges_since', ?)", .int(at))
    }

    public func session(id: String) throws -> LocalSession? {
        try decodeFirst(db.query("SELECT json FROM sessions WHERE id = ?", .text(id)))
    }

    public func set(id: String) throws -> SetRecord? {
        try decodeFirst(db.query("SELECT json FROM sets WHERE id = ?", .text(id)))
    }

    /// A session's sets in the order they were lifted.
    public func sets(sessionID: String) throws -> [SetRecord] {
        try decodeAll(db.query("SELECT json FROM sets WHERE session_id = ? ORDER BY started_at, id", .text(sessionID)))
    }

    /// The unfinished session, if one is in progress on this device: the
    /// latest started.
    public func activeSession() throws -> LocalSession? {
        try decodeFirst(
            db.query("SELECT json FROM sessions WHERE finished_at IS NULL ORDER BY started_at DESC, id DESC LIMIT 1"))
    }

    /// Finished sessions on this device, latest first.
    public func localFinished(limit: Int) throws -> [LocalSession] {
        try decodeAll(
            db.query(
                "SELECT json FROM sessions WHERE finished_at IS NOT NULL ORDER BY started_at DESC, id DESC LIMIT ?",
                .int(Int64(limit))))
    }

    private func decodeFirst<T: Decodable>(_ rows: [[SQLValue]]) throws -> T? {
        guard let data = rows.first?.first?.blob else { return nil }
        return try Self.decoder.decode(T.self, from: data)
    }

    private func decodeAll<T: Decodable>(_ rows: [[SQLValue]]) throws -> [T] {
        try rows.compactMap { $0.first?.blob }.map { try Self.decoder.decode(T.self, from: $0) }
    }

    // MARK: - Outbox

    /// Every entry, refused ones included, in the order queued.
    public func outbox() throws -> [OutboxEntry] {
        try db.query("SELECT kind, id, rev, seq, rejected FROM outbox ORDER BY seq").compactMap { row in
            guard let kind = row[0].text.flatMap(OutboxKind.init(rawValue:)), let id = row[1].text else { return nil }
            return OutboxEntry(kind: kind, id: id, rev: row[2].int ?? 0, seq: row[3].int ?? 0, rejected: row[4].text)
        }
    }

    private func liveEntries() throws -> [OutboxEntry] {
        try outbox().filter { $0.rejected == nil }
    }

    /// Drops an entry after its upload, unless it was queued again while the
    /// upload ran (its seq moved): the newer copy still has to go.
    @discardableResult
    public func removeOutbox(key: String, ifSeq seq: Int64) throws -> Bool {
        try db.run("DELETE FROM outbox WHERE key = ? AND seq = ?", .text(key), .int(seq))
        return db.changes > 0
    }

    /// Drops an entry whatever its seq.
    public func removeOutbox(key: String) throws {
        try db.run("DELETE FROM outbox WHERE key = ?", .text(key))
    }

    /// Flags an entry the server will never accept as it is. Only that copy:
    /// if it was queued again meanwhile, the new copy still gets its try.
    public func markRejected(key: String, seq: Int64, reason: String) throws {
        try db.run("UPDATE outbox SET rejected = ? WHERE key = ? AND seq = ?", .text(reason), .text(key), .int(seq))
    }

    /// The queue as the sync line counts it.
    public func outboxCounts() throws -> OutboxCounts {
        let all = try outbox()
        let live = all.filter { $0.rejected == nil }
        var owners: [String: String] = [:]
        for e in live where e.kind == .set {
            if let owner = try setOwner(e.id) { owners[e.id] = owner }
        }
        let w = Pending.countWaiting(live.map { ($0.kind.rawValue, $0.id) }) { owners[$0] }
        return OutboxCounts(pending: live.count, sets: w.sets, others: w.others, rejected: all.count - live.count)
    }

    // MARK: - Cache

    /// A cached response and when it was saved.
    public struct Cached: Sendable {
        public var data: Data
        public var savedAt: Date
    }

    /// The last copy saved under `key`. Reading it counts as use, so it's
    /// among the last to be pruned.
    public func cached(_ key: String) throws -> Cached? {
        guard let row = try db.query("SELECT json, at FROM cache WHERE key = ?", .text(key)).first,
            let data = row[0].blob, let at = row[1].int
        else { return nil }
        try db.run("UPDATE cache SET used = (SELECT MAX(used) FROM cache) + 1 WHERE key = ?", .text(key))
        return Cached(data: data, savedAt: Date(timeIntervalSince1970: Double(at) / 1000))
    }

    /// Saves a copy under `key`, then prunes the least recently used copies
    /// past the row and byte bounds.
    public func putCache(_ key: String, data: Data) throws {
        try db.transaction {
            try db.run(
                """
                INSERT OR REPLACE INTO cache (key, at, used, size, json)
                VALUES (?, ?, (SELECT COALESCE(MAX(used), 0) + 1 FROM cache), ?, ?)
                """, .text(key), .int(now()), .int(Int64(data.count)), .blob(data))
            try db.run(
                "DELETE FROM cache WHERE key NOT IN (SELECT key FROM cache ORDER BY used DESC LIMIT ?)",
                .int(Int64(cacheRows)))
            try db.run(
                """
                DELETE FROM cache WHERE key IN (
                    SELECT key FROM (SELECT key, SUM(size) OVER (ORDER BY used DESC) AS run FROM cache)
                    WHERE run > ?)
                """, .int(Int64(cacheBytes)))
        }
    }

    /// A cached value decoded, with when it was saved.
    public func cachedValue<T: Decodable>(_ type: T.Type, key: String) throws -> (value: T, savedAt: Date)? {
        guard let c = try cached(key) else { return nil }
        return (try Self.decoder.decode(T.self, from: c.data), c.savedAt)
    }

    public func putCacheValue<T: Encodable>(_ value: T, key: String) throws {
        try putCache(key, data: try Self.encoder.encode(value))
    }

    /// Today's screen, kept per date for offline starts (db.ts cacheToday).
    public func cacheToday(_ t: Today) throws {
        try putCacheValue(t, key: "today:\(t.date)")
    }

    public func cachedToday(date: String) throws -> (value: Today, savedAt: Date)? {
        try cachedValue(Today.self, key: "today:\(date)")
    }
}
