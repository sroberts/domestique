import Foundation
import Testing
@testable import BandKit
@testable import BandSync

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let tally = Data(#"{"frames":2,"bad":0,"samples":1,"hr":1,"clockless":0,"undecoded":1}"#.utf8)

/// Answers from a script, one per request; can hold requests until released.
private actor FakeTransport: Transport {
    enum Answer { case ok(Int, Data), fail }
    var script: [Answer]
    var requests: [URLRequest] = []
    var hold = false
    private var gate: CheckedContinuation<Void, Never>?

    init(_ script: [Answer] = []) { self.script = script }

    func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(r)
        if hold { await withCheckedContinuation { gate = $0 } }
        let a = script.isEmpty ? .ok(200, tally) : script.removeFirst()
        guard case let .ok(code, body) = a else { throw URLError(.notConnectedToInternet) }
        return (body, HTTPURLResponse(url: r.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }

    func holding() { hold = true }
    var waiting: Bool { gate != nil }
    func release() {
        hold = false
        gate?.resume()
        gate = nil
    }
}

private func uploader(_ s: FrameStore, _ t: FakeTransport, server: String? = "https://box.example/dq") -> Uploader {
    let cfg = server.map { UploadConfig(server: URL(string: $0)!, token: "opat_test") }
    return Uploader(store: s, config: { cfg }, transport: t, now: { t0 })
}

private func save(_ s: FrameStore, _ n: Int, device: String = "d", at: Date = t0) throws {
    for i in 0..<n {
        try s.save(gen: .four, device: device, frames: [Data([UInt8(i), 1])], now: at.addingTimeInterval(Double(i)))
    }
}

@Test func endpointJoins() {
    for s in ["https://h.example", "https://h.example/"] {
        #expect(UploadConfig(server: URL(string: s)!, token: "").endpoint.absoluteString == "https://h.example/v1/band/frames")
    }
    for s in ["https://h.example/dq", "https://h.example/dq/"] {
        #expect(UploadConfig(server: URL(string: s)!, token: "").endpoint.absoluteString == "https://h.example/dq/v1/band/frames")
    }
}

@Test func uploadsAndMarks() async throws {
    let s = tempStore()
    try save(s, 2)
    let t = FakeTransport()
    let r = await uploader(s, t).run()
    #expect(r.failure == nil && r.batches == 2 && r.bodies == 1)
    #expect(r.result == UploadResult(frames: 2, samples: 1, hr: 1, undecoded: 1))
    #expect(s.counts() == .init(pending: 0, sent: 2))

    let req = try #require(await t.requests.first)
    #expect(req.httpMethod == "POST")
    #expect(req.url?.absoluteString == "https://box.example/dq/v1/band/frames")
    #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer opat_test")
    #expect(req.value(forHTTPHeaderField: "Content-Type") == "application/json")
    let body = try JSONDecoder().decode(UploadBody.self, from: try #require(req.httpBody))
    #expect(body == UploadBody(gen: .four, device: "d", frames: [Data([0, 1]), Data([1, 1])]))

    // Nothing left: nothing sent.
    #expect(await uploader(s, t).run().bodies == 0)
    #expect(await t.requests.count == 1)
}

@Test func sumsTallies() async throws {
    let s = tempStore()
    try save(s, 1, device: "a")
    try save(s, 1, device: "b")
    let r = await uploader(s, FakeTransport()).run()
    #expect(r.bodies == 2 && r.batches == 2)
    #expect(r.result.frames == 4 && r.result.undecoded == 2)
}

@Test func noConfigSendsNothing() async throws {
    let s = tempStore()
    try save(s, 1)
    let t = FakeTransport()
    let r = await uploader(s, t, server: nil).run()
    #expect(r.failure == .notConfigured && r.batches == 0)
    #expect(await t.requests.isEmpty)
    #expect(s.counts().pending == 1)
}

@Test(arguments: [
    (FakeTransport.Answer.ok(401, Data()), UploadFailure.status(401)),
    (.ok(500, tally), .status(500)),
    (.ok(200, Data("<html>Sign in</html>".utf8)), .badBody), // Outpost's sign-in page
    (.fail, .network(URLError(.notConnectedToInternet).localizedDescription)),
])
private func keepsBatchesOnFailure(answer: FakeTransport.Answer, want: UploadFailure) async throws {
    let s = tempStore()
    try save(s, 1, device: "a")
    try save(s, 1, device: "b")
    let t = FakeTransport([answer])
    let r = await uploader(s, t).run()
    #expect(r.failure == want)
    #expect(r.batches == 0 && r.bodies == 0)
    #expect(await t.requests.count == 1) // stops at the first failure
    #expect(s.counts().pending == 2)
}

@Test func stopsAfterFirstFailure() async throws {
    let s = tempStore()
    try save(s, 1, device: "a")
    try save(s, 1, device: "b", at: t0.addingTimeInterval(5))
    try save(s, 1, device: "c", at: t0.addingTimeInterval(9))
    let t = FakeTransport([.ok(200, tally), .ok(502, Data())])
    let r = await uploader(s, t).run()
    #expect(r.batches == 1 && r.failure == .status(502))
    #expect(await t.requests.count == 2)
    #expect(s.counts() == .init(pending: 2, sent: 1))
}

@Test func splitBatchMarkedOnlyWhenAllPartsLand() async throws {
    let s = tempStore()
    let frames = (0..<3).map { _ in Data(repeating: 7, count: 2 << 20) } // 8 MB encoded: three bodies
    try s.save(gen: .four, device: "d", frames: frames, now: t0)
    let t = FakeTransport([.ok(200, tally), .ok(503, Data())])
    let r = await uploader(s, t).run()
    #expect(r.bodies == 1 && r.batches == 0 && r.failure == .status(503))
    #expect(s.counts().pending == 1)
    let again = await uploader(s, FakeTransport()).run()
    #expect(again.bodies == 3 && again.batches == 1)
}

@Test func reportsCorruptAndPrunes() async throws {
    let s = tempStore()
    try save(s, 1)
    try Data("junk".utf8).write(to: s.pendingDir.appending(path: "1700000000000-z.batch"))
    let old = try s.save(gen: .four, device: "d", frames: [Data([9])], now: t0)!
    try s.markUploaded(old, at: t0.addingTimeInterval(-8 * 86400))
    let r = await uploader(s, FakeTransport()).run()
    #expect(r.corrupt.map(\.name) == ["1700000000000-z.batch"])
    #expect(r.batches == 1 && r.pruned == 1)
    #expect(s.counts() == .init(pending: 1, sent: 1))
}

@Test func overlappingRunsShareOneFollowUp() async throws {
    let s = tempStore()
    try save(s, 1)
    let t = FakeTransport()
    await t.holding()
    let u = uploader(s, t)
    let first = Task { await u.run() }
    while await !t.waiting { await Task.yield() }

    // Saved mid-run, then two more calls: they share one follow-up run.
    try save(s, 1, device: "e")
    let second = Task { await u.run() }
    let third = Task { await u.run() }
    for _ in 0..<50 { await Task.yield() }
    await t.release()

    let a = await first.value, b = await second.value, c = await third.value
    #expect(a.batches == 1)
    #expect(b == c && b.batches == 1)
    #expect(await t.requests.count == 2) // each body once
    #expect(s.counts() == .init(pending: 0, sent: 2))
}
