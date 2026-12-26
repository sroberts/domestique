import Foundation
import Testing

@testable import DomestiqueCore

// The live session's steps (LiveWorkout) and what the screen reads off it.

/// Squat 2 × 5, then circuit a: swing and push-up for 3 rounds with 90 s
/// between rounds, then a curl 2 × 10. Slots: squat 0-1, swing/push-up
/// rounds 2-7, curl 8-9.
private func plan() -> [Exercise] {
    [
        Exercise(name: "Squat", sets: [TargetSet(reps: 5, weightKg: 100), TargetSet(reps: 5, weightKg: 100)], restSeconds: 120),
        Exercise(name: "Swing", sets: Array(repeating: TargetSet(reps: 15, weightKg: 24), count: 3), restSeconds: 0, circuit: "a"),
        Exercise(name: "Push-up", sets: Array(repeating: TargetSet(reps: 12, weightKg: 0), count: 3), restSeconds: 90, circuit: "a"),
        Exercise(name: "Curl", sets: [TargetSet(reps: 10, weightKg: 12), TargetSet(reps: 10, weightKg: 12)], restSeconds: 60),
    ]
}

/// The same with circuit a as many rounds as possible, one set each, and
/// optionally a time cap.
private func amrapPlan(cap: Int? = nil) -> [Exercise] {
    plan().map { e in
        guard e.circuit != nil else { return e }
        var x = e
        x.amrap = true
        x.capSeconds = cap
        x.sets = Array(e.sets.prefix(1))
        return x
    }
}

private func begin(_ p: [Exercise] = plan()) -> LiveWorkout {
    let s = WorkoutPlan.newSession(Template(id: "t", name: "Lower", exercises: p, updatedAt: 0), now: 0, id: "x")
    return LiveWorkout(session: s, sets: [])
}

private extension LiveWorkout {
    /// Starts the set at `at` seconds and finishes it 30 s later.
    @discardableResult
    mutating func lift(at seconds: Int64) -> SessionWrites {
        _ = startSet(now: seconds * 1000)
        return finishSet(now: (seconds + 30) * 1000, id: "s\(sets.count)")
    }
}

@Suite struct LiveWorkoutTests {
    @Test func startingASetSavesOnlyTheCursor() {
        var w = begin()
        let writes = w.startSet(now: 1000)
        #expect(writes.record == .cursor)
        #expect(writes.sets.isEmpty)
        #expect(!writes.kicks)
        #expect(w.cursor.phase == .active)
        #expect(w.cursor.phaseStartedAt == 1000)
        // Already in a set: nothing to do.
        #expect(w.startSet(now: 2000).isEmpty)
    }

    @Test func finishingLogsAtTargetAndRests() {
        var w = begin()
        _ = w.startSet(now: 1000)
        let writes = w.finishSet(now: 31_000, id: "a")
        #expect(writes.sets.count == 1)
        #expect(writes.record == .cursor)
        #expect(writes.kicks)
        let s = writes.sets[0]
        #expect((s.reps, s.weightKg, s.targetReps, s.targetWeightKg) == (5, 100, 5, 100))
        #expect((s.startedAt, s.endedAt, s.sessionID, s.exerciseName) == (1000, 31_000, "x", "Squat"))
        #expect(w.cursor.phase == .rest)
        #expect(w.cursor.restS == 120)
        #expect(w.cursor.index == 1)
        #expect(w.lastSet?.id == "a")
        // Not in a set: nothing to finish.
        #expect(w.finishSet(now: 40_000).isEmpty)
    }

    @Test func circuitRestIsTheExercisesUntilTheRoundEnds() {
        var w = begin()
        w.lift(at: 0)
        w.lift(at: 200)
        #expect(w.cursor.restS == 120) // the squat's, moving on to the circuit
        w.lift(at: 400) // swing: no rest, straight on to the push-up
        #expect(w.cursor.phase == .ready)
        #expect(w.current?.exercise.name == "Push-up")
        w.lift(at: 500) // push-up ends the round: the round rest
        #expect(w.cursor.phase == .rest)
        #expect(w.cursor.restS == 90)
        #expect(w.current.map { ($0.exercise.name, $0.setIndex) } ?? ("", 0) == ("Swing", 1))
    }

    @Test func theLastSetLeavesTheSessionToFinish() {
        var w = begin([Exercise(name: "Curl", sets: [TargetSet(reps: 10, weightKg: 12)], restSeconds: 60)])
        w.lift(at: 0)
        #expect(w.cursor.phase == .last)
        #expect(w.current == nil)
        #expect(w.complete)
        #expect(w.planChanges.isEmpty)
        #expect(w.liveState()?.exerciseName == "All sets in")
    }

    @Test func aWeightCorrectionCarriesUnlessTheNextWasChosen() {
        var w = begin()
        w.lift(at: 0)
        let fix = w.adjustLast(.weight, by: 2.5, now: 40_000)
        #expect(fix.sets.first?.weightKg == 102.5)
        #expect(fix.sets.first?.updatedAt == 40_000)
        #expect(fix.record == .cursor)
        #expect(fix.kicks)
        #expect(w.target(w.current!).weightKg == 102.5)
        #expect(w.carries(w.lastSet!))
        // The next set's weight chosen on its own: a later fix stays put.
        let next = w.adjustNext(-1)
        #expect(next.record == .cursor)
        #expect(!next.kicks)
        #expect(w.cursor.weightOverride["0"] == 100)
        _ = w.adjustLast(.weight, by: 2.5, now: 50_000)
        #expect(w.lastSet?.weightKg == 105)
        #expect(w.cursor.weightOverride["0"] == 100)
        #expect(!w.carries(w.lastSet!))
    }

    @Test func repsStayInRange() {
        var w = begin()
        w.lift(at: 0)
        _ = w.adjustLast(.reps, by: -10, now: 40_000)
        #expect(w.lastSet?.reps == 0)
        #expect(w.adjustLast(.reps, by: -1, now: 41_000).isEmpty)
        #expect(w.sets.first?.reps == 0)
    }

    @Test func theNextWeightMovesOnlyBeforeTheSet() {
        var w = begin()
        #expect(w.adjustNext(1).record == .cursor)
        #expect(w.target(w.current!).weightKg == 102.5)
        _ = w.startSet(now: 1000)
        #expect(w.adjustNext(1).isEmpty)
    }

    @Test func restAddsAndTakesAwayDownTo15Seconds() {
        var w = begin()
        #expect(w.addRest(15).isEmpty) // not resting
        w.lift(at: 0)
        #expect(w.addRest(15).record == .cursor)
        #expect(w.cursor.restS == 135)
        _ = w.addRest(-200)
        #expect(w.cursor.restS == 15)
    }

    @Test func skippingAnExerciseSkipsWhatsLeftOfIt() {
        var w = begin()
        let writes = w.skipExercise(now: 5000)
        #expect(writes.record == .cursor)
        #expect(w.cursor.skipped == [0, 1])
        #expect(w.cursor.index == 2)
        #expect(w.cursor.phase == .ready)
        #expect(w.cursor.phaseStartedAt == 5000)
        #expect(w.current?.exercise.name == "Swing")
    }

    @Test func skippingTheOnlyExerciseWithNothingLoggedFinishes() {
        var w = begin([Exercise(name: "Curl", sets: [TargetSet(reps: 10, weightKg: 12)], restSeconds: 60)])
        let writes = w.skipExercise(now: 5000)
        #expect(writes.record == .session)
        #expect(writes.kicks)
        #expect(w.session.session.finishedAt == 5000)
    }

    @Test func endingACircuitCanBeUndone() {
        var w = begin()
        for t: Int64 in [0, 200, 400, 500] { w.lift(at: t) }
        #expect(w.endable?.rounds == 1)
        #expect(w.planChanges == [.endCircuit, .skipExercise])
        #expect(w.betweenRounds)
        let end = w.endCircuit(now: 600_000)
        #expect(end.record == .session)
        #expect(w.plan[1].sets.count == 1)
        #expect(w.plan[2].sets.count == 1)
        #expect(w.current?.exercise.name == "Curl")
        #expect(w.cursor.ended == [1])
        #expect(w.unended != nil)
        // A weight chosen since the end still stands after the undo.
        _ = w.adjustNext(1)
        let undo = w.undoEndCircuit(now: 610_000)
        #expect(undo.record == .session)
        #expect(w.plan[1].sets.count == 3)
        #expect(w.current.map { ($0.exercise.name, $0.setIndex) } ?? ("", 0) == ("Swing", 1))
        #expect(w.cursor.weightOverride["3"] == 13)
        #expect(w.unended == nil)
        #expect(w.undoEndCircuit(now: 620_000).isEmpty)
    }

    @Test func startingASetLetsTheEndGo() {
        var w = begin()
        for t: Int64 in [0, 200, 400, 500] { w.lift(at: t) }
        _ = w.endCircuit(now: 600_000)
        _ = w.startSet(now: 610_000)
        #expect(w.unended == nil)
    }

    @Test func anAmrapRoundLinesUpTheNextInTheSameSave() {
        var w = begin(amrapPlan())
        for t: Int64 in [0, 200, 400] { w.lift(at: t) }
        let writes = w.lift(at: 500)
        #expect(writes.record == .session)
        #expect(w.plan[1].sets.count == 2)
        #expect(w.current.map { ($0.exercise.name, $0.setIndex) } ?? ("", 0) == ("Swing", 1))
        #expect(w.total == nil)
        #expect(w.ofTotal == " · AMRAP")
        // Finishing trims the round lined up but not reached.
        let done = w.finish(now: 700_000)
        #expect(done.record == .session)
        #expect(w.plan[1].sets.count == 1)
        #expect(w.session.session.finishedAt == 700_000)
        #expect(w.session.session.updatedAt == 700_000)
    }

    @Test func aCappedAmrapEndsAtItsCapAndUndoLiftsTheCap() {
        var w = begin(amrapPlan(cap: 120))
        w.lift(at: 0)
        w.lift(at: 60)
        w.lift(at: 120) // swing: the clock starts
        w.lift(at: 160) // push-up: round 2 lined up
        #expect(w.capClock?.deadline == 240_000)
        #expect(!w.capDue(200_000))
        #expect(w.capDue(250_000))
        let end = w.endAtCap(now: 250_000)
        #expect(end.record == .session)
        #expect(w.capEnded?.start == 1)
        #expect(w.current?.exercise.name == "Curl")
        #expect(w.unended != nil)
        _ = w.undoEndCircuit(now: 260_000)
        #expect(w.plan[1].capSeconds == nil)
        #expect(w.plan[2].capSeconds == nil)
        #expect(w.capClock == nil)
        #expect(w.current?.exercise.name == "Swing")
    }

    @Test func discardingWritesADelete() {
        let w = begin()
        let writes = w.discard()
        #expect(writes.discard)
        #expect(writes.kicks)
    }

    // MARK: - Reading

    @Test func positionReadsLikeThePWA() {
        var w = begin()
        #expect(w.posText == "Lift 1 of 4")
        #expect(w.unitWord == "Set")
        #expect(w.ofTotal == " of 2")
        #expect(w.ladderSlots.count == 2)
        #expect(w.rungText(w.ladderSlots[0]) == "5×100")
        w.lift(at: 0)
        #expect(w.rungState(w.ladderSlots[0]) == .done)
        #expect(w.rungState(w.ladderSlots[1]) == .current)
        w.lift(at: 200)
        // Resting after the squat's last set: the squat is still shown.
        #expect(w.newExercise)
        #expect(w.shown?.exerciseIndex == 0)
        #expect(w.current?.exerciseIndex == 1)
        _ = w.startSet(now: 400_000)
        #expect(w.posText == "A1 · then Push-up")
        #expect(w.unitWord == "Round")
        #expect(w.ofTotal == " of 3")
        #expect(w.ladderSlots.map(\.exercise.name) == ["Swing", "Push-up"])
        #expect(w.rungText(w.ladderSlots[1]) == "BW")
        #expect(w.setWord(1, 0) == "round 1")
        #expect(w.setWord(0, 1) == "set 2")
    }

    @Test func theEndOfARoundSaysRest() {
        var w = begin()
        for t: Int64 in [0, 200, 400] { w.lift(at: t) }
        #expect(w.posText == "A2 · then rest")
        // Moving straight on in a circuit: the set just logged can be fixed.
        #expect(w.cursor.phase == .ready)
        #expect(w.correctable)
    }

    @Test func restClockRunsDownThenOver() {
        var w = begin()
        w.lift(at: 0) // rest 120 s from 30 s
        #expect(w.restLeft(now: 90_000) == 60)
        #expect(w.restFraction(now: 90_000) == 0.5)
        #expect(!w.restOver(now: 90_000))
        #expect(w.restOver(now: 150_000))
        #expect(w.restLeft(now: 160_000) == -10)
        #expect(w.restOverAnnouncement == "Rest over. Squat, set 2 of 2.")
    }

    @Test func liveStateShowsTheNextSetAndTheRestEnd() throws {
        var w = begin()
        let ready = try #require(w.liveState(bpm: 98))
        #expect(ready.phase == .working)
        #expect(ready.setLabel == "Set 1 of 2")
        #expect(ready.bpm == 98)
        w.lift(at: 0)
        let rest = try #require(w.liveState())
        #expect(rest.phase == .resting)
        #expect(rest.restEndsAt == Date(timeIntervalSince1970: 150))
        #expect(rest.setLabel == "Set 2 of 2")
        #expect(rest.targetText == "5 × 100 kg")
        #expect(rest.title == "Lower")
    }

    @Test func emptySessionsCanBeDiscarded() {
        var w = begin()
        #expect(w.discardable(now: 600_000))
        w.lift(at: 0)
        w.lift(at: 200)
        #expect(w.discardable(now: 100_000))
        #expect(!w.discardable(now: 600_000))
    }
}
