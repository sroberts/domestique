import Foundation
import Testing

@testable import DomestiqueCore

/// The check-in's autosave: CheckInModel.save cancels any pending autosave,
/// and the autosave itself calls save.
@MainActor @Suite struct DebouncerTests {
    @Test func actionThatCancelsDoesNotCancelItself() async {
        let d = Debouncer(delay: .milliseconds(10))
        let cancelled = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            d.schedule {
                d.cancel()
                c.resume(returning: Task.isCancelled)
            }
        }
        #expect(!cancelled)
    }

    @Test func onlyTheLastOfARunRuns() async throws {
        let d = Debouncer(delay: .milliseconds(20))
        var ran: [Int] = []
        for i in 1...3 { d.schedule { ran.append(i) } }
        try await Task.sleep(for: .milliseconds(200))
        #expect(ran == [3])
    }

    @Test func cancelDropsAWaitingCall() async throws {
        let d = Debouncer(delay: .milliseconds(20))
        var ran = false
        d.schedule { ran = true }
        d.cancel()
        try await Task.sleep(for: .milliseconds(200))
        #expect(!ran)
    }
}
