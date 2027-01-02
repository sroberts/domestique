import Foundation

/// What an outbox entry uploads.
public enum OutboxKind: String, Codable, Hashable, Sendable {
    case session
    case set
    case sessionDelete = "session-delete"
}

/// One record waiting to upload. Keyed `kind:id`, so repeated edits to a
/// record coalesce into one upload of its latest copy.
public struct OutboxEntry: Hashable, Sendable {
    public var key: String
    public var kind: OutboxKind
    public var id: String
    /// The record's updated_at when queued.
    public var rev: Int64
    /// Order of queueing; bumped by every re-queue, which is how an upload
    /// tells that the record changed under it.
    public var seq: Int64
    /// Why the server refused it (a 4xx other than auth). Kept, never
    /// dropped, and never retried.
    public var rejected: String?

    public init(kind: OutboxKind, id: String, rev: Int64, seq: Int64, rejected: String? = nil) {
        self.key = Self.key(kind, id)
        self.kind = kind
        self.id = id
        self.rev = rev
        self.seq = seq
        self.rejected = rejected
    }

    public static func key(_ kind: OutboxKind, _ id: String) -> String {
        "\(kind.rawValue):\(id)"
    }
}

/// The queue as the sync line counts it.
public struct OutboxCounts: Hashable, Sendable {
    /// Entries still to upload.
    public var pending: Int
    /// Of pending, set records: what the athlete counts.
    public var sets: Int
    /// Of pending, changes that aren't a set or a session riding with its sets.
    public var others: Int
    /// Entries the server refused, kept.
    public var rejected: Int

    public init(pending: Int = 0, sets: Int = 0, others: Int = 0, rejected: Int = 0) {
        self.pending = pending
        self.sets = sets
        self.others = others
        self.rejected = rejected
    }
}
