import Foundation
import Observation

/// The sync engine's state for views, on the main actor. The engine publishes
/// a snapshot only when something changed, so a burst of writes costs one
/// hop here per change of status or count, not one per write.
@MainActor @Observable
public final class SyncStatusModel {
    public private(set) var status: SyncStatus = .idle
    /// Entries still to upload.
    public private(set) var pending = 0
    /// Of pending, the set records: what the athlete counts.
    public private(set) var pendingSets = 0
    /// Of pending, changes that aren't a set or its own session.
    public private(set) var pendingOthers = 0
    /// Entries the server refused, kept.
    public private(set) var rejected = 0
    public private(set) var lastSynced: Date?

    public init() {}

    public func apply(_ s: SyncSnapshot) {
        if status != s.status { status = s.status }
        if pending != s.counts.pending { pending = s.counts.pending }
        if pendingSets != s.counts.sets { pendingSets = s.counts.sets }
        if pendingOthers != s.counts.others { pendingOthers = s.counts.others }
        if rejected != s.counts.rejected { rejected = s.counts.rejected }
        if lastSynced != s.lastSynced { lastSynced = s.lastSynced }
    }

    /// Mirrors `engine` until the calling task is cancelled; run it from
    /// the app's root `.task`.
    public func follow(_ engine: SyncEngine) async {
        for await s in await engine.updates() {
            apply(s)
        }
    }
}
