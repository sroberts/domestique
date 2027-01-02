import Foundation

// The pure half of the live session (workout.svelte.ts): a plan's size and
// time, where logged sets sit in their circuits, and how a finished session
// reads. The stateful session that persists every tap lives with the app.

/// Where a logged set sits in a circuit: "A2", round 3 of 4.
public struct CircuitPlace: Hashable, Sendable {
    public var letter: String
    public var pos: String
    public var round: Int
    public var rounds: Int
    /// As many rounds as possible: there's no "of 4".
    public var amrap: Bool
}

/// One round of a circuit as it was done: from its first set's start to its
/// last set's end.
public struct Round: Hashable, Sendable {
    public var letter: String
    public var round: Int
    public var rounds: Int
    public var amrap: Bool
    public var from: Int64
    public var to: Int64
    public var ids: [String]
}

/// A plan's size for a card.
public struct PlanSize: Hashable, Sendable {
    /// Planned sets, leaving out AMRAP circuits.
    public var sets: Int
    /// An AMRAP circuit adds rounds beyond the sets.
    public var amrap: Bool
    /// An open (uncapped) AMRAP makes the minutes a floor.
    public var open: Bool
    /// The one AMRAP's cap in minutes, to name it; 0 when there's none or several.
    public var cap: Double
    public var minutes: Int
}

public enum WorkoutPlan {
    /// Places each logged set in its circuit and groups circuit sets into the
    /// rounds actually done, in time order. Straight sets are left out.
    public static func roundsOf(_ plan: [Exercise], _ sets: [SetRecord]) -> (places: [String: CircuitPlace], rounds: [Round]) {
        let circuits = Rounds.circuitsOf(plan)
        var places: [String: CircuitPlace] = [:]
        var byKey: [String: Int] = [:]
        var rounds: [Round] = []
        // A stable sort by start, as JavaScript's is.
        let ordered = sets.enumerated().sorted { ($0.element.startedAt, $0.offset) < ($1.element.startedAt, $1.offset) }.map(\.element)
        for s in ordered {
            guard let ci = circuits.firstIndex(where: { $0.contains(s.exerciseIndex) }) else { continue }
            let c = circuits[ci]
            let letter = Rounds.circuitLetter(ci)
            places[s.id] = CircuitPlace(letter: letter, pos: "\(letter)\(s.exerciseIndex - c.start + 1)", round: s.setIndex + 1, rounds: c.rounds, amrap: c.amrap)
            let key = "\(ci):\(s.setIndex)"
            let r: Int
            if let existing = byKey[key] {
                r = existing
            } else {
                r = rounds.count
                byKey[key] = r
                rounds.append(Round(letter: letter, round: s.setIndex + 1, rounds: c.rounds, amrap: c.amrap, from: s.startedAt, to: s.endedAt, ids: []))
            }
            rounds[r].from = min(rounds[r].from, s.startedAt)
            rounds[r].to = max(rounds[r].to, s.endedAt)
            rounds[r].ids.append(s.id)
        }
        return (places, rounds)
    }

    /// True when b follows a in the same round of the same circuit.
    public static func sameRound(_ a: Slot, _ b: Slot) -> Bool {
        guard let c = a.circuit else { return false }
        return b.circuit?.start == c.start && b.setIndex == a.setIndex
    }

    /// A new id for a session or set: a lowercase UUID, as crypto.randomUUID gives.
    public static func newId() -> String {
        UUID().uuidString.lowercased()
    }

    /// Estimated minutes for a plan: ~40s per set, the planned rest between
    /// sets of an exercise or circuit, and 90s to move on to the next.
    public static func estimateMinutes(_ plan: [Exercise]) -> Int {
        let slots = Rounds.slotsOf(plan)
        var s = slots.count * 40 + 90
        for i in slots.indices.dropFirst() {
            let a = slots[i - 1]
            let b = slots[i]
            let together = a.exerciseIndex == b.exerciseIndex || (a.circuit != nil && b.circuit?.start == a.circuit?.start)
            s += together ? a.exercise.restSeconds : 90
        }
        return Int(Format.jsRound(Double(s) / 60 / 5)) * 5
    }

    /// A plan's size for a card: planned sets, whether an AMRAP circuit adds
    /// rounds beyond them, and minutes. An open AMRAP counts one round, so the
    /// minutes are a floor (open: true); a capped one counts its cap.
    public static func sizeOf(_ plan: [Exercise]) -> PlanSize {
        let amraps = Rounds.circuitsOf(plan).filter(\.amrap)
        // A capped AMRAP stands in for its cap: its one round's estimate out,
        // the cap in.
        let capped = amraps.filter { $0.cap > 0 }
        let rest = plan.enumerated().filter { i, _ in !capped.contains { $0.contains(i) } }.map(\.element)
        let capMinutes = capped.reduce(0.0) { $0 + Double($1.cap) / 60 }
        let sets = plan.reduce(0) { t, e in t + ((e.circuit ?? "").isEmpty == false && e.amrap == true ? 0 : e.sets.count) }
        var minutes = estimateMinutes(plan)
        if !capped.isEmpty {
            let m = Int(Format.jsRound((Double(estimateMinutes(rest)) + capMinutes) / 5)) * 5
            minutes = m == 0 ? 5 : m
        }
        return PlanSize(
            sets: sets,
            amrap: !amraps.isEmpty,
            open: amraps.contains { $0.cap == 0 },
            cap: amraps.count == 1 ? Double(amraps[0].cap) / 60 : 0,
            minutes: minutes
        )
    }

    /// "12 sets · about 45 min"; with an AMRAP circuit "8 sets + AMRAP · 30+ min",
    /// or with a capped one "8 sets + AMRAP 10 min · about 40 min".
    public static func sizeText(_ plan: [Exercise]) -> String {
        let size = sizeOf(plan)
        let n = size.sets
        let m = size.minutes
        let setsText = "\(n) \(n == 1 ? "set" : "sets")"
        if !size.amrap { return "\(setsText) · about \(m) min" }
        let a = size.cap != 0 ? "AMRAP \(Format.numberText(size.cap)) min" : "AMRAP"
        return "\(n != 0 ? "\(setsText) + \(a)" : a) · \(size.open ? "\(m)+ min" : "about \(m) min")"
    }

    /// The session a workout starts, before it is saved: the pure half of
    /// beginSession. Ready at the first set.
    public static func newSession(_ t: Template, now: Int64, id: String = newId()) -> LocalSession {
        LocalSession(
            session: Session(id: id, templateID: t.id, name: t.name, plan: t.exercises, startedAt: now, finishedAt: nil, updatedAt: now),
            cursor: Cursor(index: 0, phase: .ready, phaseStartedAt: now, restS: 0, weightOverride: [:], skipped: [], lastSetID: nil)
        )
    }

    // MARK: - Moving through a session

    /// The next planned set after index that wasn't skipped.
    public static func nextAfter(_ slots: [Slot], _ cursor: Cursor, _ index: Int) -> Slot? {
        var i = index + 1
        while i < slots.count {
            if !cursor.skipped.contains(i) { return slots[i] }
            i += 1
        }
        return nil
    }

    /// Moves the cursor past skipped sets.
    public static func skipForward(_ cursor: inout Cursor, _ slots: [Slot]) {
        while cursor.index < slots.count && cursor.skipped.contains(cursor.index) { cursor.index += 1 }
    }

    /// The rest after finishing `slot` with `next` to come: the exercise's own,
    /// until a circuit's round ends (even when the rest of it was skipped),
    /// then the circuit's last exercise's, the rest between rounds.
    public static func restAfter(_ slot: Slot, next: Slot, plan: [Exercise]) -> Int {
        if let c = slot.circuit, !sameRound(slot, next) { return plan[c.end - 1].restSeconds }
        return slot.exercise.restSeconds
    }

    /// Whether the logged weight of this set is carrying to its exercise's next sets.
    public static func carries(_ s: SetRecord, _ cursor: Cursor) -> Bool {
        cursor.weightOverride[String(s.exerciseIndex)] == s.weightKg
    }

    // MARK: - A finished session

    /// Mirrors strength.Real on the server: a set logged faster than 5 s, or
    /// 2 s a rep, looks tapped through rather than lifted.
    public static func isReal(_ s: SetRecord) -> Bool {
        s.endedAt - s.startedAt >= Int64(max(5, 2 * s.reps)) * 1000
    }

    /// Every logged set counts; quick ones are tallied, not dropped.
    public static func progressOf(_ plan: [Exercise], _ sets: [SetRecord]) -> SessionProgress {
        SessionProgress(done: sets.count, short: sets.filter { !isReal($0) }.count, planned: plan.reduce(0) { $0 + $1.sets.count })
    }

    /// Each piece stays whole when a row wraps; only the separators may break.
    static func keep(_ t: String) -> String {
        t.replacingOccurrences(of: " ", with: "\u{00a0}")
    }

    /// "Ended early · 9 of 12 sets", for a row or a header.
    public static func earlyText(_ p: SessionProgress) -> String {
        [keep("Ended early"), keep("\(p.done) of \(p.planned) sets")].joined(separator: " · ")
    }

    /// "Nothing lifted · 3 sets too quick", for a session tapped through.
    public static func emptyText(_ p: SessionProgress) -> String {
        [keep("Nothing lifted"), p.done != 0 ? keep("\(p.done) \(p.done == 1 ? "set" : "sets") too quick") : ""]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// "1 set timed short": a note, not a verdict.
    public static func shortText(_ p: SessionProgress) -> String {
        "\(p.short) \(p.short == 1 ? "set" : "sets") timed short"
    }

    /// A finished session with nothing lifted (no sets, or only taps): worth discarding.
    public static func emptySession(_ p: SessionProgress?) -> Bool {
        guard let p else { return false }
        return p.done == 0 || p.short == p.done
    }

    /// True when sets were left undone: shown as "Ended early".
    public static func endedEarly(_ p: SessionProgress?) -> Bool {
        guard let p else { return false }
        return p.planned > 0 && p.done < p.planned
    }
}
