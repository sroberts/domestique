import Foundation
import SQLite3

/// Something SQLite refused, with its own message.
public struct SQLiteError: Error, CustomStringConvertible, Sendable {
    public let code: Int32
    public let message: String

    public var description: String { "SQLite \(code): \(message)" }
}

/// A value bound into, or read out of, a statement.
enum SQLValue: Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)

    var int: Int64? {
        if case .int(let v) = self { return v }
        return nil
    }

    var text: String? {
        if case .text(let v) = self { return v }
        return nil
    }

    var blob: Data? {
        switch self {
        case .blob(let v): v
        // An empty blob reads back as NULL; a text column read as bytes.
        case .null: nil
        case .text(let s): Data(s.utf8)
        default: nil
        }
    }
}

/// The smallest wrapper over the system SQLite that the store needs: one
/// connection, cached prepared statements, transactions and user_version
/// migrations. Not thread-safe by design: it's opened without SQLite's own
/// mutex because exactly one actor (LocalStore) owns it.
final class SQLiteDB {
    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]
    private var depth = 0

    /// Opens (creating) the database at `url`, in WAL mode with full syncs:
    /// a logged set must survive the phone dying a moment later.
    init(url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #if os(iOS)
            // Readable after the first unlock, so a background upload or a
            // Live Activity button works with the phone locked. Set on the
            // folder too, so the -wal and -shm files inherit it.
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dir.path)
        #endif
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        let rc = sqlite3_open_v2(url.path, &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open"
            sqlite3_close_v2(db)
            throw SQLiteError(code: rc, message: message)
        }
        handle = db
        sqlite3_busy_timeout(db, 5000)
        try exec("PRAGMA journal_mode = WAL")
        try exec("PRAGMA synchronous = FULL")
        try exec("PRAGMA foreign_keys = ON")
        #if os(iOS)
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                    ofItemAtPath: url.path + suffix)
            }
        #endif
    }

    deinit {
        close()
    }

    func close() {
        for stmt in statements.values { sqlite3_finalize(stmt) }
        statements = [:]
        if let handle { sqlite3_close_v2(handle) }
        handle = nil
    }

    private func error(_ rc: Int32) -> SQLiteError {
        SQLiteError(code: rc, message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "closed")
    }

    /// Runs one or more statements with no parameters or results.
    func exec(_ sql: String) throws {
        guard let handle else { throw SQLiteError(code: SQLITE_MISUSE, message: "closed") }
        let rc = sqlite3_exec(handle, sql, nil, nil, nil)
        guard rc == SQLITE_OK else { throw error(rc) }
    }

    private func prepared(_ sql: String) throws -> OpaquePointer {
        if let stmt = statements[sql] { return stmt }
        guard let handle else { throw SQLiteError(code: SQLITE_MISUSE, message: "closed") }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &stmt, nil)
        guard rc == SQLITE_OK, let stmt else { throw error(rc) }
        statements[sql] = stmt
        return stmt
    }

    /// SQLite copies text and blobs before bind returns.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func bind(_ stmt: OpaquePointer, _ args: [SQLValue]) throws {
        for (i, arg) in args.enumerated() {
            let at = Int32(i + 1)
            let rc: Int32 =
                switch arg {
                case .null: sqlite3_bind_null(stmt, at)
                case .int(let v): sqlite3_bind_int64(stmt, at, v)
                case .double(let v): sqlite3_bind_double(stmt, at, v)
                case .text(let v): sqlite3_bind_text(stmt, at, v, -1, Self.transient)
                case .blob(let v):
                    v.withUnsafeBytes { sqlite3_bind_blob64(stmt, at, $0.baseAddress, sqlite3_uint64($0.count), Self.transient) }
                }
            guard rc == SQLITE_OK else { throw error(rc) }
        }
    }

    private func column(_ stmt: OpaquePointer, _ i: Int32) -> SQLValue {
        switch sqlite3_column_type(stmt, i) {
        case SQLITE_INTEGER: return .int(sqlite3_column_int64(stmt, i))
        case SQLITE_FLOAT: return .double(sqlite3_column_double(stmt, i))
        case SQLITE_TEXT: return .text(String(cString: sqlite3_column_text(stmt, i)))
        case SQLITE_BLOB:
            let n = Int(sqlite3_column_bytes(stmt, i))
            guard n > 0, let p = sqlite3_column_blob(stmt, i) else { return .blob(Data()) }
            return .blob(Data(bytes: p, count: n))
        default: return .null
        }
    }

    /// Runs a statement and returns every row.
    @discardableResult
    func query(_ sql: String, _ args: SQLValue...) throws -> [[SQLValue]] {
        try query(sql, args)
    }

    @discardableResult
    func query(_ sql: String, _ args: [SQLValue]) throws -> [[SQLValue]] {
        let stmt = try prepared(sql)
        defer {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        }
        try bind(stmt, args)
        var rows: [[SQLValue]] = []
        let n = sqlite3_column_count(stmt)
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw error(rc) }
            rows.append((0..<n).map { column(stmt, $0) })
        }
        return rows
    }

    /// Runs a statement for its effect.
    func run(_ sql: String, _ args: SQLValue...) throws {
        try query(sql, args)
    }

    /// Rows the last insert, update or delete touched.
    var changes: Int {
        handle.map { Int(sqlite3_changes($0)) } ?? 0
    }

    /// Runs `body` in one transaction: all of it lands, or none of it.
    /// Nested calls join the outer transaction.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        if depth > 0 {
            depth += 1
            defer { depth -= 1 }
            return try body()
        }
        try exec("BEGIN IMMEDIATE")
        depth = 1
        defer { depth = 0 }
        do {
            let result = try body()
            try exec("COMMIT")
            return result
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    var userVersion: Int {
        get throws { Int(try query("PRAGMA user_version").first?.first?.int ?? 0) }
    }

    /// Brings the schema up to date: step N runs once, when user_version is
    /// below N, and each step commits with its version bump.
    func migrate(_ steps: [String]) throws {
        let current = try userVersion
        guard current < steps.count else { return }
        for (i, sql) in steps.enumerated() where i >= current {
            try transaction {
                try exec(sql)
                try exec("PRAGMA user_version = \(i + 1)")
            }
        }
    }
}
