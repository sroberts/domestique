import Foundation

// What the sync line calls the queue (pending.ts). Sessions and sets share
// it, but the athlete counts sets: a session record riding along with its own
// sets isn't another set, nor a change of its own. Anything else waiting (an
// edit to a session with no sets waiting, a delete) is a "change", named
// beside the sets rather than hidden by them.
public enum Pending {
    public struct Waiting: Hashable, Sendable {
        public var sets: Int
        public var others: Int

        public init(sets: Int, others: Int) {
            self.sets = sets
            self.others = others
        }
    }

    /// Count live outbox entries. `sessionOf` gives a waiting set's session id.
    public static func countWaiting(
        _ entries: [(kind: String, id: String)],
        sessionOf: (String) -> String?
    ) -> Waiting {
        var withSets = Set<String>()
        var sets = 0
        for e in entries where e.kind == "set" {
            sets += 1
            if let s = sessionOf(e.id), !s.isEmpty { withSets.insert(s) }
        }
        let others = entries.filter { $0.kind != "set" && !($0.kind == "session" && withSets.contains($0.id)) }.count
        return Waiting(sets: sets, others: others)
    }

    /// "1 set", "2 sets, 1 change", or "" with nothing waiting.
    public static func waitingNoun(_ sets: Int, _ others: Int) -> String {
        let setText = sets == 1 ? "1 set" : "\(sets) sets"
        let otherText = others == 1 ? "1 change" : "\(others) changes"
        if sets > 0 && others > 0 { return "\(setText), \(otherText)" }
        if sets > 0 { return setText }
        if others > 0 { return otherText }
        return ""
    }
}
