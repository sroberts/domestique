import Foundation
import Testing

@testable import DomestiqueCore

// web/test/rounds.test.ts, case for case.

/// Squat 2 × 5, then circuit a: swing and push-up for 3 rounds with 90 s
/// between rounds, then a curl 2 × 10.
private func roundsPlan() -> [Exercise] {
    [
        Exercise(name: "Squat", sets: [TargetSet(reps: 5, weightKg: 100), TargetSet(reps: 5, weightKg: 100)], restSeconds: 120),
        Exercise(name: "Swing", sets: Array(repeating: TargetSet(reps: 15, weightKg: 24), count: 3), restSeconds: 0, circuit: "a"),
        Exercise(name: "Push-up", sets: Array(repeating: TargetSet(reps: 12, weightKg: 0), count: 3), restSeconds: 90, circuit: "a"),
        Exercise(name: "Curl", sets: [TargetSet(reps: 10, weightKg: 12), TargetSet(reps: 10, weightKg: 12)], restSeconds: 60),
    ]
}

/// The same workout with circuit a as many rounds as possible: one set each.
private func amrapPlan() -> [Exercise] {
    roundsPlan().map { e in
        guard e.circuit != nil else { return e }
        var x = e
        x.amrap = true
        x.sets = Array(e.sets.prefix(1))
        return x
    }
}

/// The AMRAP plan with a cap. Slots: squat 0-1, A1 swing 2, B1 push-up 3,
/// curl 4-5; slot i's set starts at i minutes.
private func cappedPlan(_ cap: Int = 120) -> [Exercise] {
    amrapPlan().map { e in
        guard e.circuit != nil else { return e }
        var x = e
        x.capSeconds = cap
        return x
    }
}

/// A session with the first n slots done (or skipped, when listed).
private func at(_ n: Int, _ phase: Phase = .rest, _ skipped: [Int] = [], _ p: [Exercise] = roundsPlan()) -> (session: LocalSession, sets: [SetRecord]) {
    let slots = Rounds.slotsOf(p)
    let sets = slots.prefix(n).filter { !skipped.contains($0.index) }.enumerated().map { i, s in
        SetRecord(
            id: "s\(s.index)", sessionID: "x", exerciseIndex: s.exerciseIndex, exerciseName: s.exercise.name, setIndex: s.setIndex,
            targetReps: s.target.reps, targetWeightKg: s.target.weightKg, reps: s.target.reps, weightKg: s.target.weightKg,
            startedAt: Int64(i) * 60_000, endedAt: Int64(i) * 60_000 + 30_000, updatedAt: 0
        )
    }
    let session = LocalSession(
        session: Session(id: "x", templateID: "t", name: "W", plan: p, startedAt: 0, finishedAt: nil, updatedAt: 0),
        cursor: Cursor(index: n, phase: phase, phaseStartedAt: 1, restS: 90, weightOverride: [:], skipped: skipped, lastSetID: sets.last?.id)
    )
    return (session, sets)
}

private extension LocalSession {
    func with(phase: Phase? = nil, ended: [Int]? = nil, plan: [Exercise]? = nil, cursor: Cursor? = nil) -> LocalSession {
        var s = self
        if let plan { s.session.plan = plan }
        if let cursor { s.cursor = cursor }
        if let phase { s.cursor.phase = phase }
        if let ended { s.cursor.ended = ended }
        return s
    }
}

@Suite struct RoundsTests {
    func names(_ r: Replanned) -> [String] {
        let slots = Rounds.slotsOf(r.plan)
        return r.cursor.skipped.map { "\(slots[$0].exercise.name) \(slots[$0].setIndex)" }
    }

    func next(_ r: Replanned) -> Slot { Rounds.slotsOf(r.plan)[r.cursor.index] }

    @Test func anotherRoundIsOfferedOnlyOnceTheLastPlannedRoundIsDone() {
        // Slots: squat 0-1, circuit 2-7 (A1 B1 A2 B2 A3 B3), curl 8-9.
        for n in [1, 3, 4, 7, 9] {
            let (session, sets) = at(n)
            #expect(Rounds.anotherRound(session, sets) == nil, "after \(n) slots")
        }
        let (session, sets) = at(8)
        #expect(Rounds.anotherRound(session, sets)?.start == 1)
        #expect(Rounds.anotherRound(session.with(phase: .active), sets) == nil)
        #expect(Rounds.anotherRound(session.with(ended: [1]), sets) == nil)
    }

    @Test func addingARoundRepeatsEachLastSetAndKeepsThePlace() throws {
        let (session, sets) = at(8, .rest, [9])
        let r = try #require(Rounds.withAnotherRound(session, sets, 5))
        #expect(r.plan[1].sets.count == 4)
        #expect(r.plan[2].sets.count == 4)
        #expect(r.plan[2].sets[3] == TargetSet(reps: 12, weightKg: 0))
        #expect(session.plan[1].sets.count == 3, "the old plan is untouched")
        // Next up is round 4's swing; the skipped curl set moved along with it.
        #expect(next(r).exercise.name == "Swing")
        #expect(next(r).setIndex == 3)
        #expect(names(r) == ["Curl 1"])
        #expect(r.cursor.phase == .rest, "the round rest already running carries on")
        #expect(r.cursor.phaseStartedAt == 1)
    }

    @Test func roundAddedAtTheEndOfTheSessionStartsTheRoundRest() throws {
        let p = Array(roundsPlan().prefix(3))
        let (session, sets) = at(8, .last, [], p)
        let r = try #require(Rounds.withAnotherRound(session, sets, 999))
        #expect(r.cursor.phase == .rest)
        #expect(r.cursor.restS == 90)
        #expect(r.cursor.phaseStartedAt == sets.last!.endedAt)
        #expect(r.cursor.index == 8)
    }

    @Test func exerciseSkippedInTheLastRoundStaysSkippedInTheNewOne() throws {
        // Push-up skipped from round 2 on (slots 5 and 7).
        let (session, sets) = at(8, .rest, [5, 7])
        let r = try #require(Rounds.withAnotherRound(session, sets, 5))
        #expect(names(r) == ["Push-up 1", "Push-up 2", "Push-up 3"])
        #expect(next(r).exercise.name == "Swing")
    }

    @Test func endingACircuitKeepsTheRoundsStartedAndMovesOn() throws {
        #expect(Rounds.endableCircuit(at(2).session, at(2).sets) == nil, "nothing of the circuit done yet")
        // Resting after round 1: end with 1 round.
        let between = at(4)
        #expect(Rounds.endableCircuit(between.session, between.sets)?.rounds == 1)
        let r = try #require(Rounds.withCircuitEnded(between.session, between.sets, 5))
        #expect(r.plan[1].sets.count == 1)
        #expect(r.plan[2].sets.count == 1)
        #expect(next(r).exercise.name == "Curl")
        #expect(r.cursor.skipped == [])
        #expect(r.cursor.ended == [1])
        #expect(r.cursor.phase == .rest)
        // Once ended, it isn't offered another round.
        let after = between.session.with(plan: r.plan, cursor: r.cursor)
        #expect(Rounds.anotherRound(after, between.sets) == nil)
    }

    @Test func endingMidRoundSkipsWhatIsLeftOfThatRound() throws {
        // A2 done, B2 next.
        let (session, sets) = at(5, .ready)
        let r = try #require(Rounds.withCircuitEnded(session, sets, 7))
        #expect(r.plan[1].sets.count == 2)
        #expect(names(r) == ["Push-up 1"])
        #expect(next(r).exercise.name == "Curl")
        #expect(r.cursor.phaseStartedAt == 7)
    }

    @Test func endingACircuitThatClosesTheSessionLeavesOnlyFinish() throws {
        let (session, sets) = at(4, .rest, [], Array(roundsPlan().prefix(3)))
        let r = try #require(Rounds.withCircuitEnded(session, sets, 5))
        #expect(r.cursor.index == Rounds.slotsOf(r.plan).count)
        #expect(r.cursor.phase == .last)
    }

    @Test func amrapCircuitLinesUpTheNextRoundOnItsOwn() throws {
        // Slots: squat 0-1, circuit 2-3 (A1 B1), curl 4-5.
        let p = amrapPlan()
        #expect(Rounds.withAmrapRound(at(3, .ready, [], p).session, at(3, .ready, [], p).sets, 5) == nil, "mid-round")
        let (session, sets) = at(4, .rest, [], p)
        let r = try #require(Rounds.withAmrapRound(session, sets, 5))
        #expect(r.plan[1].sets.count == 2)
        #expect(next(r).exercise.name == "Swing")
        #expect(next(r).setIndex == 1)
        // A circuit with a set number of rounds waits for Add round instead.
        let fixed = at(8)
        #expect(Rounds.withAmrapRound(fixed.session, fixed.sets, 5) == nil)
    }

    @Test func amrapCircuitThatEndsThePlanStillGoesRoundAgain() throws {
        let p = Array(amrapPlan().prefix(3))
        let (session, sets) = at(4, .last, [], p)
        let r = try #require(Rounds.withAmrapRound(session, sets, 5))
        #expect(r.cursor.phase == .rest, "the round rest runs")
        #expect(r.cursor.restS == 90)
    }

    @Test func endingAnAmrapCircuitKeepsTheRoundsStarted() throws {
        let s = at(4, .rest, [], amrapPlan())
        let r = try #require(Rounds.withAmrapRound(s.session, s.sets, 5))
        // Round 2 waiting: End offers to stop after 1 round.
        let waiting = s.session.with(plan: r.plan, cursor: r.cursor)
        let e = Rounds.endableCircuit(waiting, s.sets)
        #expect(e?.rounds == 1)
        #expect(e?.circuit.amrap == true)
        let ended = try #require(Rounds.withCircuitEnded(waiting, s.sets, 6))
        #expect(ended.plan[1].sets.count == 1)
        #expect(next(ended).exercise.name == "Curl")
        #expect(Rounds.withAmrapRound(s.session.with(plan: ended.plan, cursor: ended.cursor), s.sets, 7) == nil, "ended stays ended")
    }

    @Test func finishingWithAnAmrapRoundWaitingDropsItFromThePlan() throws {
        let s = at(4, .rest, [], amrapPlan())
        let r = try #require(Rounds.withAmrapRound(s.session, s.sets, 5))
        let trimmed = Rounds.amrapTrimmed(r.plan, s.sets)
        #expect(trimmed[1].sets.count == 1)
        #expect(trimmed[2].sets.count == 1)
        #expect(r.plan[1].sets.count == 2, "the plan passed in is untouched")
        // Never reached: left as planned.
        #expect(Rounds.amrapTrimmed(amrapPlan(), [])[1].sets.count == 1)
    }

    @Test func amrapStoppedMidRoundOrWithAnExerciseDroppedMissesNothing() throws {
        // Rounds 1 and 2 in full, then round 3's swing only.
        let s = at(4, .rest, [], amrapPlan())
        let r = try #require(Rounds.withAmrapRound(s.session, s.sets, 5))
        var p = r.plan
        // s.sets: squat 1-2, then round 1's swing and push-up.
        let (swing, push) = (s.sets[2], s.sets[3])
        func copy(_ x: SetRecord, _ id: String, _ setIndex: Int) -> SetRecord {
            var y = x
            y.id = id
            y.setIndex = setIndex
            return y
        }
        let sets = s.sets + [copy(swing, "r2a", 1), copy(push, "r2b", 1), copy(swing, "r3a", 2)]
        p[1].sets += [p[1].sets[0], p[1].sets[0]]
        p[2].sets += [p[2].sets[0], p[2].sets[0]]
        let trimmed = Rounds.amrapTrimmed(p, sets)
        #expect(trimmed[1].sets.count == 3, "swing: 3 rounds")
        #expect(trimmed[2].sets.count == 2, "push-up: 2 rounds")
        // Push-up never done at all: it keeps a round, a miss.
        #expect(Rounds.amrapTrimmed(p, sets.filter { $0.exerciseIndex == 1 })[2].sets.count == 1)
    }

    @Test func cappedAmrapsClockStartsWithItsFirstSet() throws {
        let p = cappedPlan()
        let before = at(2, .ready, [], p)
        let k = try #require(Rounds.capClock(before.session, before.sets))
        #expect(k.circuit.cap == 120)
        #expect(k.deadline == nil, "not started")
        #expect(!Rounds.capDue(before.session, before.sets, 10_000_000))
        // The first set under way starts it.
        var active = before.session.with(phase: .active)
        active.cursor.phaseStartedAt = 125_000
        #expect(Rounds.capClock(active, before.sets)?.deadline == 245_000)

        let (session, sets) = at(3, .ready, [], p)
        #expect(Rounds.capClock(session, sets)?.deadline == 240_000)
        #expect(!Rounds.capDue(session, sets, 239_999))
        #expect(Rounds.capDue(session, sets, 240_000))
        // A set under way is finished first.
        #expect(!Rounds.capDue(session.with(phase: .active), sets, 300_000))
        // Ended: no clock.
        #expect(Rounds.capClock(session.with(ended: [1]), sets) == nil)
        // Uncapped (or its cap taken off, kept going past it): no clock.
        let open = at(3, .ready, [], amrapPlan())
        #expect(Rounds.capClock(open.session, open.sets) == nil)
    }

    @Test func atItsCapAnAmrapEndsMidRoundKeepingTheRoundStarted() throws {
        let (session, sets) = at(3, .ready, [], cappedPlan())
        #expect(Rounds.withCapReached(session, sets, 239_999) == nil)
        let r = try #require(Rounds.withCapReached(session, sets, 240_000))
        #expect(r.cursor.ended == [1])
        #expect(r.plan[1].sets.count == 1)
        let slots = Rounds.slotsOf(r.plan)
        #expect(slots[r.cursor.index].exercise.name == "Curl")
        #expect(r.cursor.skipped.map { slots[$0].exercise.name } == ["Push-up"])
    }

    @Test func atItsCapAfterARoundNoNextRoundLinesUp() throws {
        let (session, sets) = at(4, .rest, [], cappedPlan())
        let r = try #require(Rounds.withCapReached(session, sets, 300_000))
        #expect(r.cursor.ended == [1])
        #expect(r.cursor.index == session.cursor.index, "the place stays: the curl is next")
        #expect(Rounds.withAmrapRound(session.with(cursor: r.cursor), sets, 300_000) == nil)
        // Before the cap the next round comes as ever.
        #expect(Rounds.withCapReached(session, sets, 200_000) == nil)
        #expect(Rounds.withAmrapRound(session, sets, 200_000) != nil)
    }

    @Test func amrapsScoreIsItsRoundsAndTheirTimeToTheCap() {
        let (_, sets) = at(4, .rest, [], amrapPlan())
        // Swing from 2:00, push-up done at 3:30.
        let score = Rounds.amrapScores(amrapPlan(), sets)
        #expect(score.map(\.letter) == ["A"])
        #expect(score.map(\.rounds) == [1])
        #expect(score.map(\.seconds) == [90])
        // Capped, in a session's plan it ran its clock out: the cap is the time.
        #expect(Rounds.amrapScores(cappedPlan(60), sets).map(\.seconds) == [60])
        #expect(Rounds.amrapScores(cappedPlan(600), sets).map(\.seconds) == [600])
        #expect(Rounds.amrapScores(roundsPlan(), sets) == [], "not AMRAP")
    }

    @Test func cappedAmrapStoppedShortOfItsCapLosesIt() {
        let (_, sets) = at(4, .rest, [], cappedPlan())
        // Started at 2:00 with a 2 minute cap: before 4:00 it's short of it.
        #expect(Rounds.withCapsSettled(cappedPlan(), sets, 200_000)[1].capSeconds == nil)
        #expect(Rounds.withCapsSettled(cappedPlan(), sets, 200_000)[2].capSeconds == nil)
        #expect(Rounds.withCapsSettled(cappedPlan(), sets, 240_000)[1].capSeconds == 120, "ran it out")
        #expect(Rounds.withCapsSettled(cappedPlan(), sets, 200_000, keep: { _ in true })[1].capSeconds == 120, "kept")
        let none = at(2, .ready, [], cappedPlan())
        #expect(Rounds.withCapsSettled(cappedPlan(), none.sets, 0)[1].capSeconds == 120, "not started")
        #expect(cappedPlan()[1].capSeconds == 120, "the plan given is untouched")
    }

    // Beyond the TS cases.
    @Test func slotsRunCircuitsRoundByRound() {
        let slots = Rounds.slotsOf(roundsPlan())
        #expect(slots.map { "\($0.exercise.name) \($0.setIndex)" } == [
            "Squat 0", "Squat 1", "Swing 0", "Push-up 0", "Swing 1", "Push-up 1", "Swing 2", "Push-up 2", "Curl 0", "Curl 1",
        ])
        #expect(slots.map(\.index) == Array(0..<10))
        #expect(Rounds.circuitsOf(roundsPlan()) == [Circuit(key: "a", start: 1, end: 3, rounds: 3, amrap: false, cap: 0)])
        #expect(Rounds.circuitLetter(0) == "A")
        #expect(Rounds.circuitLetter(2) == "C")
        #expect(Rounds.circuitLetter(26) == "A")
    }
}
