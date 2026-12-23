import Foundation
import Testing
@testable import BandKit
@testable import BandSync

func tempStore() -> FrameStore {
    FrameStore(root: FileManager.default.temporaryDirectory.appending(path: "bandsync-\(UUID().uuidString)"))
}

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@Test func saveAndReadBack() throws {
    let s = tempStore()
    let frames = [Data([0xAA, 1, 2]), Data(), Data(repeating: 0xAA, count: 300)]
    let id = try #require(try s.save(gen: .five, device: "band-é", frames: frames, now: t0))
    #expect(id.name.hasPrefix("1800000000000-") && id.name.hasSuffix(".batch"))
    #expect(id.savedAt == t0)
    #expect(s.pending() == [id])
    let b = try s.read(id)
    #expect(b.gen == .five && b.device == "band-é" && b.frames == frames)
    #expect(try s.save(gen: .four, device: "d", frames: [], now: t0) == nil)
    #expect(s.counts() == .init(pending: 1, sent: 0))
    #expect(try FileManager.default.contentsOfDirectory(atPath: s.tmp.path).isEmpty)
}

@Test func fileFormat() throws {
    let s = tempStore()
    let id = try #require(try s.save(gen: .four, device: "ab", frames: [Data([9, 8])], now: t0))
    let d = try Data(contentsOf: s.pendingDir.appending(path: id.name))
    #expect([UInt8](d) == Array("DQB1".utf8) + [4, 2, 0, 0x61, 0x62, 2, 0, 0, 0, 9, 8])
}

@Test func pendingOldestFirst() throws {
    let s = tempStore()
    let late = try s.save(gen: .four, device: "d", frames: [Data([1])], now: t0.addingTimeInterval(10))!
    let early = try s.save(gen: .four, device: "d", frames: [Data([2])], now: t0)
    #expect(s.pending() == [early, late])
}

@Test func uploadedThenPruned() throws {
    let s = tempStore()
    let a = try s.save(gen: .four, device: "d", frames: [Data([1])], now: t0)!
    let b = try s.save(gen: .four, device: "d", frames: [Data([2])], now: t0)!
    try s.markUploaded(a, at: t0)
    #expect(s.pending() == [b])
    #expect(s.counts() == .init(pending: 1, sent: 1))
    #expect(try FileManager.default.contentsOfDirectory(atPath: s.sentDir.path) == ["1800000000000_\(a.name)"])
    #expect(s.prune(now: t0.addingTimeInterval(6 * 86400)) == 0)
    #expect(s.prune(now: t0.addingTimeInterval(8 * 86400)) == 1)
    #expect(s.counts() == .init(pending: 1, sent: 0)) // pending is never pruned
}

@Test func corruptIsSkippedNotDeleted() throws {
    let s = tempStore()
    let good = try s.save(gen: .four, device: "d", frames: [Data([1, 2, 3])], now: t0)!
    let cut = try s.save(gen: .four, device: "d", frames: [Data([4, 5, 6])], now: t0.addingTimeInterval(1))!
    let url = s.pendingDir.appending(path: cut.name)
    try Data(try Data(contentsOf: url).dropLast()).write(to: url)
    let junk = "1800000002000-x.batch"
    try Data("<html>".utf8).write(to: s.pendingDir.appending(path: junk))
    try Data([1, 2]).write(to: s.tmp.appending(path: "1800000003000-y.batch")) // a crash mid-write

    #expect(throws: StoreError.corrupt(cut)) { try s.read(cut) }
    let (batches, corrupt) = s.loadPending()
    #expect(batches.map(\.id) == [good])
    #expect(corrupt == [cut, BatchID(name: junk)!])
    #expect(s.counts().pending == 3)
}

@Test func decodeRejects() {
    let ok = BatchFile.encode(gen: .four, device: "d", frames: [Data([1])])
    #expect(BatchFile.decode(ok) != nil)
    #expect(BatchFile.decode(Data()) == nil)
    #expect(BatchFile.decode(ok.prefix(8)) == nil) // header only
    var gen = ok
    gen[4] = 9
    #expect(BatchFile.decode(gen) == nil)
    #expect(BatchID(name: "notes.txt") == nil)
    #expect(BatchID(name: "abc-x.batch") == nil)
}
