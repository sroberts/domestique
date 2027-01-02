import Foundation
import Testing
@testable import BandKit
@testable import BandSync

private func batch(_ ms: Int64, gen: Gen = .four, device: String = "d", frames: Int, size: Int = 30) -> Batch {
    Batch(id: BatchID(name: "\(ms)-x.batch")!, gen: gen, device: device,
          frames: (0..<frames).map { _ in Data(repeating: UInt8(ms & 0xFF), count: size) })
}

@Test func packsWholeBatches() {
    // Each 30-byte frame costs 43, so a 10-frame batch costs 430.
    let bs = [batch(1, frames: 10), batch(2, frames: 10), batch(3, frames: 10)]
    let plan = UploadPlan.make(bs, limit: 900)
    #expect(plan.map(\.completes) == [[bs[0].id, bs[1].id], [bs[2].id]])
    #expect(plan[0].body.frames == bs[0].frames + bs[1].frames)
    #expect(UploadPlan.make([]).isEmpty)
}

@Test func groupsByBand() {
    let bs = [batch(1, frames: 1), batch(2, gen: .five, frames: 1), batch(3, device: "e", frames: 1), batch(4, frames: 1)]
    let plan = UploadPlan.make(bs)
    #expect(plan.map(\.completes) == [[bs[0].id, bs[3].id], [bs[1].id], [bs[2].id]])
    #expect(plan.map(\.body.gen) == [.four, .five, .four])
    #expect(plan.map(\.body.device) == ["d", "d", "e"])
}

@Test func splitsABigBatch() {
    let bs = [batch(1, frames: 2), batch(2, frames: 50), batch(3, frames: 2)]
    let plan = UploadPlan.make(bs, limit: 500)
    // The small one before it goes alone, the big one in parts, marked on its last.
    #expect(plan.count > 3)
    #expect(plan.first?.completes == [bs[0].id])
    #expect(plan.last?.completes == [bs[2].id])
    let parts = plan.dropFirst().dropLast()
    #expect(parts.dropLast().allSatisfy { $0.completes.isEmpty })
    #expect(parts.last?.completes == [bs[1].id])
    #expect(parts.flatMap(\.body.frames) == bs[1].frames)
    for r in plan { #expect(r.body.frames.reduce(0) { $0 + UploadBody.cost($1) } <= 500) }
}
