import Foundation
import Testing

@testable import DomestiqueCore

@Suite struct CacheLoaderTests {
    struct Row: Codable, Equatable, Sendable {
        var name: String
    }

    static let path = "/v1/activities?limit=20"

    func loader(_ store: LocalStore) -> CacheLoader {
        CacheLoader(store: store, classify: FakeFailure.classify)
    }

    @Test func freshDataIsSavedForNextTime() async throws {
        let store = try StoreFixture.store()
        let got = await loader(store).load(Self.path) { Row(name: "Lunch ride") }
        #expect(got.data == Row(name: "Lunch ride"))
        #expect(got.stale == nil)
        #expect(got.auth == false)
        #expect(got.error == false)
        #expect(try await store.cachedValue(Row.self, key: "get:\(Self.path)")?.value == Row(name: "Lunch ride"))
    }

    @Test func offlineFallsBackToTheCopyWithItsDate() async throws {
        let store = try StoreFixture.store(now: 1_700_000_000_000)
        _ = await loader(store).load(Self.path) { Row(name: "Lunch ride") }
        let got = await loader(store).load(Self.path) { () async throws -> Row in throw FakeFailure.offline }
        #expect(got.data == Row(name: "Lunch ride"))
        #expect(got.stale == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(got.auth == false)
        #expect(got.error == false)
    }

    @Test func authIsFlaggedWithOrWithoutACopy() async throws {
        let store = try StoreFixture.store()
        let bare = await loader(store).load(Self.path) { () async throws -> Row in throw FakeFailure.auth }
        #expect(bare.data == nil)
        #expect(bare.auth)
        #expect(bare.error)

        _ = await loader(store).load(Self.path) { Row(name: "Lunch ride") }
        let got = await loader(store).load(Self.path) { () async throws -> Row in throw FakeFailure.auth }
        #expect(got.data == Row(name: "Lunch ride"))
        #expect(got.stale != nil)
        #expect(got.auth)
        #expect(got.error == false)
    }

    @Test func noCopyIsAnError() async throws {
        let store = try StoreFixture.store()
        let got = await loader(store).load(Self.path) { () async throws -> Row in throw FakeFailure.server }
        #expect(got.data == nil)
        #expect(got.stale == nil)
        #expect(got.auth == false)
        #expect(got.error)
    }

    @Test func copiesAreKeptPerPath() async throws {
        let store = try StoreFixture.store()
        _ = await loader(store).load("/v1/trends") { Row(name: "trends") }
        let got = await loader(store).load(Self.path) { () async throws -> Row in throw FakeFailure.offline }
        #expect(got.data == nil)
        #expect(got.error)
    }

    @Test func rawJSONIsCachedAsItCame() async throws {
        let store = try StoreFixture.store()
        let bytes = Data(#"{"name":"Lunch ride","extra":[1,2]}"#.utf8)
        let fresh = await loader(store).loadData(Row.self, Self.path) { bytes }
        #expect(fresh.data == Row(name: "Lunch ride"))
        #expect(try await store.cached("get:\(Self.path)")?.data == bytes)

        let offline = await loader(store).loadData(Row.self, Self.path) { throw FakeFailure.offline }
        #expect(offline.data == Row(name: "Lunch ride"))
        #expect(offline.stale != nil)

        // An answer that doesn't decode falls back too, and isn't saved.
        let broken = await loader(store).loadData(Row.self, Self.path) { Data("<html>".utf8) }
        #expect(broken.data == Row(name: "Lunch ride"))
        #expect(try await store.cached("get:\(Self.path)")?.data == bytes)
    }
}
