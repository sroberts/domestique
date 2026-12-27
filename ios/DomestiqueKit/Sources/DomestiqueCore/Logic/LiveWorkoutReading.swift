import Foundation

// What the live session screen reads off a LiveWorkout (Session.svelte's
// derived state): the exercise shown, its place, the ladder, the rest clock,
// what End offers, and the Live Activity's state. Kept here, beside the
// steps, so the rules can be tested without a screen.

/// What End can change instead of stopping.
public enum PlanChange: Hashable, Sendable {
    /// End the circuit under way.
    case endCircuit
    /// Skip what's left of the current exercise.
    case skipExercise
}

/// A rung of the set ladder.
public enum RungState: Hashable, Sendable {
    case done, current, skipped, todo
}

public extension LiveWorkout {
    /// The next set is a different exercise from the one just logged.
    var newExercise: Bool {
        guard let last = lastSet, let slot = current else { return false }
        return last.exerciseIndex != slot.exerciseIndex
    }

    /// The exercise the header and ladder show. Resting after an exercise's
    /// last set, that's the one just done: the rest belongs to it, and Next
    /// below names what comes after.
    var shown: Slot? {
        guard let slot = current else { return nil }
        guard cursor.phase == .rest, newExercise, let ls = lastSet else { return slot }
        return slots.first { $0.exerciseIndex == ls.exerciseIndex && $0.setIndex == ls.setIndex } ?? slot
    }

    var circuits: [Circuit] { Rounds.circuitsOf(plan) }

    /// "Circuit B", lettered as the editor and summary letter them.
    func circuitName(_ c: Circuit) -> String {
        "Circuit \(Rounds.circuitLetter(circuits.firstIndex { $0.start == c.start } ?? 0))"
    }

    /// "A2": a circuit exercise's place.
    func place(_ c: Circuit, _ exerciseIndex: Int) -> String {
        "\(Rounds.circuitLetter(circuits.firstIndex { $0.start == c.start } ?? 0))\(exerciseIndex - c.start + 1)"
    }

    /// Circuits count rounds, not sets.
    var countsRounds: Bool { current?.circuit != nil }

    /// "Set" or "Round".
    var unitWord: String { countsRounds ? "Round" : "Set" }

    /// How many sets or rounds the current one is out of: none in an AMRAP
    /// circuit, which goes on until it's ended.
    var total: Int? {
        guard let slot = current else { return nil }
        if slot.circuit?.amrap == true { return nil }
        return slots.filter { $0.exerciseIndex == slot.exerciseIndex }.count
    }

    /// " of 4", or " · AMRAP".
    var ofTotal: String { total.map { " of \($0)" } ?? " · AMRAP" }

    /// Where a circuit goes after the shown exercise: the next one in the
    /// round, rest before the next round, or whatever follows the circuit.
    var thenText: String {
        guard let shown, let circ = shown.circuit else { return "" }
        let then = nextAfter(shown.index)
        let sameRound = then?.circuit?.start == circ.start && then?.setIndex == shown.setIndex
        // An AMRAP's next round lines up only once this set is logged, so
        // after the round's last exercise it comes next, not what follows.
        if circ.amrap && !sameRound && !(cursor.ended?.contains(circ.start) ?? false) {
            return plan[circ.end - 1].restSeconds > 0 ? "rest" : "round \(shown.setIndex + 2)"
        }
        guard let then else { return "" }
        if then.circuit?.start != circ.start { return then.exercise.name }
        return sameRound ? then.exercise.name : "rest"
    }

    /// Where this is and what's next, on one line: "Lift 2 of 5", or
    /// "A2 · then rest". Only "Eased for today" of the progression notes
    /// stays, since it explains a short ladder like 1 of 1.
    var posText: String {
        guard let shown else { return "" }
        let eased = shown.exercise.change?.hasPrefix("Eased") == true ? shown.exercise.change ?? "" : ""
        let then = thenText
        let parts = shown.circuit.map { [place($0, shown.exerciseIndex), then.isEmpty ? "" : "then \(then)", eased] }
            ?? ["Lift \(shown.exerciseIndex + 1) of \(plan.count)", eased]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The splits board: a lift's sets, or in a circuit this round's
    /// exercises, so the highlight moves on as the round does.
    var ladderSlots: [Slot] {
        guard let shown else { return [] }
        guard let circ = shown.circuit else { return slots.filter { $0.exerciseIndex == shown.exerciseIndex } }
        return slots.filter { circ.contains($0.exerciseIndex) && $0.setIndex == shown.setIndex }
    }

    func rungState(_ s: Slot) -> RungState {
        if cursor.skipped.contains(s.index) { return .skipped }
        if s.index < cursor.index { return .done }
        return s.index == cursor.index ? .current : .todo
    }

    /// The set logged in a slot's place, if any.
    func logged(_ s: Slot) -> SetRecord? {
        sets.first { $0.exerciseIndex == s.exerciseIndex && $0.setIndex == s.setIndex }
    }

    /// What a rung says: "5×100" done or to do, the weight alone in a
    /// circuit's narrow rungs, or that it was skipped.
    func rungText(_ s: Slot) -> String {
        let st = rungState(s)
        if s.circuit != nil {
            if st == .skipped { return "Skip" }
            let rec = st == .done ? logged(s) : nil
            return Format.weight(rec?.weightKg ?? target(s).weightKg)
        }
        switch st {
        case .done: return logged(s).map { "\($0.reps)×\(Format.weight($0.weightKg))" } ?? ""
        case .skipped: return "Skipped"
        case .current, .todo:
            let t = target(s)
            return "\(t.reps)×\(Format.weight(t.weightKg))"
        }
    }

    /// "set 2", or "round 2" for a set done in a circuit.
    func setWord(_ exerciseIndex: Int, _ setIndex: Int) -> String {
        let circuit = slots.first { $0.exerciseIndex == exerciseIndex }?.circuit != nil
        return "\(circuit ? "round" : "set") \(setIndex + 1)"
    }

    /// The set just logged can be corrected: resting, at the end, or moving
    /// straight on in a circuit (no rest, so no rest screen).
    var correctable: Bool {
        switch cursor.phase {
        case .rest, .last: true
        case .ready: current?.circuit != nil && newExercise
        case .active: false
        }
    }

    /// Resting before the next round starts.
    var betweenRounds: Bool {
        guard let slot = current, let last = lastSet else { return false }
        return slot.setIndex > last.setIndex
    }

    /// Each AMRAP circuit's rounds and time: its score.
    var amrapRounds: [AmrapScore] { Rounds.amrapScores(plan, sets) }

    /// Done as planned: the last set is logged, or all that's left is the
    /// next round of an AMRAP circuit that ends the workout.
    var complete: Bool {
        if cursor.phase == .last { return true }
        guard let circ = current?.circuit, circ.amrap, betweenRounds, cursor.phase != .active else { return false }
        return slots[cursor.index...].allSatisfy { cursor.skipped.contains($0.index) || $0.circuit?.start == circ.start }
    }

    /// What End can change instead of stopping: end the circuit (not in its
    /// last planned round, where it would end anyway, unless it's AMRAP and
    /// goes on) or skip an exercise.
    var planChanges: [PlanChange] {
        guard cursor.phase != .last else { return [] }
        var out: [PlanChange] = []
        if let e = endable, e.circuit.amrap || e.rounds < e.circuit.rounds { out.append(.endCircuit) }
        if current != nil && cursor.phase != .active { out.append(.skipExercise) }
        return out
    }

    /// A session with nothing (or almost nothing) in it can be thrown away
    /// rather than kept as training.
    func discardable(now: Int64) -> Bool {
        sets.count <= 1 || now - session.session.startedAt < 120_000
    }

    /// Seconds into the current phase.
    func phaseElapsed(now: Int64) -> Double { Double(now - cursor.phaseStartedAt) / 1000 }

    /// Seconds of rest left; negative once it runs over. Zero outside rest.
    func restLeft(now: Int64) -> Double {
        cursor.phase == .rest ? Double(cursor.restS) - phaseElapsed(now: now) : 0
    }

    func restOver(now: Int64) -> Bool { cursor.phase == .rest && restLeft(now: now) <= 0 }

    /// How much of the rest is left, 1 to 0, for the draining bar.
    func restFraction(now: Int64) -> Double {
        guard cursor.phase == .rest, cursor.restS > 0 else { return 0 }
        return max(0, min(1, restLeft(now: now) / Double(cursor.restS)))
    }

    /// What VoiceOver says when rest runs out.
    var restOverAnnouncement: String {
        guard let slot = current else { return "Rest over." }
        return "Rest over. \(slot.exercise.name), \(unitWord.lowercased()) \(slot.setIndex + 1)\(ofTotal)."
    }

    /// The session as the Live Activity shows it: the set to do next (with
    /// the rest running down to it), or the last one logged once all are in.
    func liveState(bpm: Int? = nil) -> SessionLiveState? {
        if let slot = current {
            let t = target(slot)
            let resting = cursor.phase == .rest
            return SessionLiveState(
                sessionID: session.id, title: session.session.name, exerciseName: slot.exercise.name,
                setIndex: slot.setIndex, setCount: total ?? slot.setIndex + 1, targetText: Format.setText(t.reps, t.weightKg),
                phase: resting ? .resting : .working,
                restEndsAt: resting ? Date(timeIntervalSince1970: Double(cursor.phaseStartedAt + Int64(cursor.restS) * 1000) / 1000) : nil,
                bpm: bpm)
        }
        guard let last = lastSet else { return nil }
        let count = slots.filter { $0.exerciseIndex == last.exerciseIndex }.count
        return SessionLiveState(
            sessionID: session.id, title: session.session.name, exerciseName: "All sets in", setIndex: last.setIndex,
            setCount: max(count, last.setIndex + 1), targetText: Format.setText(last.reps, last.weightKg), phase: .working, bpm: bpm,
            allSetsIn: true)
    }
}
