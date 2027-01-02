import Foundation
import Testing

@testable import DomestiqueCore

// web/test/groups.test.ts, case for case.
@Suite struct GroupsTests {
    let groups = [
        GroupLabel(key: .legs, label: "Legs"),
        GroupLabel(key: .posterior, label: "Posterior chain"),
        GroupLabel(key: .push, label: "Push"),
        GroupLabel(key: .pull, label: "Pull"),
        GroupLabel(key: .core, label: "Core"),
    ]

    @Test func sessionsSetsByGroupReadInTheGroupsOrder() {
        #expect(Groups.groupLine(["pull": 1, "legs": 7, "core": 0], groups) == "Legs 7 · Pull 1")
        #expect(Groups.groupLine([:], groups) == "")
    }

    @Test func weeksAddUpByGroup() {
        let t = MuscleTrend(
            groups: groups,
            weeks: [MuscleWeek(start: "a", sets: ["legs": 3]), MuscleWeek(start: "b", sets: ["legs": 4, "push": 2])],
            keyRides: KeyRides(afterLegDay: KeySpan(rides: 0), other: KeySpan(rides: 0))
        )
        #expect(Groups.groupTotals(t) == ["legs": 7, "push": 2])
        #expect(Groups.weeklyAvg(t, "legs") == 3.5)
        #expect(Groups.weeklyAvg(t, "legs", 1) == 4)
        #expect(Groups.weeklyAvg(t, "core") == 0)
    }

    @Test func keyRidesCompareOnlyWithARideOnEachSide() {
        let t = { (a: Int, o: Int) in
            MuscleTrend(
                groups: groups, weeks: [],
                keyRides: KeyRides(afterLegDay: KeySpan(rides: a, medianIF: a != 0 ? 0.8 : nil), other: KeySpan(rides: o, medianIF: o != 0 ? 0.88 : nil))
            )
        }
        #expect(Groups.keyLine(t(0, 4)) == "")
        #expect(Groups.keyLine(t(1, 4)) == "Threshold and VO2 max rides the day after a leg day: median IF 0.80 over 1 ride, against 0.88 over 4 rides otherwise.")
    }
}
