import Foundation
import Testing

@testable import DomestiqueCore

@Suite struct WidgetContentTests {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }

    /// 2026-01-05 09:00 in London.
    static let morning = Date(timeIntervalSince1970: 1_767_603_600)

    static func snapshot(
        date: String = "2026-01-05", score: Int? = 72, title: String = "Go hard today", plan: String? = "Lower A",
        kind: WidgetSnapshot.PlanKind = .strength
    ) -> WidgetSnapshot {
        WidgetSnapshot(
            date: date, readinessLevel: .push, readinessTitle: title, recoveryScore: score, hrvMs: 61.6, restingHR: 48,
            planTitle: plan, planKind: kind, updatedAt: morning)
    }

    @Test func noSnapshotAsksToOpenTheApp() {
        let c = WidgetContent(snapshot: nil, now: Self.morning, calendar: Self.calendar)
        #expect(c.freshness == .none)
        #expect(c.verdict == "Open Domestique")
        #expect(c.planTitle == "Open Domestique")
        #expect(c.recoveryScore == nil)
        #expect(c.inlineText == "Open Domestique")
        #expect(c.readinessAccessibility == "Open Domestique")
        #expect(c.route == .today)
    }

    @Test func todaysSnapshotShowsTheCallAndThePlan() {
        let c = WidgetContent(snapshot: Self.snapshot(), now: Self.morning, calendar: Self.calendar)
        #expect(c.freshness == .today)
        #expect(c.recoveryScore == 72)
        #expect(c.scoreText == "72%")
        #expect(c.verdict == "Go hard today")
        #expect(c.dayLabel == "Mon 5 Jan")
        #expect(c.planLabel == "Lift")
        #expect(c.planTitle == "Lower A")
        #expect(c.hrvText == "62 ms")
        #expect(c.restingHRText == "48 bpm")
        #expect(c.inlineText == "72% · Lower A")
        #expect(c.readinessAccessibility == "Recovery 72%, green. Go hard today. Today: Lower A.")
        #expect(c.planAccessibility == "Today: lift, Lower A.")
    }

    @Test func anUnscoredRestDay() {
        let c = WidgetContent(
            snapshot: Self.snapshot(score: nil, title: "Rest day", plan: nil, kind: .rest), now: Self.morning,
            calendar: Self.calendar)
        #expect(c.scoreText == "–")
        #expect(c.planLabel == "Rest")
        #expect(c.planTitle == "Rest day")
        #expect(c.inlineText == "Rest day")
        #expect(c.readinessAccessibility == "Recovery not scored yet. Rest day. Today: Rest day.")
        #expect(c.planAccessibility == "Today: rest day.")
    }

    @Test func aRideWithoutAName() {
        let c = WidgetContent(snapshot: Self.snapshot(score: 20, plan: " ", kind: .ride), now: Self.morning, calendar: Self.calendar)
        #expect(c.planTitle == "Ride")
        #expect(c.planLabel == "Ride")
        #expect(c.readinessAccessibility.hasPrefix("Recovery 20%, red."))
    }

    @Test func yesterdaysSnapshotIsNotShownAsToday() {
        let c = WidgetContent(snapshot: Self.snapshot(date: "2026-01-04"), now: Self.morning, calendar: Self.calendar)
        #expect(c.freshness == .earlier)
        #expect(c.recoveryScore == nil)
        #expect(c.verdict == "Open Domestique for today's call")
        #expect(c.planTitle == "Open Domestique for today's plan")
        #expect(c.dayLabel == "Sun 4 Jan")
        #expect(c.inlineText == "Open Domestique")
    }

    @Test(arguments: [(100, "green"), (67, "green"), (66, "amber"), (34, "amber"), (33, "red"), (0, "red")])
    func bands(_ score: Int, _ word: String) {
        #expect(WidgetContent.band(score) == word)
    }

    @Test func theTimelineTurnsOverAtLocalMidnight() {
        let next = WidgetContent.nextDay(after: Self.morning, calendar: Self.calendar)
        #expect(next == Date(timeIntervalSince1970: 1_767_657_600)) // 2026-01-06 00:00 London
    }
}

@Suite struct LiveUpdateGateTests {
    static func state(bpm: Int? = 120, set: Int = 0, phase: SessionLiveState.Phase = .working) -> SessionLiveState {
        SessionLiveState(
            sessionID: "s1", title: "Lower A", exerciseName: "Squat", setIndex: set, setCount: 3, targetText: "5 × 100 kg",
            phase: phase, bpm: bpm)
    }

    static let t0 = Date(timeIntervalSince1970: 1_000)

    @Test func theFirstStateGoesAtOnce() {
        #expect(LiveUpdateGate().decide(Self.state(), now: Self.t0) == .send)
    }

    @Test func anUnchangedStateIsSkipped() {
        var g = LiveUpdateGate()
        g.sent(Self.state(), at: Self.t0)
        #expect(g.decide(Self.state(), now: Self.t0.addingTimeInterval(30)) == .skip)
    }

    @Test func aStepGoesAtOnceEvenRightAfterAnUpdate() {
        var g = LiveUpdateGate()
        g.sent(Self.state(), at: Self.t0)
        #expect(g.decide(Self.state(bpm: 131, set: 1, phase: .resting), now: Self.t0.addingTimeInterval(1)) == .send)
    }

    @Test func heartRateAloneWaitsItsTurn() {
        var g = LiveUpdateGate(heartRateEvery: 10)
        g.sent(Self.state(), at: Self.t0)
        #expect(g.decide(Self.state(bpm: 125), now: Self.t0.addingTimeInterval(3)) == .wait(until: Self.t0.addingTimeInterval(10)))
        #expect(g.decide(Self.state(bpm: 125), now: Self.t0.addingTimeInterval(10)) == .send)
        #expect(g.decide(Self.state(bpm: nil), now: Self.t0.addingTimeInterval(4)) == .wait(until: Self.t0.addingTimeInterval(10)))
    }

    @Test func resetStartsTheNextSessionFresh() {
        var g = LiveUpdateGate()
        g.sent(Self.state(), at: Self.t0)
        g.reset()
        #expect(g.lastSent == nil)
        #expect(g.decide(Self.state(), now: Self.t0) == .send)
    }

    @Test func allSetsInDecodesWhenMissing() throws {
        let json = #"{"session_id":"s1","title":"Lower A","exercise_name":"Squat","set_index":0,"set_count":3,"target_text":"5 × 100 kg","phase":"working"}"#
        let s = try JSONDecoder().decode(SessionLiveState.self, from: Data(json.utf8))
        #expect(s.allSetsIn == false)
        #expect(s.bpm == nil)
        var done = s
        done.allSetsIn = true
        #expect(try JSONDecoder().decode(SessionLiveState.self, from: JSONEncoder().encode(done)).allSetsIn)
    }
}
