import BandKit
import Foundation

/// A saved batch's name: `<savedAtMillis>-<uuid>.batch`. Names sort oldest
/// first by the time in them.
public struct BatchID: Hashable, Sendable, Comparable, CustomStringConvertible {
    public let name: String
    /// Milliseconds since 1970 when it was saved.
    public let savedAtMillis: Int64

    public init?(name: String) {
        guard name.hasSuffix(".batch"), let dash = name.firstIndex(of: "-"),
              let ms = Int64(name[..<dash]) else { return nil }
        self.name = name
        savedAtMillis = ms
    }

    init(savedAt: Date) {
        savedAtMillis = millis(savedAt)
        name = "\(savedAtMillis)-\(UUID().uuidString).batch"
    }

    public var savedAt: Date { Date(timeIntervalSince1970: Double(savedAtMillis) / 1000) }
    public var description: String { name }

    public static func < (a: BatchID, b: BatchID) -> Bool {
        (a.savedAtMillis, a.name) < (b.savedAtMillis, b.name)
    }
}

/// One batch as read back from the store.
public struct Batch: Sendable, Equatable {
    public let id: BatchID
    public let gen: Gen
    public let device: String
    public let frames: [Data]

    public init(id: BatchID, gen: Gen, device: String, frames: [Data]) {
        self.id = id
        self.gen = gen
        self.device = device
        self.frames = frames
    }
}

/// The file format: "DQB1", the gen byte, u16 LE device length and the
/// device id in UTF-8, then each frame as u32 LE length and its bytes.
enum BatchFile {
    static let magic = Array("DQB1".utf8)

    static func encode(gen: Gen, device: String, frames: [Data]) -> Data {
        let dev = Array(device.utf8.prefix(Int(UInt16.max)))
        var out = magic + [UInt8(gen.rawValue)]
        out += le(UInt32(dev.count), 2) + dev
        for f in frames { out += le(UInt32(f.count), 4) + f }
        return Data(out)
    }

    /// Nil for anything truncated or malformed. A file always holds at least
    /// one frame: `FrameStore` never saves an empty batch.
    static func decode(_ d: Data) -> (gen: Gen, device: String, frames: [Data])? {
        let b = [UInt8](d)
        guard b.count >= 7, Array(b[0..<4]) == magic, let gen = Gen(rawValue: Int(b[4])) else { return nil }
        let n = Int(b[5]) | Int(b[6]) << 8
        guard b.count >= 7 + n, let device = String(bytes: b[7..<7 + n], encoding: .utf8) else { return nil }
        var i = 7 + n
        var frames: [Data] = []
        while i < b.count {
            guard b.count - i >= 4 else { return nil }
            let len = Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
            i += 4
            guard b.count - i >= len else { return nil }
            frames.append(Data(b[i..<i + len]))
            i += len
        }
        return frames.isEmpty ? nil : (gen, device, frames)
    }

    private static func le(_ v: UInt32, _ bytes: Int) -> [UInt8] {
        (0..<bytes).map { UInt8(v >> (8 * $0) & 0xFF) }
    }
}

func millis(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }
