import Foundation
import Testing

@testable import DomestiqueCore

// web/test/rides.test.ts, case for case.
@Suite struct RidesTests {
    func plan(_ kind: RideKind, _ min: Int, _ intensity: RideIntensity, _ tss: Int) -> RidePlan {
        RidePlan(date: "2026-11-14", name: "Ride", kind: kind, durationMin: min, tss: tss, intensity: intensity)
    }

    @Test func rideReadsAsKindLengthIntensityAndTarget() {
        #expect(Rides.rideMeta(plan(.indoor, 90, .threshold, 95)) == "Indoor · 1 h 30 · Threshold · 95 TSS")
        #expect(Rides.rideMeta(plan(.outdoor, 45, .unset, 0)) == "Outdoor · 45 min")
        #expect(Rides.rideMeta(plan(.outdoor, 120, .vo2, 0), withKind: false) == "2 h · VO2 max")
        #expect(Rides.minutesText(185) == "3 h 05")
    }

    @Test func daysCountOnAcrossMonthsAndYears() {
        #expect(Rides.addDays("2026-11-30", 1) == "2026-12-01")
        #expect(Rides.addDays("2026-12-31", 1) == "2027-01-01")
        #expect(Rides.addDays("2026-11-13", 13) == "2026-11-26")
    }

    func form(date: String = "2026-11-14", name: String = " Zwift:  Jungle Circuit ", minutes: String = "60", tss: String = "") -> RideForm {
        RideForm(date: date, name: name, kind: .indoor, minutes: minutes, intensity: .tempo, tss: tss, notes: " ")
    }

    func problem(_ r: Rides.FormResult) -> String {
        if case .problem(let s) = r { return s }
        return ""
    }

    @Test func formBecomesAPlan() {
        #expect(Rides.formToPlan(form(), today: "2026-11-13") == .plan(RidePlan(
            date: "2026-11-14", name: "Zwift: Jungle Circuit", kind: .indoor, durationMin: 60, tss: 0, intensity: .tempo, notes: ""
        )))
        guard case .plan(let p) = Rides.formToPlan(form(tss: "70"), today: "2026-11-13") else {
            Issue.record("not a plan")
            return
        }
        #expect(p.tss == 70)
    }

    @Test func formSaysWhatIsWrong() {
        #expect(problem(Rides.formToPlan(form(date: "2026-11-12"), today: "2026-11-13")).contains("today or a day to come"))
        #expect(problem(Rides.formToPlan(form(name: "  "), today: "2026-11-13")).contains("name"))
        #expect(problem(Rides.formToPlan(form(minutes: "5"), today: "2026-11-13")).contains("10 to 600"))
        #expect(problem(Rides.formToPlan(form(minutes: "1.5"), today: "2026-11-13")).contains("10 to 600"))
        #expect(problem(Rides.formToPlan(form(tss: "lots"), today: "2026-11-13")).contains("TSS"))
    }

    @Test func spanOfPlannedRidesReadsInWords() {
        let s = PlanSpan(planned: 7, ridden: 6, asPlanned: 4, harder: 1, easier: 0, short: 1, unknown: 0)
        #expect(Rides.spanLine(s) == "4 of 7 planned rides ridden as planned; 1 harder, 1 cut short, 1 missed.")
        var one = s
        one.planned = 1; one.ridden = 1; one.asPlanned = 1; one.harder = 0; one.short = 0
        #expect(Rides.spanLine(one) == "1 of 1 planned ride ridden as planned.")
        var none = s
        none.planned = 0
        #expect(Rides.spanLine(none) == "")
    }

    @Test func timeInThePlannedZoneReadsInMinutes() {
        #expect(Rides.zoneText(zone: 4, zoneSeconds: 2040) == "34 min in zone 4.")
        #expect(Rides.zoneText(zone: 2, zoneSeconds: 5430) == "1 h 31 in zone 2.")
        #expect(Rides.zoneText(zone: nil, zoneSeconds: nil) == "")
    }

    // Beyond the TS cases: Number()'s readings and the other checks.
    @Test func formReadsNumbersAsJavaScriptDoes() {
        #expect(Rides.jsNumber("") == 0)
        #expect(Rides.jsNumber(" 60 ") == 60)
        #expect(Rides.jsNumber("1e2") == 100)
        #expect(Rides.jsNumber("0x10") == 16)
        #expect(Rides.jsNumber("0b1111") == 15)
        #expect(Rides.jsNumber("5.") == 5)
        #expect(Rides.jsNumber("nan").isNaN)
        #expect(Rides.jsNumber("inf").isNaN)
        #expect(Rides.jsNumber("0x1p3").isNaN)
        #expect(Rides.jsNumber("60 min").isNaN)
        #expect(problem(Rides.formToPlan(form(date: "14/11/2026"), today: "2026-11-13")) == "Pick a day.")
        #expect(problem(Rides.formToPlan(form(name: String(repeating: "a", count: 81)), today: "2026-11-13")) == "Keep the name under 80 characters.")
        #expect(problem(Rides.formToPlan(form(tss: "601"), today: "2026-11-13")) == "Target TSS is a whole number up to 600, or blank.")
        #expect(problem(Rides.formToPlan(form(minutes: "600"), today: "2026-11-13")) == "")
    }

    @Test func noonOfADayInTheDevicesZone() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        #expect(Rides.dateMs("2026-11-14", calendar: cal) == 1_794_657_600_000)
        #expect(Rides.intensityLabel(.unset) == "")
    }
}
