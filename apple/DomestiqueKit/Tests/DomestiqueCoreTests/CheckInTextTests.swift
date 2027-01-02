import Foundation
import Testing

@testable import DomestiqueCore

// web/test/checkin.test.ts, case for case.
@Suite struct CheckInTextTests {
    @Test func checkInReadsBackInAFewWords() {
        #expect(CheckInText.feltText(CheckIn(effort: "very_hard", legs: "heavy", plan: "cut_short", pain: "niggle", where: ["knee", "back"], fuel: "low_energy"))
            == "Very hard · legs heavy · cut short · niggle: knee, back · low energy")
        #expect(CheckInText.feltText(CheckIn(effort: "easy", legs: "fresh", pain: "none", fuel: "good")) == "Easy · legs fresh")
        #expect(CheckInText.feltText(CheckIn(legs: "dead"), session: true) == "Body dead")
        #expect(CheckInText.feltText(CheckIn(pain: "pain")) == "Pain")
    }

    @Test func onlyAnswersCountAsAnsweredASkipDoesNot() {
        #expect(!CheckInText.answered(nil))
        #expect(!CheckInText.answered(CheckIn(skipped: true)))
        #expect(CheckInText.answered(CheckIn(notes: "windy")))
        #expect(CheckInText.answered(CheckIn(effort: "hard")))
    }

    @Test func liftingSessionAsksAboutTheBody() {
        #expect(CheckInText.questionTexts([.effort, .legs], session: true).map(\.label) == ["How hard?", "Body?"])
        #expect(CheckInText.questionTexts([.legs, .fuel]).map(\.label) == ["Legs?", "Fuel?"])
    }

    @Test func promptNamesWhenAndWhat() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        let at = { (m: Int, d: Int, h: Int, min: Int) in cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min))! }
        let ms = { (d: Date) in Int64(d.timeIntervalSince1970 * 1000) }
        let now = at(11, 14, 15, 0)
        #expect(CheckInText.askText("ride", ms(at(11, 14, 7, 30)), now: now, calendar: cal) == "How was this morning's ride?")
        #expect(CheckInText.askText("virtual_ride", ms(at(11, 13, 18, 0)), now: now, calendar: cal) == "How was yesterday evening's ride?")
        #expect(CheckInText.askText("strength", ms(at(11, 13, 22, 0)), now: now, calendar: cal) == "How was last night's session?")
        #expect(CheckInText.askText("rowing", ms(at(11, 12, 9, 0)), now: now, calendar: cal) == "How was Thursday's workout?")
    }

    // Beyond the TS cases.
    @Test func unknownQuestionsAreLeftOutAndBlankAnswersDontCount() {
        #expect(CheckInText.questionTexts([.unknown("mood"), .pain]).map(\.label) == ["Anything hurting?"])
        #expect(!CheckInText.answered(CheckIn(effort: "", notes: "")))
        #expect(CheckInText.feltText(CheckIn(pain: "niggle", where: ["glute"])) == "Niggle: glute")
        #expect(CheckInText.bodyParts.count == 13)
    }
}
