import Foundation
import Testing
@testable import BandKit

private func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

/// A made-up live packet: 1 Hz, heart rate at [8], then up to four intervals.
private func live(_ gen: Gen, bpm: UInt8, rr: [UInt16] = [], unix: UInt32 = 1_800_000_000,
                  version: UInt8 = 0x02, count: UInt8? = nil, length: Int = 20) -> Frame {
    var inner = [UInt8](repeating: 0, count: length)
    inner[0] = PacketType.realtime
    inner[1] = version
    for i in 0..<4 { inner[2 + i] = UInt8(unix >> (8 * UInt32(i)) & 0xFF) }
    if length > 9 {
        inner[8] = bpm
        inner[9] = count ?? UInt8(rr.count)
    }
    for (i, v) in rr.enumerated() where 11 + 2 * i < length {
        inner[10 + 2 * i] = UInt8(v & 0xFF)
        inner[11 + 2 * i] = UInt8(v >> 8)
    }
    return try! Frame(gen: gen, raw: Envelope.build(gen, inner))
}

/// The toggle as published from the Whoop app's own traffic
/// (github.com/bWanShiTong/reverse-engineering-whoop-post, "Health Monitor").
@Test func toggleMatchesPublishedBytes() {
    #expect(hex(Realtime.toggle(.four, seq: 5, on: false)) == "aa0800a823050300e44e25be")
    #expect(hex(Realtime.toggle(.four, seq: 6, on: true)) == "aa0800a8230603012bc064cb")
}

@Test func toggleIsFramedForEitherGen() throws {
    for gen in [Gen.four, .five] {
        for on in [false, true] {
            let f = try Frame(gen: gen, raw: Realtime.toggle(gen, seq: 9, on: on))
            #expect(Array(f.inner) == [PacketType.command, 9, Opcode.toggleRealtimeHR, on ? 1 : 0])
        }
    }
}

@Test func onlyThe40IsConfirmed() {
    #expect(Realtime.layoutConfirmed(.four))
    #expect(!Realtime.layoutConfirmed(.five))
}

@Test(arguments: [25, 48, 66, 121, 187, 240])
func parsesHeartRate(bpm: Int) {
    let hr = Realtime.parse(live(.four, bpm: UInt8(bpm)))
    #expect(hr == RealtimeHR(bpm: bpm, rr: nil, at: Date(timeIntervalSince1970: 1_800_000_000)))
}

@Test func parsesIntervals() {
    #expect(Realtime.parse(live(.four, bpm: 70, rr: [857]))?.rr == [857])
    #expect(Realtime.parse(live(.four, bpm: 150, rr: [400, 402, 398, 0x1234]))?.rr == [400, 402, 398, 0x1234])
    // A count of zero ignores whatever sits in the slots.
    #expect(Realtime.parse(live(.four, bpm: 70, rr: [857], count: 0))?.rr == nil)
}

@Test func parsesAfterReassembly() {
    var r = Reassembler(gen: .four)
    let raw = live(.four, bpm: 88, rr: [682]).raw
    var frames: [Frame] = []
    for chunk in stride(from: 0, to: raw.count, by: 7).map({ raw[$0..<min($0 + 7, raw.count)] }) {
        frames += r.feed(Data(chunk))
    }
    #expect(frames.compactMap(Realtime.parse).map(\.bpm) == [88])
}

@Test func rejectsWhatItDoesntKnow() {
    #expect(Realtime.parse(live(.four, bpm: 0)) == nil) // no reading
    #expect(Realtime.parse(live(.four, bpm: 24)) == nil)
    #expect(Realtime.parse(live(.four, bpm: 241)) == nil)
    #expect(Realtime.parse(live(.four, bpm: 70, version: 0x03)) == nil)
    #expect(Realtime.parse(live(.four, bpm: 70, count: 5)) == nil)
    #expect(Realtime.parse(live(.four, bpm: 70, rr: [857], count: 2)) == nil) // counted but empty
    #expect(Realtime.parse(live(.four, bpm: 70, length: 16)) == nil)
}

@Test func rejectsOtherPackets() throws {
    // A history record with a heart rate where a live packet keeps it.
    var inner = [UInt8](repeating: 0, count: 96)
    inner[0] = PacketType.historical
    inner[1] = 0x02
    inner[8] = 70
    let history = try Frame(gen: .four, raw: Envelope.build(.four, inner))
    #expect(Realtime.parse(history) == nil)
    let cmd = try Frame(gen: .four, raw: Realtime.toggle(.four, seq: 1, on: true))
    #expect(Realtime.parse(cmd) == nil)
    #expect(Realtime.parse(Frame(raw: Data(), inner: Data())) == nil)
    // Every other packet type, with a live packet's body.
    let body = Array(live(.four, bpm: 70, rr: [857]).inner)
    for t in UInt8.min...UInt8.max where t != PacketType.realtime {
        let f = try Frame(gen: .four, raw: Envelope.build(.four, [t] + body.dropFirst()))
        #expect(Realtime.parse(f) == nil)
    }
}

/// Live packets mid-drain ride along in the batch and don't move its ack.
@Test func liveDuringDrainLeavesSyncAlone() {
    var s = SyncSession(gen: .four)
    _ = s.start(now: Date(timeIntervalSince1970: 1_800_000_000))
    var hist = [UInt8](repeating: 0, count: 96)
    hist[0] = PacketType.historical
    hist[1] = 24
    let record = try! Frame(gen: .four, raw: Envelope.build(.four, hist))
    var end = [UInt8](repeating: 0, count: 24)
    end[0] = PacketType.metadata
    end[2] = 2
    for i in 0..<8 { end[13 + i] = UInt8(i + 1) }
    let marker = try! Frame(gen: .four, raw: Envelope.build(.four, end))
    let pulse = live(.four, bpm: 72)

    #expect(s.receive(record) == .none)
    #expect(s.receive(pulse) == .none)
    guard case let .batch(frames, ack) = s.receive(marker) else {
        Issue.record("no batch")
        return
    }
    #expect(frames == [record.raw, pulse.raw, marker.raw])
    #expect(ack == Command.ack(.four, seq: 6, token: Data([1, 2, 3, 4, 5, 6, 7, 8])))
}
