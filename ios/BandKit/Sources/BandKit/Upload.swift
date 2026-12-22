import Foundation

/// The body of `POST /v1/band/frames` (docs/band.md). JSONEncoder writes
/// `Data` as base64, as the server expects.
public struct UploadBody: Codable, Sendable, Equatable {
    public var gen: Gen
    public var device: String
    public var frames: [Data]

    public init(gen: Gen, device: String, frames: [Data]) {
        self.gen = gen
        self.device = device
        self.frames = frames
    }

    /// Splits frames into bodies that stay under `limit` bytes once
    /// encoded (the server takes 16 MB; base64 adds a third).
    public static func chunked(gen: Gen, device: String, frames: [Data], limit: Int = 4 << 20) -> [UploadBody] {
        var out: [UploadBody] = []
        var cur: [Data] = []
        var size = 0
        for f in frames {
            let cost = (f.count + 2) / 3 * 4 + 3 // base64, quotes, comma
            if !cur.isEmpty, size + cost > limit {
                out.append(UploadBody(gen: gen, device: device, frames: cur))
                cur = []
                size = 0
            }
            cur.append(f)
            size += cost
        }
        if !cur.isEmpty { out.append(UploadBody(gen: gen, device: device, frames: cur)) }
        return out
    }
}

/// The server's tally for one upload.
public struct UploadResult: Codable, Sendable, Equatable {
    public var frames: Int
    public var bad: Int
    public var samples: Int
    public var hr: Int
    public var clockless: Int
    public var undecoded: Int
}
