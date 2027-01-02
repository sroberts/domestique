import Foundation
import Testing

@testable import DomestiqueCore

// format.ts has no TS tests; the expected values are what format.ts gives
// under Node with TZ=Europe/London.
@Suite struct FormatTests {
    let london: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }()

    func utc(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Int64 {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return Int64(c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!.timeIntervalSince1970 * 1000)
    }

    @Test func javaScriptRoundingGoesUpAtTheHalf() {
        #expect(Format.jsRound(2.5) == 3)
        #expect(Format.jsRound(-2.5) == -2)
        #expect(Format.jsRound(-1.5) == -1)
        #expect(Format.jsRound(0.49999999999999994) == 0)
        #expect(Format.jsRound(-0.3).sign == .minus)
    }

    @Test func toFixedRoundsTheExactValue() {
        #expect(Format.fixed(0.25, 1) == "0.3")
        #expect(Format.fixed(1.005, 2) == "1.00")
        #expect(Format.fixed(1.05, 1) == "1.1")
        #expect(Format.fixed(12.35, 1) == "12.3")
        #expect(Format.fixed(9.96, 1) == "10.0")
        #expect(Format.fixed(99.5, 0) == "100")
        #expect(Format.fixed(-0.04, 1) == "-0.0")
        #expect(Format.fixed(-1.25, 1) == "-1.3")
        #expect(Format.fixed(3, 2) == "3.00")
        #expect(Format.fixed(.nan, 1) == "NaN")
        #expect(Format.numberText(1.5) == "1.5")
        #expect(Format.numberText(10) == "10")
        #expect(Format.numberText(-0.0) == "0")
    }

    @Test(arguments: [
        (0.0, "BW"), (100, "100"), (102.5, "102.5"), (102.25, "102.3"), (0.25, "0.3"), (1.05, "1.1"), (12.35, "12.3"), (-2.5, "-2.5"),
    ])
    func weight(kg: Double, text: String) {
        #expect(Format.weight(kg) == text)
    }

    @Test func setsAndRounds() {
        #expect(Format.setText(6, 100) == "6 × 100 kg")
        #expect(Format.setText(6, 0) == "6 × BW")
        #expect(Format.setText(1, 22.5) == "1 × 22.5 kg")
        #expect(Format.roundsText(0) == "0 rounds")
        #expect(Format.roundsText(1) == "1 round")
        #expect(Format.roundsText(4) == "4 rounds")
    }

    @Test(arguments: [
        (0.0, "0:00"), (59.9, "0:59"), (61, "1:01"), (600, "10:00"), (3599, "59:59"), (3600, "1:00:00"), (3725, "1:02:05"), (-5, "0:00"),
    ])
    func clock(seconds: Double, text: String) {
        #expect(Format.clock(seconds) == text)
    }

    @Test(arguments: [
        (0.0, "0 min"), (29, "0 min"), (30, "1 min"), (2880, "48 min"), (3599, "1h 00"), (3600, "1h 00"), (29340, "8h 09"),
        (-2880, "48 min"), (89, "1 min"),
    ])
    func hm(seconds: Double, text: String) {
        #expect(Format.hm(seconds) == text)
    }

    @Test(arguments: [
        (0.0, "0 min"), (29, "0 min"), (30, "1 min"), (2760, "46 min"), (3600, "1 h 0 min"), (4320, "1 h 12 min"),
        (-90, "-1 min"), (-150, "-2 min"),
    ])
    func duration(seconds: Double, text: String) {
        #expect(Format.duration(seconds) == text)
    }

    @Test(arguments: [
        (1, "1 s"), (45, "45 s"), (60, "1 min"), (65, "1:05"), (300, "5 min"), (3599, "59:59"), (3600, "1 h"), (5400, "1 h 30"),
        (7200, "2 h"), (3630, "1 h 1"), (3690, "1 h 2"),
    ])
    func dur(seconds: Int, text: String) {
        #expect(Format.dur(seconds) == text)
    }

    @Test func intOverloadsMatchTheDoubleOnes() {
        #expect(Format.clock(3725) == "1:02:05")
        #expect(Format.hm(29340) == "8h 09")
        #expect(Format.duration(4320) == "1 h 12 min")
    }

    @Test func daysAndTimesInTheDevicesZone() {
        #expect(Format.day(utc(2026, 11, 3, 12), calendar: london) == "Tue 3 Nov")
        // British Summer Time: 23:30 UTC is the next day in London.
        #expect(Format.day(utc(2026, 6, 30, 23, 30), calendar: london) == "Wed 1 Jul")
        #expect(Format.time(utc(2026, 11, 3, 6, 12), calendar: london) == "06:12")
        #expect(Format.time(utc(2026, 6, 30, 23, 30), calendar: london) == "00:30")
        #expect(Format.time(utc(2026, 1, 1, 0, 5), calendar: london) == "00:05")
    }

    @Test func septemberIsAppleICUsAbbreviation() {
        // Node's ICU writes "Sept"; WebKit and Foundation on Apple systems write "Sep".
        #expect(Format.day(utc(2026, 9, 1, 12), calendar: london) == "Tue 1 Sep")
    }

    @Test func relativeDays() {
        let now = Date(timeIntervalSince1970: Double(utc(2026, 11, 14, 15)) / 1000)
        #expect(Format.relDay(utc(2026, 11, 14, 0, 1), now: now, calendar: london) == "Today")
        #expect(Format.relDay(utc(2026, 11, 13, 23, 59), now: now, calendar: london) == "Yesterday")
        #expect(Format.relDay(utc(2026, 10, 31, 9), now: now, calendar: london) == "Sat 31 Oct")
        // Across the clocks going back (25 Oct 2026), still one day apart.
        let after = Date(timeIntervalSince1970: Double(utc(2026, 10, 26, 9)) / 1000)
        #expect(Format.relDay(utc(2026, 10, 25, 9), now: after, calendar: london) == "Yesterday")
    }

    @Test(arguments: [
        (0.0, "0"), (999, "999"), (1000, "1,000"), (3120.4, "3,120"), (1_234_567.5, "1,234,568"), (-1234.5, "-1,234"), (-0.3, "-0"),
        (2.5, "3"), (-2.5, "-2"),
    ])
    func thousands(n: Double, text: String) {
        #expect(Format.thousands(n) == text)
    }

    @Test(arguments: [
        (0.0, "0.0"), (42195, "42.2"), (99949, "99.9"), (99950, "100.0"), (100_000, "100"), (123_456, "123"), (25, "0.0"), (75, "0.1"),
    ])
    func km(metres: Double, text: String) {
        #expect(Format.km(metres) == text)
    }

    @Test func bandsLabelsAndGroups() {
        #expect([100.0, 67, 66, 34, 33, 0].map(Format.recoveryBand) == ["green", "green", "yellow", "yellow", "red", "red"])
        #expect(Format.sportLabel["virtual_ride"] == "Indoor ride")
        #expect(Format.sportLabel["other"] == "Workout")
        #expect(Format.sourceLabel["app"] == "Domestique")
        #expect(Format.sourceLabel["watch"] == "Folder")
        #expect(["ride", "virtual_ride", "strength", "run"].map(Format.sportGroup) == [.ride, .ride, .strength, .other])
    }
}
