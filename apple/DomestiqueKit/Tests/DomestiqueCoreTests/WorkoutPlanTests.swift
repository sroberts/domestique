import Foundation
import Testing

@testable import DomestiqueCore

// workout.svelte.ts's pure half has no TS tests; these work its rules by hand.
@Suite struct WorkoutPlanTests {
    /// Squat 2 × 5, circuit a (swing, push-up) 3 rounds with 90 s between
    /// rounds, curl 2 × 10: as rounds.test.ts.
    func plan() -> [Exercise] {
        [
            Exercise(name: "Squat", sets: [TargetSet(reps: 5, weightKg: 100), TargetSet(reps: 5, weightKg: 100)], restSeconds: 120),
            Exercise(name: "Swing", sets: Array(repeating: TargetSet(reps: 15, weightKg: 24), count: 3), restSeconds: 0, circuit: "a"),
            Exercise(name: "Push-up", sets: Array(repeating: TargetSet(reps: 12, weightKg: 0), count: 3), restSeconds: 90, circuit: "a"),
            Exercise(name: "Curl", sets: [TargetSet(reps: 10, weightKg: 12), TargetSet(reps: 10, weightKg: 12)], restSeconds: 60),
        ]
    }

    func amrap(_ cap: Int? = nil, _ p: [Exercise]? = nil) -> [Exercise] {
        (p ?? plan()).map { e in
            guard e.circuit != nil else { return e }
            var x = e
            x.amrap = true
            x.capSeconds = cap
            x.sets = Array(e.sets.prefix(1))
            return x
        }
    }

    func set(_ id: String, _ exercise: Int, _ index: Int, from: Int64, to: Int64, reps: Int = 5) -> SetRecord {
        SetRecord(
            id: id, sessionID: "x", exerciseIndex: exercise, exerciseName: "", setIndex: index, targetReps: reps, targetWeightKg: 0,
            reps: reps, weightKg: 0, startedAt: from, endedAt: to, updatedAt: 0
        )
    }

    @Test func estimateAddsSetsRestsAndMovesRoundedToFive() {
        // 10 sets × 40 s + 90, squat rest 120, four moves of 90, round rests
        // 90 twice, swing's 0 and the curl's 60: 1030 s, 17 min, so 15.
        #expect(WorkoutPlan.estimateMinutes(plan()) == 15)
        #expect(WorkoutPlan.estimateMinutes([]) == 0)
        #expect(WorkoutPlan.estimateMinutes(amrap()) == 10)
    }

    @Test func sizeTextNamesSetsAndMinutes() {
        #expect(WorkoutPlan.sizeText(plan()) == "10 sets · about 15 min")
        #expect(WorkoutPlan.sizeText([plan()[3]].map { var e = $0; e.sets = [e.sets[0]]; return e }) == "1 set · about 0 min")
    }

    @Test func openAmrapMakesTheMinutesAFloor() {
        let size = WorkoutPlan.sizeOf(amrap())
        #expect(size == PlanSize(sets: 4, amrap: true, open: true, cap: 0, minutes: 10))
        #expect(WorkoutPlan.sizeText(amrap()) == "4 sets + AMRAP · 10+ min")
        #expect(WorkoutPlan.sizeText(Array(amrap()[1...2])) == "AMRAP · 5+ min")
    }

    @Test func cappedAmrapCountsItsCap() {
        // Squat and curl alone come to 10 min, the cap 10 more.
        #expect(WorkoutPlan.sizeOf(amrap(600)) == PlanSize(sets: 4, amrap: true, open: false, cap: 10, minutes: 20))
        #expect(WorkoutPlan.sizeText(amrap(600)) == "4 sets + AMRAP 10 min · about 20 min")
        #expect(WorkoutPlan.sizeText(amrap(90)) == "4 sets + AMRAP 1.5 min · about 10 min")
        // Nothing but a short capped AMRAP still reads as 5 minutes.
        #expect(WorkoutPlan.sizeText(Array(amrap(120)[1...2])) == "AMRAP 2 min · about 5 min")
    }

    @Test func twoAmrapsNameNoCap() {
        var p = amrap(600)
        p.append(contentsOf: amrap(300).dropFirst().prefix(2).map { var e = $0; e.circuit = "b"; return e })
        let size = WorkoutPlan.sizeOf(p)
        #expect(size.cap == 0)
        #expect(WorkoutPlan.sizeText(p).hasPrefix("4 sets + AMRAP · about "))
    }

    @Test func roundsOfPlacesCircuitSetsInTimeOrder() {
        let sets = [
            set("a1", 1, 1, from: 240_000, to: 270_000),
            set("s0", 0, 0, from: 0, to: 30_000),
            set("b0", 2, 0, from: 180_000, to: 210_000),
            set("a0", 1, 0, from: 120_000, to: 150_000),
        ]
        let (places, rounds) = WorkoutPlan.roundsOf(plan(), sets)
        #expect(places["s0"] == nil, "straight sets are left out")
        #expect(places["a0"] == CircuitPlace(letter: "A", pos: "A1", round: 1, rounds: 3, amrap: false))
        #expect(places["b0"] == CircuitPlace(letter: "A", pos: "A2", round: 1, rounds: 3, amrap: false))
        #expect(places["a1"]?.round == 2)
        #expect(rounds == [
            Round(letter: "A", round: 1, rounds: 3, amrap: false, from: 120_000, to: 210_000, ids: ["a0", "b0"]),
            Round(letter: "A", round: 2, rounds: 3, amrap: false, from: 240_000, to: 270_000, ids: ["a1"]),
        ])
    }

    @Test func restAfterASetIsTheExercisesUntilTheRoundEnds() {
        let slots = Rounds.slotsOf(plan())
        #expect(WorkoutPlan.restAfter(slots[0], next: slots[1], plan: plan()) == 120)
        #expect(WorkoutPlan.restAfter(slots[2], next: slots[3], plan: plan()) == 0, "swing, then push-up in the same round")
        #expect(WorkoutPlan.restAfter(slots[3], next: slots[4], plan: plan()) == 90, "the round rest")
        #expect(WorkoutPlan.restAfter(slots[2], next: slots[4], plan: plan()) == 90, "push-up skipped: still the round rest")
        #expect(WorkoutPlan.sameRound(slots[2], slots[3]))
        #expect(!WorkoutPlan.sameRound(slots[0], slots[1]), "straight sets are no round")
    }

    @Test func movingPastSkippedSets() {
        let slots = Rounds.slotsOf(plan())
        var c = Cursor(index: 2, phaseStartedAt: 0, skipped: [2, 3, 5])
        #expect(WorkoutPlan.nextAfter(slots, c, 2)?.index == 4)
        #expect(WorkoutPlan.nextAfter(slots, c, 9) == nil)
        WorkoutPlan.skipForward(&c, slots)
        #expect(c.index == 4)
        c.weightOverride["1"] = 26
        #expect(WorkoutPlan.carries(set("x", 1, 0, from: 0, to: 0).with(kg: 26), c))
        #expect(!WorkoutPlan.carries(set("x", 1, 0, from: 0, to: 0).with(kg: 24), c))
    }

    @Test func newSessionIsReadyAtTheFirstSet() {
        let t = Template(id: "lower-a", name: "Lower A", exercises: plan(), updatedAt: 1)
        let s = WorkoutPlan.newSession(t, now: 1000, id: "s1")
        #expect(s.id == "s1")
        #expect(s.templateID == "lower-a")
        #expect(s.name == "Lower A")
        #expect(s.plan == plan())
        #expect(s.startedAt == 1000 && s.updatedAt == 1000 && s.finishedAt == nil)
        #expect(s.cursor == Cursor(index: 0, phase: .ready, phaseStartedAt: 1000, restS: 0, weightOverride: [:], skipped: [], lastSetID: nil))
        let id = WorkoutPlan.newId()
        #expect(id.count == 36 && id == id.lowercased() && id != WorkoutPlan.newId())
    }

    @Test func setsFasterThanFiveSecondsOrTwoARepAreNotReal() {
        #expect(!WorkoutPlan.isReal(set("a", 0, 0, from: 0, to: 9_999, reps: 5)))
        #expect(WorkoutPlan.isReal(set("a", 0, 0, from: 0, to: 10_000, reps: 5)))
        #expect(!WorkoutPlan.isReal(set("a", 0, 0, from: 0, to: 4_999, reps: 1)))
        #expect(WorkoutPlan.isReal(set("a", 0, 0, from: 0, to: 5_000, reps: 0)))
        let p = WorkoutPlan.progressOf(plan(), [set("a", 0, 0, from: 0, to: 1_000), set("b", 0, 1, from: 0, to: 60_000)])
        #expect(p == SessionProgress(done: 2, short: 1, planned: 10))
    }

    @Test func finishedSessionWords() {
        let nb = "\u{00a0}"
        #expect(WorkoutPlan.earlyText(SessionProgress(done: 9, short: 0, planned: 12)) == "Ended\(nb)early · 9\(nb)of\(nb)12\(nb)sets")
        #expect(WorkoutPlan.emptyText(SessionProgress(done: 0, short: 0, planned: 12)) == "Nothing\(nb)lifted")
        #expect(WorkoutPlan.emptyText(SessionProgress(done: 1, short: 1, planned: 12)) == "Nothing\(nb)lifted · 1\(nb)set\(nb)too\(nb)quick")
        #expect(WorkoutPlan.emptyText(SessionProgress(done: 3, short: 3, planned: 12)) == "Nothing\(nb)lifted · 3\(nb)sets\(nb)too\(nb)quick")
        #expect(WorkoutPlan.shortText(SessionProgress(done: 4, short: 1, planned: 4)) == "1 set timed short")
        #expect(WorkoutPlan.shortText(SessionProgress(done: 4, short: 2, planned: 4)) == "2 sets timed short")
    }

    @Test func emptyAndEndedEarly() {
        #expect(!WorkoutPlan.emptySession(nil))
        #expect(WorkoutPlan.emptySession(SessionProgress(done: 0, short: 0, planned: 4)))
        #expect(WorkoutPlan.emptySession(SessionProgress(done: 3, short: 3, planned: 4)))
        #expect(!WorkoutPlan.emptySession(SessionProgress(done: 3, short: 2, planned: 4)))
        #expect(!WorkoutPlan.endedEarly(nil))
        #expect(!WorkoutPlan.endedEarly(SessionProgress(done: 0, short: 0, planned: 0)))
        #expect(WorkoutPlan.endedEarly(SessionProgress(done: 3, short: 0, planned: 4)))
        #expect(!WorkoutPlan.endedEarly(SessionProgress(done: 5, short: 0, planned: 4)))
    }
}

private extension SetRecord {
    func with(kg: Double) -> SetRecord {
        var s = self
        s.weightKg = kg
        return s
    }
}
