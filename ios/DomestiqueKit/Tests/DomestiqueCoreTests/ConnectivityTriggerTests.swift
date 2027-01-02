import Foundation
import Testing

@testable import DomestiqueCore

private actor Seen {
    var values: [Bool] = []
    func add(_ v: Bool) { values.append(v) }
}

@Suite struct ConnectivityTriggerTests {
    /// A quick online-then-offline must leave the engine offline, even when
    /// delivering "online" takes longer than "offline".
    @Test func aFlapArrivesInOrder() async throws {
        let seen = Seen()
        let trigger = ConnectivityTrigger(inOrder: { online in
            if online { try? await Task.sleep(for: .milliseconds(50)) }
            await seen.add(online)
        })
        trigger.onChange(true)
        trigger.onChange(false)
        try await Task.sleep(for: .milliseconds(400))
        let values = await seen.values
        #expect(values.last == false)
        #expect(values == [true, false] || values == [false])
    }
}
