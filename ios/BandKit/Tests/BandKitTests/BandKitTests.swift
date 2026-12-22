import Foundation
import Testing
@testable import BandKit

private func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

private func bytes(_ s: String) -> Data {
    var out = Data()
    var i = s.startIndex
    while i < s.endIndex {
        let j = s.index(i, offsetBy: 2)
        out.append(UInt8(s[i..<j], radix: 16)!)
        i = j
    }
    return out
}

/// A made-up 4.0 history record.
private func record(_ gen: Gen, counter: UInt8, hr: UInt8, fill: UInt8 = 0) -> Data {
    var inner = [UInt8](repeating: fill, count: 96)
    inner[0] = PacketType.historical
    inner[1] = 24
    inner[3] = counter
    inner[17] = hr
    return Envelope.build(gen, inner)
}

private func marker(_ gen: Gen, kind: UInt8, token: [UInt8] = []) -> Data {
    var inner = [UInt8](repeating: 0, count: 24)
    inner[0] = PacketType.metadata
    inner[2] = kind
    for (i, b) in token.enumerated() { inner[13 + i] = b }
    return Envelope.build(gen, inner)
}

@Test func crcCheckValues() {
    let s = Array("123456789".utf8)
    #expect(CRC.crc8(s) == 0xF4)
    #expect(CRC.crc16Modbus(s) == 0x4B37)
    #expect(CRC.crc32(s) == 0xCBF4_3926)
}

/// The 4.0's opening packets as captured from a real band (OpenStrap/research, MIT).
@Test func gen4OpeningMatchesCapture() {
    var s = SyncSession(gen: .four)
    let packets = s.start(now: Date(timeIntervalSince1970: 1_800_000_000))
    #expect(packets.count == 6)
    // Seq 0 is the clock, so the captured packets (seq 0...4) are rebuilt at their own seq.
    let captured = ["aa0800a823002300ada86a2d", "aa0800a823014c00f2b5cdce", "aa0800a823022200824df537",
                    "aa0800a823034301c54dd63d", "aa0800a823041600c7c25288"]
    let ops: [(UInt8, UInt8)] = [(0x23, 0), (0x4C, 0), (0x22, 0), (0x43, 1), (0x16, 0)]
    for (i, (op, p)) in ops.enumerated() {
        #expect(hex(Command.build(.four, seq: UInt8(i), opcode: op, payload: [p])!) == captured[i])
    }
    #expect(packets.last.map { Array($0)[6] } == Opcode.sendHistorical)
}

/// Frames built by Domestique's Go code (internal/band): both sides must agree.
@Test func matchesGo() throws {
    #expect(hex(Command.setClock(.five, seq: 0, date: Date(timeIntervalSince1970: 1_800_000_000)))
        == "aa0110000001e0d123000a00d2496b0000000000fce1c0f4")
    #expect(hex(Command.ack(.four, seq: 7, token: Data([1, 2, 3, 4, 5, 6, 7, 8])))
        == "aa1000572307170101020304050607089a03a0b5")
    let ev = try Frame(gen: .five, raw: bytes("aa0110000001e0d13001090000000000aa00000000fdb170"))
    #expect(ev.type == PacketType.event && ev.inner.count == 12)
}

@Test func parseRejects() {
    let good = record(.four, counter: 1, hr: 60)
    var bad = good
    bad[30] ^= 0xFF
    #expect(throws: FrameError.checksum) { try Frame(gen: .four, raw: bad) }
    #expect(throws: FrameError.short) { try Frame(gen: .four, raw: good.dropLast()) }
    #expect(throws: FrameError.header) { try Frame(gen: .four, raw: Data([0x00]) + good) }
    #expect(throws: (any Error).self) { try Frame(gen: .five, raw: good) }
}

@Test(arguments: [1, 7, 20, 185, 10_000])
func reassemblesAcrossNotifications(mtu: Int) {
    for gen in [Gen.four, .five] {
        var stream = Data([0x13, 0xAA, 0x77]) // joined mid-record
        stream += record(gen, counter: 1, hr: 0xAA, fill: 0xAA) // 0xAA everywhere
        stream += Data([0, 0, 0])
        stream += record(gen, counter: 2, hr: 61)
        var corrupt = record(gen, counter: 3, hr: 62)
        corrupt[corrupt.count - 1] ^= 0xFF
        stream += corrupt

        var r = Reassembler(gen: gen)
        var got: [Frame] = []
        var i = 0
        while i < stream.count {
            got += r.feed(stream.subdata(in: i..<min(i + mtu, stream.count)))
            i += mtu
        }
        #expect(got.map { Array($0.inner)[3] } == [1, 2], "gen \(gen) mtu \(mtu)")
        #expect(r.dropped > 0)
    }
}

@Test func syncSavesBeforeAcking() throws {
    var s = SyncSession(gen: .four)
    _ = s.start(now: Date())
    var r = Reassembler(gen: .four)
    let token: [UInt8] = [9, 8, 7, 6, 5, 4, 3, 2]
    let stream = marker(.four, kind: 1) + record(.four, counter: 1, hr: 60) + record(.four, counter: 2, hr: 61)
        + marker(.four, kind: 2, token: token) + record(.four, counter: 3, hr: 62) + marker(.four, kind: 3)

    var steps: [SyncStep] = []
    for f in r.feed(stream) {
        let step = s.receive(f)
        if step != .none { steps.append(step) }
    }
    #expect(steps.count == 2)
    guard case let .batch(frames, ack) = steps[0], case let .complete(rest) = steps[1] else {
        Issue.record("steps \(steps)")
        return
    }
    #expect(frames.count == 4) // start marker, two records, end marker
    let a = try Frame(gen: .four, raw: ack)
    #expect(Array(a.inner) == [PacketType.command, 6, Opcode.historicalResult, 1] + token)
    #expect(rest.count == 2)
    #expect(s.batches == 1 && s.isComplete)
    #expect(s.receive(try Frame(gen: .four, raw: record(.four, counter: 4, hr: 63))) == .none)
}

@Test func pendingAfterDisconnect() throws {
    var s = SyncSession(gen: .five)
    #expect(s.start(now: Date()).count == 4)
    _ = s.receive(try Frame(gen: .five, raw: record(.five, counter: 1, hr: 60)))
    #expect(s.drainPending().count == 1)
    #expect(s.drainPending().isEmpty)
}

/// The allowlist is exactly these: adding one means changing this test.
@Test func sendsOnlyTheAllowlist() {
    let allowed: Set<UInt8> = [0x01, 0x03, 0x0A, 0x0B, 0x14, 0x16, 0x17, 0x1A, 0x22, 0x23, 0x43, 0x4C, 0x91]
    #expect(Opcode.allowed == allowed)
    for op in UInt8.min...UInt8.max {
        for gen in [Gen.four, .five] {
            #expect((Command.build(gen, seq: 0, opcode: op) != nil) == allowed.contains(op), "opcode \(op)")
        }
    }
}

/// The ones that can wipe, brick, power down or drain the band, by name.
@Test func neverSendsDestructiveCommands() {
    // Flash trim, reboot, power cycle, read-pointer seek, firmware load and
    // process (both kinds), DFU, ship mode on and off, high-frequency sync,
    // forced optical, persistent optical (both kinds).
    for op: UInt8 in [0x19, 0x1D, 0x20, 0x21, 0x24, 0x26, 0x8E, 0x2D, 0x37, 0xCC, 0x60, 0x6C, 0x99, 0x9A] {
        #expect(Command.build(.four, seq: 0, opcode: op) == nil)
    }
}

@Test func uploadBodyShape() throws {
    let body = UploadBody(gen: .four, device: "band-1", frames: [Data([0xAA, 0x01])])
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as! [String: Any]
    #expect(json["gen"] as? Int == 4)
    #expect(json["frames"] as? [String] == ["qgE="])
    let res = try JSONDecoder().decode(UploadResult.self, from: Data(
        #"{"frames":3,"bad":0,"samples":2,"hr":2,"clockless":0,"undecoded":0}"#.utf8))
    #expect(res.samples == 2)
}

@Test func uploadChunks() {
    let frames = (0..<100).map { _ in Data(repeating: 1, count: 100) }
    let chunks = UploadBody.chunked(gen: .four, device: "d", frames: frames, limit: 1000)
    #expect(chunks.count > 1)
    #expect(chunks.flatMap(\.frames).count == 100)
    #expect(UploadBody.chunked(gen: .four, device: "d", frames: []).isEmpty)
}
