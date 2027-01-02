import Foundation
import Testing

@testable import DomestiqueCore

/// Errors the fake transport throws, and how the app would classify them.
enum FakeFailure: Error {
    case offline, auth, server
    case http(Int)
    case merged(String)

    static let classify: @Sendable (any Error) -> SyncFailure = { error in
        switch error as? FakeFailure {
        case .offline: .offline
        case .auth: .auth
        case .http(let status): .rejected(status: status, message: "refused \(status)")
        case .merged(let id): .mergedInto(id)
        case .server, nil: .server
        }
    }
}

/// A server that records what it was sent and answers as scripted.
actor FakeTransport: SyncTransport {
    enum Call: Equatable {
        case session(String), set(String), delete(String), merges(Int64), summary(String)
    }

    private(set) var calls: [Call] = []
    private(set) var sessions: [Session] = []
    private(set) var offsets: [Int64] = []
    /// Thrown for a call, by default none.
    var failure: (@Sendable (Call) -> FakeFailure?) = { _ in nil }
    /// Runs inside a call, before it answers.
    var during: (@Sendable (Call) async -> Void)?
    var mergeList: [Merge] = []
    var summaries: [String: Summary] = [:]

    func script(_ f: @escaping @Sendable (Call) -> FakeFailure?) {
        failure = f
    }

    func whileUploading(_ f: @escaping @Sendable (Call) async -> Void) {
        during = f
    }

    func setMerges(_ m: [Merge], summaries: [String: Summary]) {
        mergeList = m
        self.summaries = summaries
    }

    private func answer(_ call: Call) async throws {
        calls.append(call)
        if let during { await during(call) }
        if let f = failure(call) { throw f }
    }

    func putSession(_ s: Session, clockOffsetMs: Int64) async throws {
        sessions.append(s)
        offsets.append(clockOffsetMs)
        try await answer(.session(s.id))
    }

    func putSet(_ s: SetRecord) async throws {
        try await answer(.set(s.id))
    }

    func deleteSession(id: String) async throws {
        try await answer(.delete(id))
    }

    func merges(since: Int64) async throws -> [Merge] {
        try await answer(.merges(since))
        return mergeList.filter { $0.mergedAt > since }
    }

    func summary(id: String) async throws -> Summary {
        try await answer(.summary(id))
        guard let s = summaries[id] else { throw FakeFailure.http(404) }
        return s
    }
}

/// A clock whose sleeps wait until the test lets them go.
final class ManualClock: Sendable {
    private struct State {
        var now: Int64 = 1_700_000_000_000
        var sleeps: [(id: UUID, duration: Duration, resume: CheckedContinuation<Void, any Error>)] = []
        var requested: [Duration] = []
    }

    private let state = LockedBox(State())

    var clock: SyncClock {
        SyncClock(now: { [state] in state.with { $0.now } }, sleep: { [self] d in try await self.sleep(d) })
    }

    func advance(ms: Int64) {
        state.with { $0.now += ms }
    }

    /// Every sleep asked for, in order.
    var requested: [Duration] { state.with { $0.requested } }
    var waiting: Int { state.with { $0.sleeps.count } }

    private func sleep(_ d: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                let cancelled = state.with { s -> Bool in
                    if Task.isCancelled { return true }
                    s.sleeps.append((id, d, c))
                    s.requested.append(d)
                    return false
                }
                if cancelled { c.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let c = state.with { s -> CheckedContinuation<Void, any Error>? in
                guard let i = s.sleeps.firstIndex(where: { $0.id == id }) else { return nil }
                return s.sleeps.remove(at: i).resume
            }
            c?.resume(throwing: CancellationError())
        }
    }

    /// Ends the oldest sleep, as if its time had passed.
    func fire() {
        let c = state.with { s in s.sleeps.isEmpty ? nil : s.sleeps.removeFirst().resume }
        c?.resume()
    }
}

final class LockedBox<T: Sendable>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()

    init(_ value: T) {
        self.value = value
    }

    func with<R>(_ f: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return f(&value)
    }
}

/// Polls until `condition` holds, for work the engine starts on its own.
func eventually(_ condition: @Sendable () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<2000 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(1))
    }
    Issue.record("condition never held", sourceLocation: sourceLocation)
}

struct SyncHarness {
    let store: LocalStore
    let transport = FakeTransport()
    let clock = ManualClock()
    let engine: SyncEngine

    init(offset: Int64 = 1_234) throws {
        store = try StoreFixture.store()
        engine = SyncEngine(
            store: store, transport: transport, classify: FakeFailure.classify, clockOffset: { offset },
            clock: clock.clock)
    }
}

@Suite struct SyncEngineTests {
    @Test func drainsInQueueOrder() async throws {
        let h = try SyncHarness()
        try await h.store.saveSession(StoreFixture.session("s1"))
        try await h.store.saveSet(StoreFixture.set("a", session: "s1"))
        try await h.store.saveSet(StoreFixture.set("b", session: "s1"))
        try await h.store.discardSession(id: "s0")
        await h.engine.flush()
        await h.engine.settle()

        let calls = await h.transport.calls
        #expect(Array(calls.prefix(4)) == [.session("s1"), .set("a"), .set("b"), .delete("s0")])
        #expect(try await h.store.outbox().isEmpty)
        let snap = await h.engine.current
        #expect(snap.status == .idle)
        #expect(snap.counts == OutboxCounts())
        #expect(snap.lastSynced == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func sessionGoesUpWithoutItsCursorAndWithTheClockOffset() async throws {
        let h = try SyncHarness(offset: -4_321)
        try await h.store.saveSession(StoreFixture.session("s1"))
        await h.engine.flush()
        let sent = try #require(await h.transport.sessions.first)
        #expect(sent.clockOffsetMs == -4_321)
        #expect(await h.transport.offsets == [-4_321])
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(sent)) as? [String: Any])
        #expect(json["cursor"] == nil)
        #expect(json["clock_offset_ms"] as? Int == -4_321)
        #expect(json["progress"] == nil)
        // The local copy keeps its cursor.
        #expect(try await h.store.session(id: "s1")?.cursor.weightOverride == ["0": 102.5])
    }

    @Test func offlineBacksOffFromTwoSecondsToAMinute() async throws {
        let h = try SyncHarness()
        await h.transport.script { _ in .offline }
        try await h.store.saveSet(StoreFixture.set("a", session: "s1"))
        await h.engine.flush()
        #expect(await h.engine.current.status == .offline)
        #expect(await h.engine.current.counts.pending == 1)

        for n in 1...7 {
            await eventually { h.clock.waiting == 1 }
            #expect(h.clock.requested.count == n)
            h.clock.fire()
            await eventually { h.clock.requested.count == n + 1 }
        }
        #expect(h.clock.requested == [2, 4, 8, 16, 32, 60, 60, 60].map { Duration.seconds($0) })

        // Back online: the next retry drains it and the backoff starts over.
        await h.transport.script { _ in nil }
        await eventually { h.clock.waiting == 1 }
        h.clock.fire()
        await eventually { await h.engine.current.status == .idle }
        #expect(try await h.store.outbox().isEmpty)
        #expect(await h.engine.backoff == .seconds(2))
    }

    @Test func aWriteCutsTheBackoffShort() async throws {
        let h = try SyncHarness()
        await h.transport.script { _ in .offline }
        try await h.store.saveSet(StoreFixture.set("a", session: "s1"))
        await h.engine.flush()
        await eventually { h.clock.waiting == 1 }
        await h.transport.script { _ in nil }
        await h.engine.flush()
        // The pending retry was cancelled, not left to fire.
        #expect(h.clock.waiting == 0)
        #expect(try await h.store.outbox().isEmpty)
    }

    @Test func authStopsUntilResumed() async throws {
        let h = try SyncHarness()
        await h.transport.script { _ in .auth }
        try await h.store.saveSet(StoreFixture.set("a", session: "s1"))
        try await h.store.saveSet(StoreFixture.set("b", session: "s1"))
        await h.engine.flush()
        #expect(await h.engine.current.status == .auth)
        #expect(await h.transport.calls == [.set("a")])
        #expect(h.clock.requested.isEmpty, "no retry timer while signed out")

        // Neither more writes, flushes nor the network coming back try again.
        await h.transport.script { _ in nil }
        try await h.store.saveSet(StoreFixture.set("c", session: "s1"))
        h.engine.kick()
        await h.engine.flush()
        await h.engine.networkChanged(online: true)
        await eventually { await h.engine.current.counts.pending == 3 }
        #expect(await h.transport.calls == [.set("a")])
        #expect(await h.engine.current.status == .auth)

        await h.engine.resume()
        let calls = await h.transport.calls
        #expect(Array(calls.prefix(4)) == [.set("a"), .set("a"), .set("b"), .set("c")])
        #expect(await h.engine.current.status == .idle)
        #expect(try await h.store.outbox().isEmpty)
    }

    @Test func refusedEntriesAreKeptCountedAndSkipped() async throws {
        let h = try SyncHarness()
        await h.transport.script { $0 == .set("a") ? .http(400) : nil }
        try await h.store.saveSet(StoreFixture.set("a", session: "s1"))
        try await h.store.saveSet(StoreFixture.set("b", session: "s1"))
        await h.engine.flush()

        #expect(await h.transport.calls.prefix(2) == [.set("a"), .set("b")])
        let left = try await h.store.outbox()
        #expect(left.map(\.key) == ["set:a"])
        #expect(left.first?.rejected == "refused 400")
        let snap = await h.engine.current
        #expect(snap.status == .idle)
        #expect(snap.counts == OutboxCounts(pending: 0, sets: 0, others: 0, rejected: 1))

        // Never retried.
        await h.engine.flush()
        #expect(await h.transport.calls.filter { $0 == .set("a") }.count == 1)
        #expect(h.clock.requested.isEmpty)
    }

    @Test func serverErrorsRetryWithBackoff() async throws {
        let h = try SyncHarness()
        await h.transport.script { _ in .server }
        try await h.store.saveSet(StoreFixture.set("a", session: "s1"))
        try await h.store.saveSet(StoreFixture.set("b", session: "s1"))
        await h.engine.flush()
        #expect(await h.engine.current.status == .error)
        // It stops at the first failure: order is kept.
        #expect(await h.transport.calls == [.set("a")])
        await eventually { h.clock.waiting == 1 }
        #expect(h.clock.requested == [.seconds(2)])
        #expect(try await h.store.outbox().count == 2)

        await h.transport.script { _ in nil }
        h.clock.fire()
        await eventually { await h.engine.current.status == .idle }
        #expect(try await h.store.outbox().isEmpty)
    }

    @Test func anEditDuringItsUploadStillGoesUp() async throws {
        let h = try SyncHarness()
        let store = h.store
        try await h.store.saveSet(StoreFixture.set("a", session: "s1", reps: 5))
        await h.transport.whileUploading { call in
            guard call == .set("a") else { return }
            try? await store.saveSet(StoreFixture.set("a", session: "s1", reps: 7, updatedAt: 9_000))
        }
        await h.engine.flush()
        let left = try await h.store.outbox()
        #expect(left.map(\.key) == ["set:a"])
        #expect(left.first?.rev == 9_000)
        #expect(await h.engine.current.counts.sets == 1)

        await h.transport.whileUploading { _ in }
        await h.engine.flush()
        #expect(try await h.store.outbox().isEmpty)
    }

    @Test func goingOfflineAndBackDrains() async throws {
        let h = try SyncHarness()
        await h.engine.networkChanged(online: false)
        #expect(await h.engine.current.status == .offline)
        try await h.store.saveSet(StoreFixture.set("a", session: "s1"))
        await h.engine.networkChanged(online: true)
        #expect(try await h.store.outbox().isEmpty)
        #expect(await h.engine.current.status == .idle)
    }

    @Test func kickCountsAndDrains() async throws {
        let h = try SyncHarness()
        try await h.store.saveSet(StoreFixture.set("a", session: "s1"))
        h.engine.kick()
        await eventually { await h.transport.calls.contains(.set("a")) }
        await eventually { await h.engine.current.counts.pending == 0 }
    }

    @Test @MainActor func statusModelMirrorsTheEngine() async throws {
        let h = try SyncHarness()
        let model = SyncStatusModel()
        let follow = Task { await model.follow(h.engine) }
        defer { follow.cancel() }
        await h.transport.script { _ in .offline }
        try await h.store.saveSession(StoreFixture.session("s1"))
        try await h.store.saveSet(StoreFixture.set("a", session: "s1"))
        try await h.store.saveSession(StoreFixture.session("s2"))
        await h.engine.flush()
        await eventually { @MainActor in model.status == .offline && model.pending == 3 }
        #expect(model.pendingSets == 1)
        #expect(model.pendingOthers == 1)
        #expect(model.rejected == 0)
        #expect(model.lastSynced == nil)
    }

    // MARK: - Merges

    static func merge(_ from: String, _ into: String, at: Int64) -> Merge {
        Merge(from: from, into: into, mergedAt: at)
    }

    @Test func followsAMergeIntoASessionHere() async throws {
        let h = try SyncHarness()
        try await h.store.saveCursor(StoreFixture.session("s1"))
        try await h.store.saveCursor(StoreFixture.session("s2", index: 5))
        let summary = try StoreFixture.summary("s2")
        await h.transport.setMerges([Self.merge("s1", "s2", at: 100)], summaries: ["s2": summary])
        await h.engine.followMerges(force: true)

        #expect(await h.transport.calls == [.merges(0), .summary("s2")])
        #expect(try await h.store.session(id: "s1") == nil)
        let kept = try #require(try await h.store.session(id: "s2"))
        #expect(kept.cursor.index == 5)
        #expect(kept.session.plan == summary.session.plan)
        #expect(try await h.store.sets(sessionID: "s2").count == summary.sets.count)
        #expect(try await h.store.mergesSince() == 100)
    }

    @Test func aMergeOfSessionsNotHereOnlyMovesTheMark() async throws {
        let h = try SyncHarness()
        await h.transport.setMerges([Self.merge("x1", "x2", at: 50)], summaries: [:])
        await h.engine.followMerges(force: true)
        #expect(await h.transport.calls == [.merges(0)])
        #expect(try await h.store.mergesSince() == 50)
    }

    @Test func aMergeWaitsWhileEitherSessionHasUploads() async throws {
        let h = try SyncHarness()
        try await h.store.saveCursor(StoreFixture.session("s1"))
        try await h.store.saveSet(StoreFixture.set("a", session: "s2"))
        await h.transport.setMerges([Self.merge("s1", "s2", at: 100)], summaries: ["s2": try StoreFixture.summary("s2")])
        await h.engine.followMerges(force: true)
        #expect(try await h.store.session(id: "s1") != nil)
        #expect(try await h.store.mergesSince() == 0)
        #expect(await h.transport.calls == [.merges(0)])
    }

    @Test func aSessionMergedOnAgainDropsTheMergedOne() async throws {
        let h = try SyncHarness()
        try await h.store.saveCursor(StoreFixture.session("s1"))
        try await h.store.saveCursor(StoreFixture.session("s2"))
        await h.transport.setMerges([Self.merge("s1", "s2", at: 100)], summaries: [:])
        await h.transport.script { $0 == .summary("s2") ? .merged("s3") : nil }
        await h.engine.followMerges(force: true)
        #expect(try await h.store.session(id: "s1") == nil)
        // Left for the later entry that follows s2 into s3.
        #expect(try await h.store.session(id: "s2") != nil)
        #expect(try await h.store.mergesSince() == 100)
    }

    @Test func aFailedSummaryLeavesTheMergeForNextTime() async throws {
        let h = try SyncHarness()
        try await h.store.saveCursor(StoreFixture.session("s1"))
        await h.transport.setMerges([Self.merge("s1", "s2", at: 100)], summaries: [:])
        await h.transport.script { $0 == .summary("s2") ? .offline : nil }
        await h.engine.followMerges(force: true)
        #expect(try await h.store.session(id: "s1") != nil)
        #expect(try await h.store.mergesSince() == 0)
    }

    @Test func mergesAreFollowedAtMostEveryFiveMinutes() async throws {
        let h = try SyncHarness()
        await h.engine.followMerges()
        await h.engine.followMerges()
        #expect(await h.transport.calls == [.merges(0)])
        h.clock.advance(ms: 4 * 60_000)
        await h.engine.followMerges()
        #expect(await h.transport.calls.count == 1)
        await h.engine.followMerges(force: true)
        #expect(await h.transport.calls.count == 2)
        h.clock.advance(ms: 5 * 60_000)
        await h.engine.followMerges()
        #expect(await h.transport.calls.count == 3)
    }

    @Test func anEmptyQueueLooksForMerges() async throws {
        let h = try SyncHarness()
        await h.engine.flush()
        await h.engine.settle()
        #expect(await h.transport.calls == [.merges(0)])
    }
}
