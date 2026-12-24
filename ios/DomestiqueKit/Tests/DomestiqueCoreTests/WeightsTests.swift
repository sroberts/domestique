import Foundation
import Testing

@testable import DomestiqueCore

// web/test/weights.test.ts, case for case.
@Suite struct WeightsTests {
    struct Planned: PlannedSet {
        var exerciseIndex: Int
        var setIndex: Int
        var target: TargetSet
    }

    func cursor(_ phase: Phase, _ override: [Int: Double] = [:]) -> Cursor {
        Cursor(phase: phase, phaseStartedAt: 0, weightOverride: Dictionary(uniqueKeysWithValues: override.map { (String($0.key), $0.value) }))
    }

    // Squat 3 × 5 at 100 kg, then a circuit: A = row 3 × 8 at 50 kg, B = press-up 3 × 10 at bodyweight.
    func squat(_ set: Int) -> Planned { Planned(exerciseIndex: 0, setIndex: set, target: TargetSet(reps: 5, weightKg: 100)) }
    func row(_ round: Int) -> Planned { Planned(exerciseIndex: 1, setIndex: round, target: TargetSet(reps: 8, weightKg: 50)) }
    func pressUp(_ round: Int) -> Planned { Planned(exerciseIndex: 2, setIndex: round, target: TargetSet(reps: 10, weightKg: 0)) }

    @Test func straightSetsNextGoesUpAndTheRestFollow() {
        for phase in [Phase.ready, .rest] {
            var c = cursor(phase)
            let kg = Weights.stepNext(c, squat(1), 1)
            #expect(kg == 102.5, "\(phase)")
            c.weightOverride["0"] = kg!
            #expect(Weights.targetWith(squat(1), c.weightOverride) == TargetSet(reps: 5, weightKg: 102.5))
            #expect(Weights.targetWith(squat(2), c.weightOverride) == TargetSet(reps: 5, weightKg: 102.5))
            // The set records the plan's weight as its target, and the new weight as lifted.
            #expect(Weights.loggedAt(squat(1), c.weightOverride) == LoggedTarget(targetReps: 5, targetWeightKg: 100, reps: 5, weightKg: 102.5))
        }
    }

    @Test func weightOnlyChangesBeforeTheSetStarts() {
        #expect(Weights.stepNext(cursor(.active), squat(0), 1) == nil)
        #expect(Weights.stepNext(cursor(.last), squat(0), 1) == nil)
        #expect(Weights.stepNext(cursor(.ready), nil, 1) == nil)
    }

    @Test func circuitRestingAfterAChangesBAndLeavesAAlone() {
        var c = cursor(.rest, [1: 52.5])
        let kg = Weights.stepNext(c, pressUp(0), 1)
        #expect(kg == 1) // bodyweight plus 1 kg
        c.weightOverride["2"] = kg!
        #expect(Weights.targetWith(row(1), c.weightOverride).weightKg == 52.5)
        #expect(Weights.targetWith(pressUp(1), c.weightOverride).weightKg == 1)
        // Back down to bodyweight, and no further.
        c.weightOverride["2"] = Weights.stepNext(c, pressUp(0), -1)!
        #expect(c.weightOverride["2"] == 0)
        #expect(Weights.stepNext(c, pressUp(0), -1) == nil)
    }

    @Test func stepIsOneKgUnder20AndTwoAndAHalfFrom20Up() {
        #expect(Weights.weightStep(19, 1) == 1)
        #expect(Weights.weightStep(20, 1) == 2.5)
        #expect(Weights.weightStep(20, -1) == 1)
        #expect(Weights.weightStep(22.5, -1) == 2.5)
        let at = { (kg: Double, dir: Int) in Weights.stepNext(cursor(.ready, [0: kg]), squat(0), dir) }
        #expect(at(19, 1) == 20)
        #expect(at(20, -1) == 19)
        #expect(at(20, 1) == 22.5)
        #expect(at(1000, 1) == nil)
    }

    @Test func correctionCarriesUnlessNextWeightWasChosen() {
        #expect(Weights.correctionCarries(nil, 100)) // nothing chosen yet
        #expect(Weights.correctionCarries(100, 100)) // carried from an earlier change
        #expect(!Weights.correctionCarries(105, 100)) // the next set was set to 105 on purpose
    }

    @Test func changeSurvivesAReloadOnTheSavedCursor() throws {
        var c = cursor(.rest)
        c.weightOverride["0"] = Weights.stepNext(c, squat(1), 1)!
        let back = try JSONDecoder().decode(Cursor.self, from: JSONEncoder().encode(c))
        #expect(Weights.targetWith(squat(2), back.weightOverride) == TargetSet(reps: 5, weightKg: 102.5))
        #expect(Weights.stepNext(back, squat(1), 1) == 105)
    }
}
