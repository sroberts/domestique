import Foundation

/// One second of live heart rate from the band (docs/band.md, Live heart rate).
public struct RealtimeHR: Sendable, Equatable {
    public var bpm: Int
    /// Beat-to-beat intervals that ended in this second, or nil for none.
    /// Read as ms, as in the history record; the live packet's unit isn't
    /// published, so don't build on these yet.
    public var rr: [Int]?
    /// The band's own timestamp, whole seconds. Wrong until the clock is set.
    public var at: Date

    public init(bpm: Int, rr: [Int]?, at: Date) {
        self.bpm = bpm
        self.rr = rr
        self.at = at
    }
}

/// Live heart rate: the toggle that starts and stops it, and the 1 Hz
/// packet it sends.
///
/// Packet (inner bytes, after the envelope):
/// `[0x28][0x02][u32 Unix seconds][2 bytes][bpm][rr count 0–4][4 × u16 rr]`
/// then two bytes not read. The same shape as the 4.0's history record from
/// the heart rate on.
public enum Realtime {
    /// The live record's version, inner[1]. Anything else isn't read.
    static let version: UInt8 = 0x02
    /// The shortest packet every field fits in.
    static let minLength = 18
    /// The heart rates Domestique keeps (internal/api, band frames). 0 is
    /// the band's "no reading".
    static let plausible = 25...240

    /// Whether the packet layout is confirmed for `gen` from a public
    /// source. The app turns live heart rate on only where it is: the 4.0's
    /// toggle and packets are published byte for byte; nothing is for the
    /// 5.0, whose history records already differ from the 4.0's.
    public static func layoutConfirmed(_ gen: Gen) -> Bool {
        gen == .four
    }

    /// `TOGGLE_REALTIME_HR` with 1 (on) or 0 (off). Write with response.
    public static func toggle(_ gen: Gen, seq: UInt8, on: Bool) -> Data {
        Command.build(gen, seq: seq, opcode: Opcode.toggleRealtimeHR, payload: [on ? 1 : 0])!
    }

    /// The heart rate in a live packet, or nil for any other frame, a
    /// version or length it doesn't know, no reading, or values out of range.
    public static func parse(_ f: Frame) -> RealtimeHR? {
        let b = [UInt8](f.inner)
        guard b.count >= minLength, b[0] == PacketType.realtime, b[1] == version else { return nil }
        let bpm = Int(b[8])
        let n = Int(b[9])
        guard plausible.contains(bpm), n <= 4 else { return nil }
        var rr: [Int] = []
        for i in 0..<n {
            let v = Int(b[10 + 2 * i]) | Int(b[11 + 2 * i]) << 8
            guard v > 0 else { return nil } // counted but empty: not the layout we know
            rr.append(v)
        }
        let unix = UInt32(b[2]) | UInt32(b[3]) << 8 | UInt32(b[4]) << 16 | UInt32(b[5]) << 24
        return RealtimeHR(bpm: bpm, rr: rr.isEmpty ? nil : rr, at: Date(timeIntervalSince1970: TimeInterval(unix)))
    }
}

extension PacketType {
    /// Live heart rate, about once a second while it's on.
    public static let realtime: UInt8 = 0x28
}
