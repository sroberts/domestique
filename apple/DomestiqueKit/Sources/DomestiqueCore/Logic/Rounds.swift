import Foundation

// The order of a session's sets, and how a circuit's rounds change once it
// has started (rounds.ts). Kept apart from the live session so the rules can
// be tested without one. Plans are values here, so where the PWA clones a
// plan before changing it, Swift's copy does the same.

/// A run of adjacent exercises sharing a circuit key: plan[start..<end].
public struct Circuit: Hashable, Sendable {
    public var key: String
    public var start: Int
    public var end: Int
    /// Rounds planned; in an AMRAP circuit, rounds so far (one is always next).
    public var rounds: Int
    /// As many rounds as possible: rounds keep coming until it is ended.
    public var amrap: Bool
    /// An AMRAP's time cap in seconds, 0 for none.
    public var cap: Int

    public init(key: String, start: Int, end: Int, rounds: Int, amrap: Bool, cap: Int) {
        self.key = key
        self.start = start
        self.end = end
        self.rounds = rounds
        self.amrap = amrap
        self.cap = cap
    }

    func contains(_ exerciseIndex: Int) -> Bool {
        exerciseIndex >= start && exerciseIndex < end
    }
}

/// One planned set, in the order sets are done.
public struct Slot: Hashable, Sendable, PlannedSet {
    public var index: Int
    public var exerciseIndex: Int
    /// Set number within the exercise; in a circuit, also the round.
    public var setIndex: Int
    public var exercise: Exercise
    public var target: TargetSet
    public var circuit: Circuit?

    public init(index: Int, exerciseIndex: Int, setIndex: Int, exercise: Exercise, target: TargetSet, circuit: Circuit? = nil) {
        self.index = index
        self.exerciseIndex = exerciseIndex
        self.setIndex = setIndex
        self.exercise = exercise
        self.target = target
        self.circuit = circuit
    }
}

/// A changed plan, with the cursor moved to match.
public struct Replanned: Hashable, Sendable {
    public var plan: [Exercise]
    public var cursor: Cursor

    public init(plan: [Exercise], cursor: Cursor) {
        self.plan = plan
        self.cursor = cursor
    }
}

/// The circuit under way and the rounds it has started: what ending it keeps.
public struct EndableCircuit: Hashable, Sendable {
    public var circuit: Circuit
    public var rounds: Int
}

/// A capped AMRAP's clock: the circuit under way (or whose round just
/// ended), when its first set started (nil before then), and when its time
/// is up.
public struct CapClock: Hashable, Sendable {
    public var circuit: Circuit
    public var started: Int64?
    public var deadline: Int64?
}

/// An AMRAP circuit's score: rounds reached, and the time they took.
public struct AmrapScore: Hashable, Sendable {
    public var circuit: Circuit
    public var letter: String
    public var rounds: Int
    public var seconds: Double
}

public enum Rounds {
    /// Most rounds a circuit can have: store.MaxSetsPerLift.
    public static let maxRounds = 20
    /// Most rounds an AMRAP circuit can run to in a session.
    public static let maxAmrapRounds = 100

    /// A circuit's letter by its place in the plan: A, B, C.
    public static func circuitLetter(_ n: Int) -> String {
        let i = ((n % 26) + 26) % 26
        return String(UnicodeScalar(UInt8(65 + i)))
    }

    /// Mirrors store.Circuits on the server.
    public static func circuitsOf(_ plan: [Exercise]) -> [Circuit] {
        var out: [Circuit] = []
        var i = 0
        while i < plan.count {
            guard let key = plan[i].circuit, !key.isEmpty else {
                i += 1
                continue
            }
            var j = i + 1
            while j < plan.count && plan[j].circuit == key { j += 1 }
            let amrap = plan[i].amrap ?? false
            out.append(Circuit(key: key, start: i, end: j, rounds: plan[i].sets.count, amrap: amrap, cap: amrap ? (plan[i].capSeconds ?? 0) : 0))
            i = j
        }
        return out
    }

    /// The planned sets in the order they're done: straight sets exercise by
    /// exercise, circuits round by round (A1 B1 C1, A2 B2 C2).
    public static func slotsOf(_ plan: [Exercise]) -> [Slot] {
        var out: [Slot] = []
        func push(_ exerciseIndex: Int, _ setIndex: Int, _ circuit: Circuit?) {
            let exercise = plan[exerciseIndex]
            guard setIndex < exercise.sets.count else { return }
            out.append(Slot(index: out.count, exerciseIndex: exerciseIndex, setIndex: setIndex, exercise: exercise, target: exercise.sets[setIndex], circuit: circuit))
        }
        let circuits = circuitsOf(plan)
        var i = 0
        while i < plan.count {
            if let c = circuits.first(where: { $0.start == i }) {
                // Rounds from the longest member, so a plan cut short on an
                // easy day (or an older plan) still covers every set.
                let rounds = plan[c.start..<c.end].map(\.sets.count).max() ?? 0
                for r in 0..<rounds {
                    for e in c.start..<c.end { push(e, r, c) }
                }
                i = c.end
            } else {
                for setIndex in plan[i].sets.indices { push(i, setIndex, nil) }
                i += 1
            }
        }
        return out
    }

    // MARK: - Replanning

    /// A slot's place by exercise and set, which survives slot indexes shifting.
    struct Key: Hashable {
        var exerciseIndex: Int
        var setIndex: Int
    }

    static func keyOf(_ s: Slot) -> Key { Key(exerciseIndex: s.exerciseIndex, setIndex: s.setIndex) }
    static func keyOf(_ s: SetRecord) -> Key { Key(exerciseIndex: s.exerciseIndex, setIndex: s.setIndex) }

    /// The exercises of a circuit not skipped in round r.
    static func liveIn(_ slots: [Slot], _ skipped: [Int], _ c: Circuit, _ r: Int) -> [Int] {
        slots.filter { $0.circuit?.start == c.start && $0.setIndex == r && !skipped.contains($0.index) }.map(\.exerciseIndex)
    }

    /// Moves the cursor's place and skips from the old slots onto a new plan's,
    /// by exercise and set (slot indexes shift when a circuit gains or loses
    /// rounds), skipping `skip` too and putting the cursor on `at`, or past the
    /// end without one. Then steps past anything skipped.
    static func remap(
        _ old: [Slot], _ cursor: Cursor, _ plan: [Exercise], skip: (Slot) -> Bool, at: Key?
    ) -> (replanned: Replanned, past: Bool) {
        let was = Set(cursor.skipped.compactMap { old.indices.contains($0) ? keyOf(old[$0]) : nil })
        let next = slotsOf(plan)
        let skipped = next.filter { was.contains(keyOf($0)) || skip($0) }.map(\.index)
        var index = next.firstIndex { keyOf($0) == at } ?? next.count
        while index < next.count && skipped.contains(index) { index += 1 }
        var c = cursor
        c.skipped = skipped
        c.index = index
        return (Replanned(plan: plan, cursor: c), index >= next.count)
    }

    static func lastSet(_ s: LocalSession, _ sets: [SetRecord]) -> SetRecord? {
        guard let id = s.cursor.lastSetID else { return nil }
        return sets.first { $0.id == id }
    }

    static func slot(_ slots: [Slot], _ i: Int) -> Slot? {
        slots.indices.contains(i) ? slots[i] : nil
    }

    /// The circuit whose last planned round was just done, before anything
    /// after it has started: it can take another round.
    public static func anotherRound(_ s: LocalSession, _ sets: [SetRecord], slots: [Slot]? = nil) -> Circuit? {
        let slots = slots ?? slotsOf(s.plan)
        let c = s.cursor
        guard let last = lastSet(s, sets), c.phase != .active else { return nil }
        guard let circ = slots.first(where: { $0.exerciseIndex == last.exerciseIndex })?.circuit else { return nil }
        if last.setIndex != circ.rounds - 1 || circ.rounds >= (circ.amrap ? maxAmrapRounds : maxRounds) || (c.ended?.contains(circ.start) ?? false) {
            return nil
        }
        if slot(slots, c.index)?.circuit?.start == circ.start { return nil }
        return liveIn(slots, c.skipped, circ, circ.rounds - 1).isEmpty ? nil : circ
    }

    /// The circuit under way, once a round has started: it can end, keeping
    /// the rounds started.
    public static func endableCircuit(_ s: LocalSession, _ sets: [SetRecord], slots: [Slot]? = nil) -> EndableCircuit? {
        let slots = slots ?? slotsOf(s.plan)
        guard let circ = slot(slots, s.cursor.index)?.circuit, s.cursor.phase != .active else { return nil }
        let done = sets.filter { circ.contains($0.exerciseIndex) }
        guard let top = done.map(\.setIndex).max() else { return nil }
        return EndableCircuit(circuit: circ, rounds: top + 1)
    }

    /// One more round of the circuit just finished: each exercise repeats its
    /// last set, one skipped in the last round stays skipped, and the round
    /// rest runs before it. `now` starts that rest when none was running.
    public static func withAnotherRound(_ s: LocalSession, _ sets: [SetRecord], _ now: Int64) -> Replanned? {
        let old = slotsOf(s.plan)
        guard let circ = anotherRound(s, sets, slots: old) else { return nil }
        let r = circ.rounds
        let live = liveIn(old, s.cursor.skipped, circ, r - 1)
        var plan = s.plan
        for e in circ.start..<circ.end {
            if let last = plan[e].sets.last { plan[e].sets.append(last) }
        }
        var out = remap(
            old, s.cursor, plan,
            skip: { $0.setIndex == r && circ.contains($0.exerciseIndex) && !live.contains($0.exerciseIndex) },
            at: live.first.map { Key(exerciseIndex: $0, setIndex: r) }
        ).replanned
        if out.cursor.phase == .last || out.cursor.phase == .ready {
            // No rest was running (the circuit ended the session, or a round
            // rest of 0): the round rest runs now, from the last set.
            var c = out.cursor
            c.restS = plan[circ.end - 1].restSeconds
            c.phase = c.restS > 0 ? .rest : .ready
            c.phaseStartedAt = c.phase == .rest ? (sets.first { $0.id == c.lastSetID }?.endedAt ?? now) : now
            out.cursor = c
        }
        return out
    }

    /// End the circuit under way: the plan keeps the rounds started, what's
    /// left of the last one is skipped, and the session moves on to whatever
    /// follows the circuit (any rest running carries on).
    public static func withCircuitEnded(_ s: LocalSession, _ sets: [SetRecord], _ now: Int64) -> Replanned? {
        let old = slotsOf(s.plan)
        guard let end = endableCircuit(s, sets, slots: old) else { return nil }
        let circ = end.circuit
        var plan = s.plan
        for e in circ.start..<circ.end where plan[e].sets.count > end.rounds {
            plan[e].sets.removeSubrange(end.rounds...)
        }
        let done = Set(sets.map(keyOf))
        let after = old.first { $0.exerciseIndex >= circ.end }
        let (replanned, past) = remap(
            old, s.cursor, plan,
            skip: { circ.contains($0.exerciseIndex) && !done.contains(keyOf($0)) },
            at: after.map(keyOf)
        )
        var out = replanned
        out.cursor.ended = (out.cursor.ended ?? []) + [circ.start]
        if past {
            out.cursor.phase = .last
        } else if out.cursor.phase == .ready {
            out.cursor.phaseStartedAt = now
        }
        return out
    }

    /// After a round of an AMRAP circuit, the next round: it comes on its
    /// own, until the circuit is ended.
    public static func withAmrapRound(_ s: LocalSession, _ sets: [SetRecord], _ now: Int64) -> Replanned? {
        guard anotherRound(s, sets)?.amrap == true else { return nil }
        return withAnotherRound(s, sets, now)
    }

    /// An AMRAP circuit's plan cut, exercise by exercise, to the rounds each
    /// was done in, for a finished session. An AMRAP stops wherever the
    /// athlete ran out (mid-round, or an exercise skipped from some round on),
    /// so what wasn't reached was never planned. An exercise not done at all
    /// in a circuit that was keeps one round: skipping it outright is a miss.
    public static func amrapTrimmed(_ plan: [Exercise], _ sets: [SetRecord]) -> [Exercise] {
        var out = plan
        for c in circuitsOf(plan) {
            guard c.amrap, sets.contains(where: { c.contains($0.exerciseIndex) }) else { continue }
            for e in c.start..<c.end {
                let keep = sets.filter { $0.exerciseIndex == e }.map(\.setIndex).max().map { $0 + 1 } ?? 1
                if out[e].sets.count > keep { out[e].sets.removeSubrange(max(0, keep)...) }
            }
        }
        return out
    }

    // MARK: - Capped AMRAPs

    public static func capClock(_ s: LocalSession, _ sets: [SetRecord], slots: [Slot]? = nil) -> CapClock? {
        let slots = slots ?? slotsOf(s.plan)
        let c = s.cursor
        let lastCirc = lastSet(s, sets).flatMap { last in slots.first { $0.exerciseIndex == last.exerciseIndex }?.circuit }
        let candidates = [lastCirc, slot(slots, c.index)?.circuit]
        guard let circ = candidates.compactMap({ $0 }).first(where: { $0.amrap && $0.cap > 0 && !(c.ended?.contains($0.start) ?? false) })
        else { return nil }
        var starts = sets.filter { circ.contains($0.exerciseIndex) }.map(\.startedAt)
        if c.phase == .active && slot(slots, c.index)?.circuit?.start == circ.start { starts.append(c.phaseStartedAt) }
        let started = starts.min()
        return CapClock(circuit: circ, started: started, deadline: started.map { $0 + Int64(circ.cap) * 1000 })
    }

    /// Whether a capped AMRAP's time is up: it ends then, though a set under
    /// way is finished and logged first.
    public static func capDue(_ s: LocalSession, _ sets: [SetRecord], _ now: Int64, slots: [Slot]? = nil) -> Bool {
        // A deadline of 0 is falsy in the PWA: never due.
        guard let deadline = capClock(s, sets, slots: slots)?.deadline, deadline != 0 else { return false }
        return now >= deadline && s.cursor.phase != .active
    }

    /// A capped AMRAP ended at its cap, as if ended by hand: the rounds
    /// started stand. One whose round had just finished, with no next round
    /// lined up, ends where it stands.
    public static func withCapReached(_ s: LocalSession, _ sets: [SetRecord], _ now: Int64) -> Replanned? {
        let slots = slotsOf(s.plan)
        guard capDue(s, sets, now, slots: slots), let k = capClock(s, sets, slots: slots) else { return nil }
        if let r = withCircuitEnded(s, sets, now) { return r }
        var cursor = s.cursor
        cursor.ended = (cursor.ended ?? []) + [k.circuit.start]
        return Replanned(plan: s.plan, cursor: cursor)
    }

    /// A plan whose capped AMRAPs stopped short of their cap (ended by hand,
    /// the session finished, or kept going past it) lose the cap: in a
    /// session's plan, a cap says the circuit ran its clock out. Ones not
    /// started, or still running with time left, keep it.
    public static func withCapsSettled(
        _ plan: [Exercise], _ sets: [SetRecord], _ now: Int64, keep: (Circuit) -> Bool = { _ in false }
    ) -> [Exercise] {
        var out = plan
        for c in circuitsOf(plan) {
            if c.cap == 0 || keep(c) { continue }
            guard let first = sets.filter({ c.contains($0.exerciseIndex) }).map(\.startedAt).min(),
                  now < first + Int64(c.cap) * 1000
            else { continue }
            for e in c.start..<c.end { out[e].capSeconds = nil }
        }
        return out
    }

    /// Each AMRAP circuit's score: rounds reached, and the time they took. A
    /// capped one in a session's plan ran its clock out (see withCapsSettled),
    /// so its time is the cap. Circuits not started are left out.
    public static func amrapScores(_ plan: [Exercise], _ sets: [SetRecord]) -> [AmrapScore] {
        circuitsOf(plan).enumerated().compactMap { n, c in
            let done = sets.filter { c.contains($0.exerciseIndex) }
            guard c.amrap, let end = done.map(\.endedAt).max(), let start = done.map(\.startedAt).min() else { return nil }
            let seconds = c.cap > 0 ? Double(c.cap) : Double(end - start) / 1000
            return AmrapScore(circuit: c, letter: circuitLetter(n), rounds: Set(done.map(\.setIndex)).count, seconds: seconds)
        }
    }
}
