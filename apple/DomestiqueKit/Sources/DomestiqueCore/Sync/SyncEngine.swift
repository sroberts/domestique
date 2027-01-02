import Foundation

/// What the sync line shows.
public enum SyncStatus: String, Sendable, Hashable {
    case idle, syncing, offline, auth, error
}

/// The engine's state at one moment, published to the status model.
public struct SyncSnapshot: Hashable, Sendable {
    public var status: SyncStatus = .idle
    public var counts = OutboxCounts()
    /// When the queue last drained to the end.
    public var lastSynced: Date?

    public init(status: SyncStatus = .idle, counts: OutboxCounts = OutboxCounts(), lastSynced: Date? = nil) {
        self.status = status
        self.counts = counts
        self.lastSynced = lastSynced
    }
}

/// The offline queue, a port of the PWA's sync.svelte.ts. Records are written
/// to the LocalStore first; this uploads them whenever a connection exists.
/// Nothing is ever dropped: auth failures wait for sign-in, network failures
/// wait for the network, and server refusals are kept and counted.
public actor SyncEngine {
    private let store: LocalStore
    private let transport: any SyncTransport
    private let classify: @Sendable (any Error) -> SyncFailure
    private let clockOffset: @Sendable () -> Int64
    private let clock: SyncClock

    private var snapshot = SyncSnapshot()
    private var subscribers: [UUID: AsyncStream<SyncSnapshot>.Continuation] = [:]

    private var running = false
    private var again = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var retryTask: Task<Void, Never>?
    private var mergeTask: Task<Void, Never>?
    private(set) var backoff: Duration = .seconds(2)
    private var mergesAt: Int64?
    private var online = true

    static let firstBackoff: Duration = .seconds(2)
    static let maxBackoff: Duration = .seconds(60)
    static let mergeEvery: Int64 = 5 * 60_000

    /// - Parameters:
    ///   - classify: maps the transport's errors to how the queue treats them.
    ///   - clockOffset: the latest server-minus-device reading (ms), sent with
    ///     each session so the server can put set times on true time.
    public init(
        store: LocalStore, transport: any SyncTransport, classify: @escaping @Sendable (any Error) -> SyncFailure,
        clockOffset: @escaping @Sendable () -> Int64, clock: SyncClock = .system
    ) {
        self.store = store
        self.transport = transport
        self.classify = classify
        self.clockOffset = clockOffset
        self.clock = clock
    }

    // MARK: - State

    public var current: SyncSnapshot { snapshot }

    /// Every change of state, starting with the current one.
    public func updates() -> AsyncStream<SyncSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: SyncSnapshot.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        subscribers[id] = continuation
        continuation.yield(snapshot)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(id) }
        }
        return stream
    }

    private func unsubscribe(_ id: UUID) {
        subscribers[id] = nil
    }

    private func update(_ change: (inout SyncSnapshot) -> Void) {
        var next = snapshot
        change(&next)
        guard next != snapshot else { return }
        snapshot = next
        for c in subscribers.values { c.yield(next) }
    }

    private var status: SyncStatus {
        get { snapshot.status }
        set { update { $0.status = newValue } }
    }

    // MARK: - Triggers

    /// Counts the queue and drains it; call once at launch.
    public func start() async {
        await refreshCount()
        await flush()
    }

    /// Called after every local write. Doesn't wait for the upload.
    public nonisolated func kick() {
        Task { await self.kicked() }
    }

    private func kicked() async {
        await refreshCount()
        // Signed out: the queue waits for resume(), not for every set logged.
        guard status != .auth else { return }
        await flush()
    }

    /// After sign-in: leave the auth wait and drain.
    public func resume() async {
        if status == .auth { status = online ? .idle : .offline }
        await flush()
    }

    /// The network came or went (ConnectivityTrigger).
    public func networkChanged(online: Bool) async {
        self.online = online
        guard online else {
            status = .offline
            return
        }
        if status == .offline { status = .idle }
        if status != .auth { await flush() }
    }

    public func refreshCount() async {
        guard let counts = try? await store.outboxCounts() else { return }
        update { $0.counts = counts }
    }

    /// Drains the queue, returning when it's empty or blocked (offline,
    /// signed out, or the server failing): for a background task. A call
    /// while a drain runs waits for that drain, which goes round again.
    public func flush() async {
        if running {
            again = true
            await withCheckedContinuation { waiters.append($0) }
            return
        }
        running = true
        retryTask?.cancel()
        retryTask = nil
        while true {
            repeat {
                again = false
                if status != .auth { await drain() }
            } while again
            await refreshCount()
            if !again { break }
        }
        running = false
        let done = waiters
        waiters = []
        for w in done { w.resume() }
    }

    // MARK: - Draining

    private func drain() async {
        let queue: [OutboxEntry]
        do {
            queue = try await store.outbox().filter { $0.rejected == nil }
        } catch {
            status = .error
            retry()
            return
        }
        if queue.isEmpty {
            if status != .auth { status = online ? .idle : .offline }
            startFollowingMerges()
            return
        }
        status = .syncing
        for entry in queue {
            do {
                try await upload(entry)
            } catch {
                switch classify(error) {
                case .auth:
                    status = .auth
                    return
                case .offline:
                    status = .offline
                    retry()
                    return
                case .rejected(let code, let message):
                    // The server will never accept this as it is. Keep it, flag it, move on.
                    try? await store.markRejected(key: entry.key, seq: entry.seq, reason: message.isEmpty ? "HTTP \(code)" : message)
                    continue
                case .mergedInto(let into):
                    try? await store.markRejected(key: entry.key, seq: entry.seq, reason: "merged into \(into)")
                    continue
                case .server:
                    status = .error
                    retry()
                    return
                }
            }
        }
        backoff = Self.firstBackoff
        update {
            $0.status = .idle
            $0.lastSynced = Date(timeIntervalSince1970: Double(clock.now()) / 1000)
        }
    }

    private func upload(_ entry: OutboxEntry) async throws {
        switch entry.kind {
        case .sessionDelete:
            try await transport.deleteSession(id: entry.id)
            try await store.removeOutbox(key: entry.key)
            return
        case .session:
            if let local = try await store.session(id: entry.id) {
                // The cursor is device state; the server gets the session
                // itself, with the latest clock reading.
                var s = local.session
                let offset = clockOffset()
                s.clockOffsetMs = offset
                s.progress = nil
                try await transport.putSession(s, clockOffsetMs: offset)
            }
        case .set:
            if let x = try await store.set(id: entry.id) {
                try await transport.putSet(x)
            }
        }
        // Remove the entry only if nothing newer was queued while we uploaded.
        try await store.removeOutbox(key: entry.key, ifSeq: entry.seq)
    }

    private func retry() {
        guard retryTask == nil else { return }
        let delay = backoff
        let sleep = clock.sleep
        retryTask = Task { [weak self] in
            do { try await sleep(delay) } catch { return }
            guard !Task.isCancelled else { return }
            await self?.retryFired()
        }
        backoff = min(backoff * 2, Self.maxBackoff)
    }

    private func retryFired() async {
        retryTask = nil
        await flush()
    }

    // MARK: - Merges

    private func startFollowingMerges() {
        guard mergeTask == nil else { return }
        mergeTask = Task { [weak self] in
            await self?.followMerges()
            await self?.mergeFollowed()
        }
    }

    private func mergeFollowed() {
        mergeTask = nil
    }

    /// Waits for a merge follow started by a drain; for tests.
    func settle() async {
        await mergeTask?.value
    }

    /// Drops sessions merged into others since this device last looked, and
    /// refreshes the ones they went into. At most every 5 minutes unless
    /// forced (straight after a merge from this device). A merge whose
    /// sessions still have uploads waiting is left for next time, so nothing
    /// is lost.
    public func followMerges(force: Bool = false) async {
        let now = clock.now()
        if !force, let at = mergesAt, now - at < Self.mergeEvery { return }
        mergesAt = now
        do {
            for m in try await transport.merges(since: store.mergesSince()) {
                if try await store.pendingFor([m.from, m.into]) { return }
                let from = try await store.session(id: m.from)
                let into = try await store.session(id: m.into)
                if from != nil || into != nil {
                    var summary: Summary?
                    do {
                        summary = try await transport.summary(id: m.into)
                    } catch {
                        // Merged on again since: a later entry follows that one.
                        guard case .mergedInto = classify(error) else { return }
                    }
                    // Checked again in the same step as the change, in case
                    // a set was logged while the summary loaded.
                    guard try await store.applyMergeIfSettled(from: m.from, intoID: m.into, summary: summary) else { return }
                }
                try await store.setMergesSince(m.mergedAt)
            }
        } catch {
            // Offline or signed out: next time.
        }
    }
}
