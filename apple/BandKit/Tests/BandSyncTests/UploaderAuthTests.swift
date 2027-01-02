import Foundation
import Testing
@testable import BandKit
@testable import BandSync

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let tally = Data(#"{"frames":1,"bad":0,"samples":1,"hr":1,"clockless":0,"undecoded":0}"#.utf8)

/// Answers each request with the next status in the script, then 200.
private actor StatusTransport: Transport {
    var script: [Int]
    var requests: [URLRequest] = []

    init(_ script: [Int]) { self.script = script }

    func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(r)
        let code = script.isEmpty ? 200 : script.removeFirst()
        return (tally, HTTPURLResponse(url: r.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }
}

/// The saved server and token, as the Keychain would hand them over.
private final class Config: @unchecked Sendable {
    private let lock = NSLock()
    private var cfg: UploadConfig?

    init(server: String = "https://box.example", token: String) { set(server: server, token: token) }

    func set(server: String = "https://box.example", token: String) {
        lock.withLock { cfg = UploadConfig(server: URL(string: server)!, token: token) }
    }

    var value: UploadConfig? { lock.withLock { cfg } }
}

@Test func authFailures() {
    for code in [401, 301, 302, 307] { #expect(UploadFailure.status(code).isAuth) }
    for code in [400, 403, 404, 500, 503] { #expect(!UploadFailure.status(code).isAuth) }
    for f in [UploadFailure.notConfigured, .network("x"), .badBody, .store("x")] { #expect(!f.isAuth) }
}

@Test(arguments: [401, 302])
func refusedTokenIsNotSentAgain(code: Int) async throws {
    let s = tempStore()
    try s.save(gen: .four, device: "d", frames: [Data([1, 1])], now: t0)
    let t = StatusTransport([code])
    let cfg = Config(token: "opat_old")
    let u = Uploader(store: s, config: { cfg.value }, transport: t, now: { t0 })

    #expect(await u.run().failure == .status(code))
    // The same token again: the same answer, with nothing sent.
    let again = await u.run()
    #expect(again.failure == .status(code) && again.failure?.isAuth == true)
    #expect(await t.requests.count == 1)
    #expect(s.counts() == .init(pending: 1, sent: 0)) // nothing dropped

    // A new token goes out, and what waited goes with it.
    cfg.set(token: "opat_new")
    let r = await u.run()
    #expect(r.failure == nil && r.batches == 1)
    #expect(await t.requests.count == 2)
    #expect(await t.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer opat_new")
    #expect(s.counts() == .init(pending: 0, sent: 1))
}

@Test func otherFailuresAreTriedAgain() async throws {
    let s = tempStore()
    try s.save(gen: .four, device: "d", frames: [Data([1, 1])], now: t0)
    let t = StatusTransport([503])
    let cfg = Config(token: "opat_test")
    let u = Uploader(store: s, config: { cfg.value }, transport: t, now: { t0 })
    #expect(await u.run().failure == .status(503))
    #expect(await u.run().failure == nil)
    #expect(await t.requests.count == 2)
}
