import Foundation
import Testing

@testable import DomestiqueCore

/// Records and stores for the store, sync and cache suites.
enum StoreFixture {
    static func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("domestique-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("domestique.sqlite")
    }

    static func store(
        url: URL = tempURL(), cacheRows: Int = 300, cacheBytes: Int = 64 << 20, now: Int64 = 1_700_000_000_000
    ) throws -> LocalStore {
        try LocalStore(url: url, cacheRows: cacheRows, cacheBytes: cacheBytes, now: { now })
    }

    static let plan = [Exercise(name: "Back squat", sets: [TargetSet(reps: 5, weightKg: 100)], restSeconds: 120)]

    static func session(
        _ id: String, startedAt: Int64 = 1_000, finishedAt: Int64? = nil, updatedAt: Int64 = 1_000, index: Int = 0
    ) -> LocalSession {
        LocalSession(
            session: Session(
                id: id, templateID: "lower-a", name: "Lower A", plan: plan, startedAt: startedAt, finishedAt: finishedAt,
                updatedAt: updatedAt),
            cursor: Cursor(index: index, phase: .active, phaseStartedAt: startedAt, weightOverride: ["0": 102.5]))
    }

    static func set(_ id: String, session: String, startedAt: Int64 = 2_000, reps: Int = 5, updatedAt: Int64 = 2_000) -> SetRecord {
        SetRecord(
            id: id, sessionID: session, exerciseIndex: 0, exerciseName: "Back squat", setIndex: 0, targetReps: 5,
            targetWeightKg: 100, reps: reps, weightKg: 100, startedAt: startedAt, endedAt: startedAt + 30_000,
            updatedAt: updatedAt)
    }

    static func fixture<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    /// The summary fixture, re-keyed to session `id`.
    static func summary(_ id: String) throws -> Summary {
        var s = try fixture("summary", as: Summary.self)
        s.session.id = id
        s.sets = s.sets.map { var x = $0; x.sessionID = id; return x }
        return s
    }
}

@Suite struct LocalStoreTests {
    @Test func sessionRoundTripsWithItsCursor() async throws {
        let store = try StoreFixture.store()
        let s = StoreFixture.session("s1", index: 3)
        try await store.saveSession(s)
        #expect(try await store.session(id: "s1") == s)
        #expect(try await store.session(id: "nope") == nil)
        let outbox = try await store.outbox()
        #expect(outbox.map(\.key) == ["session:s1"])
        #expect(outbox.first?.rev == 1_000)
    }

    @Test func cursorSavesDontQueue() async throws {
        let store = try StoreFixture.store()
        var s = StoreFixture.session("s1")
        try await store.saveCursor(s)
        s.cursor.index = 2
        try await store.saveCursor(s)
        #expect(try await store.session(id: "s1")?.cursor.index == 2)
        #expect(try await store.outbox().isEmpty)
    }

    @Test func setsComeBackInLiftingOrder() async throws {
        let store = try StoreFixture.store()
        try await store.saveSet(StoreFixture.set("b", session: "s1", startedAt: 3_000))
        try await store.saveSet(StoreFixture.set("a", session: "s1", startedAt: 2_000))
        try await store.saveSet(StoreFixture.set("c", session: "s2", startedAt: 1_000))
        #expect(try await store.sets(sessionID: "s1").map(\.id) == ["a", "b"])
        #expect(try await store.set(id: "c") == StoreFixture.set("c", session: "s2", startedAt: 1_000))
        #expect(try await store.outbox().map(\.key) == ["set:b", "set:a", "set:c"])
    }

    @Test func editsCoalesceIntoOneEntry() async throws {
        let store = try StoreFixture.store()
        try await store.saveSet(StoreFixture.set("a", session: "s1"))
        let first = try #require(try await store.outbox().first)
        try await store.saveSet(StoreFixture.set("a", session: "s1", reps: 6, updatedAt: 2_500))
        let entries = try await store.outbox()
        #expect(entries.count == 1)
        #expect(entries[0].rev == 2_500)
        #expect(entries[0].seq > first.seq)
        #expect(try await store.set(id: "a")?.reps == 6)
    }

    @Test func recordAndEntryLandTogetherOrNotAtAll() async throws {
        let url = StoreFixture.tempURL()
        let store = try StoreFixture.store(url: url)
        // A second connection makes every outbox insert fail.
        let other = try SQLiteDB(url: url)
        try other.exec("CREATE TRIGGER refuse BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT, 'refused'); END")
        await #expect(throws: SQLiteError.self) { try await store.saveSession(StoreFixture.session("s1")) }
        await #expect(throws: SQLiteError.self) { try await store.saveSet(StoreFixture.set("a", session: "s1")) }
        #expect(try await store.session(id: "s1") == nil)
        #expect(try await store.set(id: "a") == nil)
        try other.exec("DROP TRIGGER refuse")
        try await store.saveSession(StoreFixture.session("s1"))
        #expect(try await store.session(id: "s1") != nil)
        #expect(try await store.outbox().count == 1)
    }

    @Test func transactionRollsBack() throws {
        let db = try SQLiteDB(url: StoreFixture.tempURL())
        try db.exec("CREATE TABLE t (x INTEGER)")
        struct Boom: Error {}
        #expect(throws: Boom.self) {
            try db.transaction {
                try db.run("INSERT INTO t VALUES (1)")
                throw Boom()
            }
        }
        #expect(try db.query("SELECT COUNT(*) FROM t").first?.first == .int(0))
    }

    @Test func entryQueuedAgainDuringUploadSurvives() async throws {
        let store = try StoreFixture.store()
        try await store.saveSet(StoreFixture.set("a", session: "s1"))
        let uploading = try #require(try await store.outbox().first)
        // Edited while the upload was in flight.
        try await store.saveSet(StoreFixture.set("a", session: "s1", reps: 4, updatedAt: 3_000))
        #expect(try await store.removeOutbox(key: uploading.key, ifSeq: uploading.seq) == false)
        let left = try #require(try await store.outbox().first)
        #expect(left.rev == 3_000)
        #expect(try await store.removeOutbox(key: left.key, ifSeq: left.seq))
        #expect(try await store.outbox().isEmpty)
    }

    @Test func refusalSticksToTheCopyRefused() async throws {
        let store = try StoreFixture.store()
        try await store.saveSet(StoreFixture.set("a", session: "s1"))
        let old = try #require(try await store.outbox().first)
        try await store.saveSet(StoreFixture.set("a", session: "s1", reps: 4, updatedAt: 3_000))
        try await store.markRejected(key: old.key, seq: old.seq, reason: "reps must be 0-100")
        #expect(try await store.outbox().first?.rejected == nil)
        let current = try #require(try await store.outbox().first)
        try await store.markRejected(key: current.key, seq: current.seq, reason: "reps must be 0-100")
        #expect(try await store.outbox().first?.rejected == "reps must be 0-100")
        #expect(try await store.outboxCounts() == OutboxCounts(pending: 0, sets: 0, others: 0, rejected: 1))
        // Edited again, it gets another try.
        try await store.saveSet(StoreFixture.set("a", session: "s1", reps: 5, updatedAt: 4_000))
        #expect(try await store.outbox().first?.rejected == nil)
    }

    @Test func discardQueuesTheDeleteAndDropsTheRest() async throws {
        let store = try StoreFixture.store(now: 9_999)
        try await store.saveSession(StoreFixture.session("s1"))
        try await store.saveSet(StoreFixture.set("a", session: "s1"))
        try await store.saveSet(StoreFixture.set("b", session: "s1"))
        try await store.saveSet(StoreFixture.set("c", session: "s2"))
        try await store.discardSession(id: "s1")
        #expect(try await store.session(id: "s1") == nil)
        #expect(try await store.sets(sessionID: "s1").isEmpty)
        let entries = try await store.outbox()
        #expect(entries.map(\.key) == ["set:c", "session-delete:s1"])
        #expect(entries.last?.kind == .sessionDelete)
        #expect(entries.last?.rev == 9_999)
        #expect(try await store.outboxCounts() == OutboxCounts(pending: 2, sets: 1, others: 1, rejected: 0))
    }

    @Test func pendingForCountsSetsAndSkipsRefusals() async throws {
        let store = try StoreFixture.store()
        try await store.saveCursor(StoreFixture.session("s1"))
        #expect(try await store.pendingFor(["s1"]) == false)
        try await store.saveSet(StoreFixture.set("a", session: "s1"))
        #expect(try await store.pendingFor(["s1"]))
        #expect(try await store.pendingFor(["s2"]) == false)
        let e = try #require(try await store.outbox().first)
        try await store.markRejected(key: e.key, seq: e.seq, reason: "no")
        #expect(try await store.pendingFor(["s1"]) == false)
        try await store.discardSession(id: "s2")
        #expect(try await store.pendingFor(["s2"]))
    }

    @Test func countsTreatASessionWithItsSetsAsSets() async throws {
        let store = try StoreFixture.store()
        try await store.saveSession(StoreFixture.session("s1"))
        try await store.saveSet(StoreFixture.set("a", session: "s1"))
        try await store.saveSet(StoreFixture.set("b", session: "s1"))
        #expect(try await store.outboxCounts() == OutboxCounts(pending: 3, sets: 2, others: 0, rejected: 0))
        try await store.saveSession(StoreFixture.session("s2"))
        #expect(try await store.outboxCounts() == OutboxCounts(pending: 4, sets: 2, others: 1, rejected: 0))
    }

    @Test func mergeKeepsTheLocalCursorAndTakesTheServersCopy() async throws {
        let store = try StoreFixture.store()
        try await store.saveCursor(StoreFixture.session("s1", startedAt: 500))
        try await store.saveCursor(StoreFixture.session("s2", index: 4))
        let gone = StoreFixture.set("old-a", session: "s1")
        let replaced = StoreFixture.set("old-b", session: "s2")
        try await store.saveSet(gone)
        try await store.saveSet(replaced)
        let summary = try StoreFixture.summary("s2")
        try await store.applyMerge(from: "s1", into: summary)

        #expect(try await store.session(id: "s1") == nil)
        #expect(try await store.set(id: gone.id) == nil)
        let kept = try #require(try await store.session(id: "s2"))
        #expect(kept.cursor.index == 4)
        #expect(kept.cursor.weightOverride == ["0": 102.5])
        #expect(kept.session.plan == summary.session.plan)
        #expect(kept.session.name == summary.session.name)
        #expect(kept.session.progress == nil)
        #expect(try await store.set(id: replaced.id) == nil)
        #expect(try await store.sets(sessionID: "s2").map(\.id) == summary.sets.sorted { $0.startedAt < $1.startedAt }.map(\.id))
    }

    @Test func mergeIntoASessionNotHereOnlyDropsTheMergedOne() async throws {
        let store = try StoreFixture.store()
        try await store.saveCursor(StoreFixture.session("s1"))
        try await store.applyMerge(from: "s1", into: try StoreFixture.summary("s2"))
        #expect(try await store.session(id: "s1") == nil)
        #expect(try await store.session(id: "s2") == nil)
        #expect(try await store.sets(sessionID: "s2").isEmpty)
    }

    @Test func mergeWaitsForUploads() async throws {
        let store = try StoreFixture.store()
        try await store.saveCursor(StoreFixture.session("s1"))
        try await store.saveSet(StoreFixture.set("a", session: "s2"))
        #expect(try await store.applyMergeIfSettled(from: "s1", intoID: "s2", summary: nil) == false)
        #expect(try await store.session(id: "s1") != nil)
    }

    @Test func mergesSinceRoundTrips() async throws {
        let store = try StoreFixture.store()
        #expect(try await store.mergesSince() == 0)
        try await store.setMergesSince(1_234)
        #expect(try await store.mergesSince() == 1_234)
    }

    @Test func activeAndFinishedSessions() async throws {
        let store = try StoreFixture.store()
        #expect(try await store.activeSession() == nil)
        try await store.saveSession(StoreFixture.session("old-open", startedAt: 100))
        try await store.saveSession(StoreFixture.session("open", startedAt: 300))
        try await store.saveSession(StoreFixture.session("done-1", startedAt: 200, finishedAt: 250))
        try await store.saveSession(StoreFixture.session("done-2", startedAt: 400, finishedAt: 450))
        try await store.saveSession(StoreFixture.session("done-3", startedAt: 50, finishedAt: 60))
        #expect(try await store.activeSession()?.id == "open")
        #expect(try await store.localFinished(limit: 2).map(\.id) == ["done-2", "done-1"])
        #expect(try await store.localFinished(limit: 10).count == 3)
        // Finishing moves it out of the active slot.
        try await store.saveSession(StoreFixture.session("open", startedAt: 300, finishedAt: 500))
        #expect(try await store.activeSession()?.id == "old-open")
    }

    @Test func cacheRoundTripsWithItsDate() async throws {
        let store = try StoreFixture.store(now: 1_700_000_000_000)
        #expect(try await store.cached("get:/v1/trends") == nil)
        try await store.putCache("get:/v1/trends", data: Data("{\"a\":1}".utf8))
        let c = try #require(try await store.cached("get:/v1/trends"))
        #expect(c.data == Data("{\"a\":1}".utf8))
        #expect(c.savedAt == Date(timeIntervalSince1970: 1_700_000_000))

        let today = try StoreFixture.fixture("today", as: Today.self)
        try await store.cacheToday(today)
        #expect(try await store.cachedToday(date: today.date)?.value == today)
        #expect(try await store.cachedToday(date: "1999-01-01") == nil)
    }

    @Test func cachePrunesTheLeastRecentlyUsedRows() async throws {
        let store = try StoreFixture.store(cacheRows: 3)
        for k in ["a", "b", "c"] { try await store.putCache(k, data: Data(k.utf8)) }
        _ = try await store.cached("a")
        try await store.putCache("d", data: Data("d".utf8))
        #expect(try await store.cached("b") == nil)
        for k in ["a", "c", "d"] { #expect(try await store.cached(k) != nil) }
    }

    @Test func cachePrunesPastTheByteBound() async throws {
        let store = try StoreFixture.store(cacheBytes: 100)
        let forty = Data(repeating: 0x20, count: 40)
        try await store.putCache("a", data: forty)
        try await store.putCache("b", data: forty)
        try await store.putCache("c", data: forty)
        #expect(try await store.cached("a") == nil)
        #expect(try await store.cached("b") != nil)
        #expect(try await store.cached("c") != nil)
    }

    @Test func dataSurvivesAConnectionThatNeverClosed() async throws {
        let url = StoreFixture.tempURL()
        // The app dies with this connection open: nothing closes it.
        let first = try StoreFixture.store(url: url)
        try await first.saveSession(StoreFixture.session("s1"))
        try await first.saveSet(StoreFixture.set("a", session: "s1"))
        try await first.setMergesSince(77)

        let second = try StoreFixture.store(url: url)
        #expect(try await second.session(id: "s1") == StoreFixture.session("s1"))
        #expect(try await second.sets(sessionID: "s1").map(\.id) == ["a"])
        #expect(try await second.outbox().map(\.key) == ["session:s1", "set:a"])
        #expect(try await second.mergesSince() == 77)
        // New entries still queue after the old ones.
        try await second.saveSet(StoreFixture.set("b", session: "s1"))
        #expect(try await second.outbox().map(\.key) == ["session:s1", "set:a", "set:b"])
        let db = try SQLiteDB(url: url)
        #expect(try db.userVersion == LocalStore.migrations.count)
        #expect(try db.query("PRAGMA journal_mode").first?.first == .text("wal"))
    }
}
