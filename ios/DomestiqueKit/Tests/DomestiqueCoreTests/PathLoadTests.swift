import Testing

@testable import DomestiqueCore

@Suite struct PathLoadTests {
    private func value(_ s: PathLoad<Int>) -> Int? {
        if case .loaded(let v) = s.phase { return v }
        return nil
    }

    @Test func startsFromTheCache() {
        #expect(PathLoad<Int>("/a", cached: nil).isLoading)
        #expect(value(PathLoad("/a", cached: 1)) == 1)
    }

    /// AuthedImage moved to another world's map: the old map must not stay.
    @Test func newPathDropsTheOldImage() {
        var s = PathLoad<Int>("/a", cached: nil)
        s.loaded(1)
        s.show("/b", cached: nil)
        #expect(s.path == "/b")
        #expect(s.isLoading)
    }

    @Test func newPathDropsTheOldFailure() {
        var s = PathLoad<Int>("/a", cached: nil)
        s.failed()
        s.show("/b", cached: 2)
        #expect(value(s) == 2)
    }

    @Test func samePathKeepsWhatItHas() {
        var s = PathLoad<Int>("/a", cached: nil)
        s.failed()
        s.show("/a", cached: nil)
        guard case .failed = s.phase else {
            Issue.record("expected failed, got \(s.phase)")
            return
        }
        s.retry()
        #expect(s.isLoading)
    }
}
