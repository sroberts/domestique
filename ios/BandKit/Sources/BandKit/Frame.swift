import Foundation

/// The band's generation, which decides the frame envelope (docs/band.md).
public enum Gen: Int, Sendable, Codable {
    /// WHOOP 4.0: 4-byte header, CRC-8 over the length.
    case four = 4
    /// WHOOP 5.0 and MG: 8-byte header, CRC-16/MODBUS over the first six bytes.
    case five = 5

    public var headerLength: Int { self == .five ? 8 : 4 }
}

/// One checked frame. `raw` is the whole envelope, as uploaded; `inner` is
/// the padded payload: [packet type][seq or record version][opcode, event or record type][body].
public struct Frame: Sendable, Equatable {
    public let raw: Data
    public let inner: Data

    public var type: UInt8 { inner.first ?? 0 }
}

public enum FrameError: Error, Equatable {
    case short, header, checksum
}

enum Envelope {
    static let sof: UInt8 = 0xAA
    /// The largest record (live R10) is about 2 KB.
    static let maxFrame = 4096

    static func build(_ gen: Gen, _ inner: [UInt8]) -> Data {
        var padded = inner
        while padded.count % 4 != 0 { padded.append(0) }
        let declared = UInt16(padded.count + 4)
        var out: [UInt8]
        switch gen {
        case .five:
            out = [sof, 0x01, UInt8(declared & 0xFF), UInt8(declared >> 8), 0x00, 0x01]
            out.appendLE(CRC.crc16Modbus(out))
        case .four:
            let len: [UInt8] = [UInt8(declared & 0xFF), UInt8(declared >> 8)]
            out = [sof] + len + [CRC.crc8(len)]
        }
        out += padded
        out.appendLE(CRC.crc32(padded))
        return Data(out)
    }

    /// Reads and checks the header: the padded payload's length plus its CRC-32.
    static func declaredLength(_ gen: Gen, _ b: ArraySlice<UInt8>) throws(FrameError) -> Int {
        let s = b.startIndex
        guard b.count >= gen.headerLength else { throw .short }
        guard b[s] == sof else { throw .header }
        let n: Int
        switch gen {
        case .five:
            guard b[s + 1] == 0x01 else { throw .header }
            guard UInt16(b[s + 6]) | UInt16(b[s + 7]) << 8 == CRC.crc16Modbus(Array(b[s..<s + 6])) else { throw .checksum }
            n = Int(b[s + 2]) | Int(b[s + 3]) << 8
        case .four:
            guard b[s + 3] == CRC.crc8(Array(b[s + 1..<s + 3])) else { throw .checksum }
            n = Int(b[s + 1]) | Int(b[s + 2]) << 8
        }
        guard n >= 4, gen.headerLength + n <= maxFrame else { throw .header }
        return n
    }

    static func parse(_ gen: Gen, _ b: ArraySlice<UInt8>) throws(FrameError) -> Frame {
        guard b.count >= gen.headerLength + 4 else { throw .short }
        let n = try declaredLength(gen, b)
        let total = gen.headerLength + n
        guard b.count >= total else { throw .short }
        let s = b.startIndex
        let inner = Array(b[s + gen.headerLength..<s + total - 4])
        let t = s + total - 4
        let stored = UInt32(b[t]) | UInt32(b[t + 1]) << 8 | UInt32(b[t + 2]) << 16 | UInt32(b[t + 3]) << 24
        guard stored == CRC.crc32(inner) else { throw .checksum }
        return Frame(raw: Data(b[s..<s + total]), inner: Data(inner))
    }
}

extension Frame {
    /// Checks one complete frame. Bytes past its declared length are ignored.
    public init(gen: Gen, raw: Data) throws(FrameError) {
        self = try Envelope.parse(gen, ArraySlice(Array(raw)))
    }
}

/// Turns Bluetooth notifications back into frames. It splits by declared
/// length, never by spotting 0xAA: sensor payloads are full of 0xAA and
/// notification boundaries land on them.
///
/// Junk can pass a header's check by chance (the 4.0's CRC-8 lets 1 in 256
/// through), so a header whose frame fails its CRC-32 is skipped byte by
/// byte, not by its declared length: real frames may sit inside the span it
/// claims. Nor does it wait on a header whose frame is still short while a
/// whole, checked frame starts after it.
public struct Reassembler: Sendable {
    public let gen: Gen
    private var buf: [UInt8] = []
    /// Bytes skipped while finding the next frame, frames that failed their checksum included.
    public private(set) var dropped = 0

    public init(gen: Gen) { self.gen = gen }

    public mutating func feed(_ chunk: Data) -> [Frame] {
        buf += chunk
        var out: [Frame] = []
        var i = 0
        while buf.count - i >= gen.headerLength + 4 {
            do {
                let f = try Envelope.parse(gen, buf[i...])
                out.append(f)
                i += f.raw.count
                while i < buf.count, buf[i] == 0 { i += 1 } // inter-record padding
                continue
            } catch .short {
                if !frameAhead(of: i) { break } // the rest is on its way
            } catch {}
            // Skip to the next start-of-frame.
            let next = buf[(i + 1)...].firstIndex(of: Envelope.sof) ?? buf.count
            dropped += next - i
            i = next
        }
        buf.removeFirst(i)
        if buf.count > 2 * Envelope.maxFrame { // never grow without bound
            dropped += buf.count
            buf.removeAll()
        }
        return out
    }

    /// Whether a whole frame that passes its checks starts after `i`.
    private func frameAhead(of i: Int) -> Bool {
        var j = i + 1
        while let k = buf[j...].firstIndex(of: Envelope.sof) {
            if (try? Envelope.parse(gen, buf[k...])) != nil { return true }
            j = k + 1
        }
        return false
    }
}

enum CRC {
    /// CRC-8, polynomial 0x07, initial value 0, unreflected.
    static func crc8(_ b: [UInt8]) -> UInt8 {
        var c: UInt8 = 0
        for x in b {
            c ^= x
            for _ in 0..<8 { c = c & 0x80 != 0 ? (c << 1) ^ 0x07 : c << 1 }
        }
        return c
    }

    static func crc16Modbus(_ b: [UInt8]) -> UInt16 {
        var c: UInt16 = 0xFFFF
        for x in b {
            c ^= UInt16(x)
            for _ in 0..<8 { c = c & 1 != 0 ? (c >> 1) ^ 0xA001 : c >> 1 }
        }
        return c
    }

    private static let table32: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? (c >> 1) ^ 0xEDB8_8320 : c >> 1 }
        return c
    }

    /// CRC-32 as zlib computes it.
    static func crc32(_ b: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for x in b { c = table32[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}

extension [UInt8] {
    mutating func appendLE(_ v: UInt16) { append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8)]) }
    mutating func appendLE(_ v: UInt32) {
        append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)])
    }
}
