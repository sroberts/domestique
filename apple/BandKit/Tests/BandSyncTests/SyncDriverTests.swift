import Foundation
import Testing
@testable import BandKit
@testable import BandSync

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let token: [UInt8] = [9, 8, 7, 6, 5, 4, 3, 2]

/// A made-up 4.0 history record.
private func record(counter: UInt8, hr: UInt8) -> Data {
    var inner = [UInt8](repeating: 0, count: 96)
    inner[0] = PacketType.historical
    inner[1] = 24
    inner[3] = counter
    inner[17] = hr
    return Envelope.build(.four, inner)
}

/// A history marker: 1 start, 2 HistoryEnd (with its token), 3 HistoryComplete.
private func marker(kind: UInt8, token: [UInt8] = []) -> Data {
    var inner = [UInt8](repeating: 0, count: 24)
    inner[0] = PacketType.metadata
    inner[2] = kind
    for (i, b) in token.enumerated() { inner[13 + i] = b }
    return Envelope.build(.four, inner)
}

private func event() -> Data { Envelope.build(.four, [PacketType.event, 1, 9, 0, 0, 0, 0, 0, 0xAA, 0, 0, 0]) }

private struct Boom: Error {}

/// Begins a drain and writes the whole opening sequence.
private func drained() -> SyncDriver {
    var d = SyncDriver(gen: .four)
    _ = d.begin(now: t0)
    while d.didWrite(error: nil) != nil {}
    return d
}

private func isAck(_ w: Data) throws -> Bool {
    try Frame(gen: .four, raw: w).inner.dropFirst(2).first == Opcode.historicalResult
}

@Test func channelFromCharacteristic() {
    #expect(Channel(gen: .four, characteristicUUID: "61080005-8D6D-82B8-614A-1C8CB0F8DCC6") == .data)
    #expect(Channel(gen: .five, characteristicUUID: Gen.five.eventsUUID) == .events)
    #expect(Channel(gen: .five, characteristicUUID: Gen.five.responseUUID) == .response)
    #expect(Channel(gen: .four, characteristicUUID: Gen.four.commandUUID) == nil)
    #expect(Channel(gen: .four, characteristicUUID: Gen.five.dataUUID) == nil)
}

@Test func oneWriteInFlight() throws {
    var d = SyncDriver(gen: .four)
    var s = SyncSession(gen: .four)
    let opening = s.start(now: t0)
    let first = d.begin(now: t0)
    var writes = [try #require(first)]
    // A batch ends before the opening is written: its ack waits its turn.
    let out = d.receive(marker(kind: 2, token: token), on: .data, now: t0) { _ in }
    #expect(out == .none)
    while let w = d.didWrite(error: nil) { writes.append(w) }
    #expect(Array(writes.prefix(6)) == opening)
    #expect(writes.count == 7)
    #expect(try isAck(writes[6]))
    #expect(Array(try Frame(gen: .four, raw: writes[6]).inner.suffix(8)) == token)
}

@Test func interleavedChannelsReassemble() throws {
    var d = drained()
    let rec = record(counter: 1, hr: 60), ev = event()
    var saved: [[Data]] = []
    for (chunk, ch) in [(rec.prefix(40), Channel.data), (ev.prefix(5), .events),
                        (rec.dropFirst(40), .data), (ev.dropFirst(5), .events)] {
        #expect(d.receive(Data(chunk), on: ch, now: t0) { saved.append($0) } == .none)
    }
    let out = d.receive(marker(kind: 2, token: token), on: .data, now: t0) { saved.append($0) }
    guard case let .write(ack) = out else { Issue.record("got \(out)"); return }
    #expect(try isAck(ack))
    #expect(saved == [[rec, ev, marker(kind: 2, token: token)]])
    #expect(d.savedFrames == 3)
}

@Test func savesBeforeAcking() throws {
    var d = drained()
    var log: [String] = []
    for b in 0..<2 {
        let stream = record(counter: UInt8(b), hr: 60) + marker(kind: 2, token: token)
        let out = d.receive(stream, on: .data, now: t0) { log.append("save \($0.count)") }
        guard case let .write(ack) = out else { Issue.record("got \(out)"); return }
        #expect(try isAck(ack))
        log.append("ack")
        #expect(d.didWrite(error: nil) == nil)
    }
    #expect(log == ["save 2", "ack", "save 2", "ack"])
}

@Test func failedSaveNeverAcks() {
    var d = drained()
    let out = d.receive(record(counter: 1, hr: 60) + marker(kind: 2, token: token), on: .data, now: t0) { _ in throw Boom() }
    guard case .failed = out else { Issue.record("got \(out)"); return }
    #expect(d.phase == .failed && d.failure != nil)
    #expect(d.didWrite(error: nil) == nil)
    #expect(d.receive(marker(kind: 2, token: token), on: .data, now: t0) { _ in } == .none)
}

@Test func failedSaveDropsQueuedAcks() {
    var d = SyncDriver(gen: .four)
    _ = d.begin(now: t0) // the opening is in flight, so acks queue
    var n = 0
    let two = marker(kind: 2, token: token) + record(counter: 1, hr: 60) + marker(kind: 2, token: token)
    let out = d.receive(two, on: .data, now: t0) { _ in n += 1; if n == 2 { throw Boom() } }
    guard case .failed = out else { Issue.record("got \(out)"); return }
    #expect(d.didWrite(error: nil) == nil)
}

@Test func writeErrorFails() {
    var d = SyncDriver(gen: .four)
    _ = d.begin(now: t0)
    #expect(d.didWrite(error: Boom()) == nil)
    #expect(d.phase == .failed)
    #expect(d.begin(now: t0) != nil) // can start over
}

@Test func disconnectMidBatchSavesNothing() throws {
    var d = drained()
    var saves = 0
    _ = d.receive(record(counter: 1, hr: 60) + record(counter: 2, hr: 61), on: .data, now: t0) { _ in saves += 1 }
    _ = d.receive(marker(kind: 2, token: token).prefix(10), on: .data, now: t0) { _ in saves += 1 }
    d.disconnected()
    #expect(d.phase == .idle && saves == 0)
    #expect(d.isStalled(now: t0.addingTimeInterval(100)) == false)
    // Next connection: the half marker is gone, and the resent batch is whole.
    _ = d.begin(now: t0)
    while d.didWrite(error: nil) != nil {}
    var saved: [[Data]] = []
    _ = d.receive(record(counter: 1, hr: 60) + marker(kind: 2, token: token), on: .data, now: t0) { saved.append($0) }
    #expect(saved.map(\.count) == [2])
}

@Test func completes() {
    var d = drained()
    var saved: [[Data]] = []
    _ = d.receive(marker(kind: 1) + record(counter: 1, hr: 60), on: .data, now: t0) { saved.append($0) }
    let later = t0.addingTimeInterval(12)
    #expect(d.receive(marker(kind: 3), on: .events, now: later) { saved.append($0) } == .done(write: nil))
    #expect(d.phase == .idle && d.lastSync == later)
    #expect(saved.map(\.count) == [3])
    #expect(d.receive(record(counter: 2, hr: 61), on: .data, now: later) { saved.append($0) } == .none)
}

@Test func completeRightAfterABatchStillAcks() throws {
    var d = drained()
    let out = d.receive(marker(kind: 2, token: token) + marker(kind: 3), on: .data, now: t0) { _ in }
    guard case let .done(write?) = out else { Issue.record("got \(out)"); return }
    #expect(try isAck(write))
}

@Test func stalls() {
    var d = SyncDriver(gen: .four)
    #expect(!d.isStalled(now: t0.addingTimeInterval(100)))
    _ = d.begin(now: t0)
    #expect(!d.isStalled(now: t0.addingTimeInterval(30)))
    #expect(d.isStalled(now: t0.addingTimeInterval(31)))
    _ = d.receive(record(counter: 1, hr: 60), on: .data, now: t0.addingTimeInterval(20)) { _ in }
    #expect(!d.isStalled(now: t0.addingTimeInterval(40)))
    #expect(d.isStalled(now: t0.addingTimeInterval(51)))
    #expect(d.lastFrameAt == t0.addingTimeInterval(20))
}

@Test func beginWhileDrainingIgnored() {
    var d = SyncDriver(gen: .four)
    #expect(d.begin(now: t0) != nil)
    #expect(d.begin(now: t0) == nil)
    #expect(d.phase == .draining)
}

@Test func ignoresNotificationsWhenIdle() {
    var d = SyncDriver(gen: .four)
    var saves = 0
    #expect(d.receive(record(counter: 1, hr: 60) + marker(kind: 2, token: token), on: .data, now: t0) { _ in saves += 1 } == .none)
    #expect(saves == 0)
}
