import Foundation
import Testing

@testable import DomestiqueCore

// WorkoutEdit.svelte's editing rules have no TS tests; these work them by hand.
@Suite struct WorkoutDraftTests {
    /// Squat 2 × 5, circuit a (swing, push-up) 3 rounds with 90 s between
    /// rounds, curl 2 × 10.
    func template() -> Template {
        Template(id: "t1", name: "Upper A", exercises: [
            Exercise(name: "Squat", sets: [TargetSet(reps: 5, weightKg: 100), TargetSet(reps: 5, weightKg: 100)], restSeconds: 120),
            Exercise(name: "Swing", sets: Array(repeating: TargetSet(reps: 15, weightKg: 24), count: 3), restSeconds: 0, circuit: "a"),
            Exercise(name: "Push-up", sets: Array(repeating: TargetSet(reps: 12, weightKg: 0), count: 3), restSeconds: 90, circuit: "a"),
            Exercise(name: "Curl", sets: [TargetSet(reps: 10, weightKg: 12.5), TargetSet(reps: 10, weightKg: 12.5)], restSeconds: 60),
        ], updatedAt: 1)
    }

    @Test func roundTripsATemplate() {
        let d = WorkoutDraft(template())
        let t = d.template(id: "t1")
        #expect(t.exercises == template().exercises)
        #expect(t.name == "Upper A")
        #expect(d.exercises[3].sets[0].weight == "12.5")
        #expect(d.exercises[2].sets[0].weight == "")
    }

    @Test func aCopyIsNamedSo() {
        #expect(WorkoutDraft(template(), copy: true).name == "Upper A copy")
    }

    @Test func aNewDraftHasOneBlankExercise() {
        let d = WorkoutDraft()
        #expect(d.exercises.count == 1)
        #expect(d.exercises[0].sets.map(\.reps) == ["8", "8", "8"])
        #expect(d.exercises[0].fresh)
        #expect(d.exercises[0].rest == 120)
    }

    @Test func parsesRepsAndWeights() {
        #expect(WorkoutDraft.parseReps("8") == 8)
        #expect(WorkoutDraft.parseReps(" 100 ") == 100)
        #expect(WorkoutDraft.parseReps("0") == nil)
        #expect(WorkoutDraft.parseReps("101") == nil)
        #expect(WorkoutDraft.parseReps("8.5") == nil)
        #expect(WorkoutDraft.parseWeight("") == 0)
        #expect(WorkoutDraft.parseWeight("BW") == 0)
        #expect(WorkoutDraft.parseWeight("102,5") == 102.5)
        #expect(WorkoutDraft.parseWeight("10.25") == 10.25)
        #expect(WorkoutDraft.parseWeight("10.3") == nil)
        #expect(WorkoutDraft.parseWeight("1001") == nil)
        #expect(WorkoutDraft.parseWeight("ten") == nil)
        #expect(WorkoutDraft.parseWeight("1.") == nil)
        #expect(WorkoutDraft.weightError("1001") == "Weight must be 1000 kg or less.")
        #expect(WorkoutDraft.weightError("10.3") == "Use steps of 0.25 kg.")
        #expect(WorkoutDraft.weightError("ten") == "Enter kg, or leave empty for bodyweight.")
    }

    @Test func restText() {
        #expect(WorkoutDraft.restText(120) == "2 min")
        #expect(WorkoutDraft.restText(90) == "1 min 30 s")
        #expect(WorkoutDraft.restText(45) == "45 s")
    }

    @Test func validatesInFormOrder() {
        var d = WorkoutDraft()
        d.exercises[0].sets[1].reps = "x"
        d.exercises[0].sets[2].weight = "10.3"
        let errors = d.validate()
        let e = d.exercises[0]
        #expect(errors.map(\.field) == [
            .name, .exerciseName(e.id), .reps(exercise: e.id, set: e.sets[1].id), .weight(exercise: e.id, set: e.sets[2].id),
        ])
        #expect(d.fieldName(errors[2].field) == "Exercise 1, set 2 reps")
        d.exercises = []
        #expect(d.validate().map(\.field) == [.name, .exercises])
    }

    @Test func summarisesAClosedExercise() {
        let d = WorkoutDraft(template())
        #expect(d.summary(0) == "2 sets of 5 × 100 kg · 2 min rest")
        #expect(d.summary(1) == "15 × 24 kg each round")
        #expect(d.summary(2) == "12 × BW each round")
        #expect(d.position(2) == "A2")
        #expect(d.position(3) == "4")
    }

    @Test func setOneSpeaksForAllWhileTheyMatch() {
        var d = WorkoutDraft(template())
        d.setField(0, set: 0, .weight, "105")
        #expect(d.exercises[0].sets.map(\.weight) == ["105", "105"])
        d.setField(0, set: 1, .weight, "110")
        d.setField(0, set: 0, .weight, "100")
        #expect(d.exercises[0].sets.map(\.weight) == ["100", "110"])
    }

    @Test func linkingTakesTheCircuitsRounds() throws {
        var d = WorkoutDraft(template())
        // Curl joins circuit A after Push-up: three rounds, and the round
        // rest moves to the new end.
        let linked = d.linkNext(2)
        let msg = try #require(linked)
        #expect(msg == "Push-up and Curl linked in circuit A, 3 rounds. Curl now 3 rounds, to match.")
        #expect(d.circuits.count == 1)
        #expect(d.circuits[0].start == 1 && d.circuits[0].end == 4)
        #expect(d.exercises[3].sets.count == 3)
        #expect(d.exercises[2].rest == 0)
        #expect(d.exercises[3].rest == 90)
    }

    @Test func unlinkingSplitsAndDissolves() {
        var d = WorkoutDraft(template())
        let msg = d.unlink(1)
        #expect(msg == "Unlinked Swing from Push-up.")
        // A circuit of one is straight sets, with a real rest.
        #expect(d.circuits.isEmpty)
        #expect(d.exercises[1].rest == 90)
        #expect(d.exercises[2].rest == 90)
    }

    @Test func amrapAndBackRestoresTheRounds() {
        var d = WorkoutDraft(template())
        let g = d.circuits[0]
        _ = d.setAmrap(g, true)
        #expect(d.exercises[1].sets.count == 1)
        #expect(d.exercises[1].amrap && d.exercises[2].amrap)
        _ = d.stepCap(d.circuits[0], 1)
        #expect(d.exercises[1].cap == 180)
        #expect(d.template(id: "t1").exercises[1].capSeconds == 180)
        _ = d.setAmrap(d.circuits[0], false)
        #expect(d.exercises[1].sets.count == 3)
        #expect(d.exercises[1].cap == 0)
    }

    @Test func capsStepThroughTheList() {
        var d = WorkoutDraft(template())
        _ = d.setAmrap(d.circuits[0], true)
        #expect(d.stepCap(d.circuits[0], -1) == nil)
        for _ in 0..<WorkoutDraft.caps.count { _ = d.stepCap(d.circuits[0], 1) }
        #expect(d.exercises[1].cap == 3600)
        #expect(d.stepCap(d.circuits[0], -1) == "Circuit A: 50 minute cap.")
    }

    @Test func movingAStraightExerciseHopsACircuit() {
        var d = WorkoutDraft(template())
        #expect(d.move(0, 1) == "Squat moved to 3 of 4.")
        #expect(d.exercises.map(\.name) == ["Swing", "Push-up", "Squat", "Curl"])
        #expect(d.circuits.count == 1)
    }

    @Test func movingInsideACircuitKeepsTheRoundRest() {
        var d = WorkoutDraft(template())
        #expect(d.move(1, 1) == "Swing moved to A2.")
        #expect(d.exercises.map(\.name) == ["Squat", "Push-up", "Swing", "Curl"])
        #expect(d.exercises[2].rest == 90)
        #expect(d.exercises[1].rest == 0)
    }

    @Test func movingOffTheEdgeLeavesTheCircuit() {
        var d = WorkoutDraft(template())
        #expect(d.move(1, -1) == "Swing moved out of circuit A.")
        // A circuit of one dissolves.
        #expect(d.circuits.isEmpty)
        #expect(d.exercises[1].rest == 120)
    }

    @Test func droppingBetweenCircuitMembersJoins() {
        var d = WorkoutDraft(template())
        // Curl dropped between Swing and Push-up.
        #expect(d.moveExercise(from: 3, to: 2) == "Curl moved into circuit A, at A2.")
        #expect(d.exercises.map(\.name) == ["Squat", "Swing", "Curl", "Push-up"])
        #expect(d.exercises[2].sets.count == 3)
        #expect(d.exercises[2].rest == 0)
        #expect(d.exercises[3].rest == 90)
    }

    @Test func droppingElsewhereIsStraightSets() {
        var d = WorkoutDraft(template())
        #expect(d.moveExercise(from: 2, to: 0) == "Push-up moved out of circuit A, to 1 of 4.")
        #expect(d.circuits.isEmpty)
        #expect(d.exercises[0].rest == 90)
        #expect(d.exercises[2].rest == 120)
        #expect(d.moveExercise(from: 0, to: 1) == nil)
    }

    @Test func removeAndUndoPutsLinksBack() throws {
        var d = WorkoutDraft(template())
        let before = d.exercises
        let removed = d.remove(2)
        let r = try #require(removed)
        #expect(r.label == "Push-up")
        #expect(d.circuits.isEmpty)
        d.undo(r)
        #expect(d.exercises == before)
    }

    @Test func pickingAKnownNameFillsAFreshExercise() throws {
        var d = WorkoutDraft()
        d.exercises[0].name = "squat"
        let sug = [try JSONDecoder().decode(ExerciseSuggestion.self, from: Data(#"{"name":"Squat","sets":[{"reps":5,"weight_kg":100}],"rest_seconds":180,"last_at":5}"#.utf8))]
        #expect(d.pickName(0, from: sug) == "Filled in from last time: 1 × 5 at 100 kg.")
        #expect(d.exercises[0].rest == 180)
        #expect(d.exercises[0].sets.map(\.weight) == ["100"])
        #expect(d.pickName(0, from: sug) == nil)
    }

    @Test func fillingFromTextReplacesEmptyExercises() {
        var d = WorkoutDraft()
        let parsed = ParsedTemplateStub.make()
        let ids = d.fill(from: parsed)
        #expect(ids.count == 1)
        #expect(d.exercises.map(\.name) == ["Squat"])
        #expect(d.name == "Legs")
    }

    @Test func snapshotIgnoresIds() {
        #expect(WorkoutDraft(template()).snapshot == WorkoutDraft(template()).snapshot)
        var d = WorkoutDraft(template())
        d.exercises[0].notes = "Belt"
        #expect(d.snapshot != WorkoutDraft(template()).snapshot)
    }
}

private enum ParsedTemplateStub {
    static func make() -> ParsedTemplate {
        // swiftlint:disable:next force_try
        try! JSONDecoder().decode(ParsedTemplate.self, from: Data(#"{"name":"Legs","exercises":[{"name":"Squat","sets":[{"reps":5,"weight_kg":100}],"rest_seconds":120}]}"#.utf8))
    }
}
