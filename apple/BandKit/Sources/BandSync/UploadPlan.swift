import BandKit
import Foundation

/// One request body, and the batches it finishes.
public struct UploadRequest: Sendable, Equatable {
    public let body: UploadBody
    /// Mark these uploaded once this body, and every one before it, is
    /// accepted. A batch split across bodies is listed on its last part only.
    public let completes: [BatchID]
}

public enum UploadPlan {
    /// Packs pending batches into bodies under `limit` bytes, by band (gen
    /// and device) in the order they first appear. Whole batches share a
    /// body; one too big for a body of its own is split with
    /// `UploadBody.chunked`.
    public static func make(_ batches: [Batch], limit: Int = 4 << 20) -> [UploadRequest] {
        struct Band: Hashable { let gen: Gen, device: String }
        var order: [Band] = []
        var groups: [Band: [Batch]] = [:]
        for b in batches {
            let k = Band(gen: b.gen, device: b.device)
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(b)
        }
        var out: [UploadRequest] = []
        for k in order {
            var frames: [Data] = []
            var ids: [BatchID] = []
            var size = 0
            func flush() {
                guard !ids.isEmpty else { return }
                out.append(UploadRequest(body: UploadBody(gen: k.gen, device: k.device, frames: frames), completes: ids))
                frames = []
                ids = []
                size = 0
            }
            for b in groups[k]! {
                let cost = b.frames.reduce(0) { $0 + UploadBody.cost($1) }
                if cost > limit {
                    flush()
                    let parts = UploadBody.chunked(gen: k.gen, device: k.device, frames: b.frames, limit: limit)
                    for (i, p) in parts.enumerated() {
                        out.append(UploadRequest(body: p, completes: i == parts.count - 1 ? [b.id] : []))
                    }
                    continue
                }
                if size + cost > limit { flush() }
                frames += b.frames
                ids.append(b.id)
                size += cost
            }
            flush()
        }
        return out
    }
}
