import Foundation
import Testing
@testable import BandKit

/// A header that passes its check and declares `declared` bytes, as junk does by chance.
private func falseHeader(_ gen: Gen, declared: Int) -> Data {
    Envelope.build(gen, [UInt8](repeating: 0, count: declared - 4)).prefix(gen.headerLength)
}

/// Three records whose payloads are full of 0xAA.
private func records(_ gen: Gen) -> [Data] {
    (1...3).map { (c: UInt8) in
        var inner = [UInt8](repeating: 0xAA, count: 96)
        inner[0] = PacketType.historical
        inner[1] = 24
        inner[2] = 0x05
        inner[3...6] = [c, 0, 0, 0]
        return Envelope.build(gen, inner)
    }
}

/// A false header must not swallow the real frames inside the span it claims,
/// whether that span ends inside them (CRC-32 fails) or past what has arrived
/// (it would wait).
@Test(arguments: [40, 200, 3000])
func falseHeaderKeepsFramesBehindIt(declared: Int) {
    for gen in [Gen.four, .five] {
        var stream = Data([0x13]) + falseHeader(gen, declared: declared)
        for r in records(gen) { stream += r }
        for mtu in [1, 7, 20, 244, stream.count] {
            var r = Reassembler(gen: gen)
            var got: [Frame] = []
            var i = 0
            while i < stream.count {
                got += r.feed(stream.subdata(in: i..<min(i + mtu, stream.count)))
                i += mtu
            }
            #expect(got.map { Array($0.inner)[3] } == [1, 2, 3], "gen \(gen) declared \(declared) mtu \(mtu)")
            #expect(r.dropped > 0)
        }
    }
}

/// A real frame behind a false header comes out as soon as it's whole, not
/// once the false header's span has arrived.
@Test func falseHeaderDoesNotStall() {
    for gen in [Gen.four, .five] {
        var r = Reassembler(gen: gen)
        #expect(r.feed(falseHeader(gen, declared: 3000) + records(gen)[0]).count == 1, "gen \(gen)")
    }
}

/// A real frame still arriving isn't given up on: its payload's 0xAA bytes
/// don't start a whole frame.
@Test func waitsForRealFrame() {
    for gen in [Gen.four, .five] {
        let rec = records(gen)[0]
        var r = Reassembler(gen: gen)
        #expect(r.feed(rec.dropLast()).isEmpty)
        #expect(r.feed(rec.suffix(1)).count == 1)
        #expect(r.dropped == 0)
    }
}
