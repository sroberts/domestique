import Foundation
import Testing

@testable import DomestiqueCore

/// A fixed zone, so the tests read the same anywhere.
private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/London")!
    return c
}()

private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ m: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: m))!
}

private func live(_ phase: SessionLiveState.Phase, endsAt: Date? = nil, bpm: Int? = nil) -> SessionLiveState {
    SessionLiveState(
        sessionID: "sess-1", title: "Lower A", exerciseName: "Squat", setIndex: 2, setCount: 4, targetText: "6 × 100 kg",
        phase: phase, restEndsAt: endsAt, bpm: bpm)
}

@Suite struct DeviceNoticesRestTests {
    let now = at(2026, 12, 23, 18)

    @Test func restingSchedulesAtRestEnd() {
        let end = now.addingTimeInterval(90)
        #expect(DeviceNotices.rest(live(.resting, endsAt: end), now: now)
            == .schedule(id: "rest.sess-1", at: end, title: "Rest's over", body: "Squat. Set 3 of 4. 6 × 100 kg."))
    }

    @Test func liftingCancels() {
        #expect(DeviceNotices.rest(live(.working), now: now) == .cancel(id: "rest.sess-1"))
    }

    @Test func restAlmostOverCancels() {
        // Too close to call: the screen's own chime gets there first.
        #expect(DeviceNotices.rest(live(.resting, endsAt: now.addingTimeInterval(4)), now: now) == .cancel(id: "rest.sess-1"))
        #expect(DeviceNotices.rest(live(.resting, endsAt: now.addingTimeInterval(-30)), now: now) == .cancel(id: "rest.sess-1"))
        #expect(DeviceNotices.rest(live(.resting), now: now) == .cancel(id: "rest.sess-1"))
    }

    @Test func bodySkipsEmptyParts() {
        var s = live(.resting)
        s.targetText = ""
        #expect(DeviceNotices.restBody(s) == "Squat. Set 3 of 4.")
    }

    @Test func trackerIgnoresHeartRateTicks() {
        var t = DeviceNotices.RestTracker()
        let end = now.addingTimeInterval(120)
        #expect(t.next(live(.resting, endsAt: end, bpm: 120), now: now) != nil)
        #expect(t.next(live(.resting, endsAt: end, bpm: 118), now: now.addingTimeInterval(1)) == nil)
        // Add 30 s: a new time.
        #expect(t.next(live(.resting, endsAt: end.addingTimeInterval(30)), now: now) != nil)
        #expect(t.next(live(.working), now: now) == .cancel(id: "rest.sess-1"))
        #expect(t.next(live(.working, bpm: 140), now: now) == nil)
    }

    @Test func trackerResetSaysAgain() {
        var t = DeviceNotices.RestTracker()
        #expect(t.next(live(.working), now: now) == .cancel(id: "rest.sess-1"))
        t.reset()
        #expect(t.next(live(.working), now: now) == .cancel(id: "rest.sess-1"))
    }
}

@Suite struct DeviceNoticesBedtimeTests {
    @Test(arguments: [
        (at(2026, 12, 23, 21), "2026-12-23"),
        (at(2026, 12, 24, 3, 59), "2026-12-23"),
        (at(2026, 12, 24, 4), "2026-12-24"),
        (at(2026, 12, 24, 16), "2026-12-24"),
    ])
    func eveningRunsPastMidnight(now: Date, want: String) {
        #expect(DeviceNotices.evening(now, calendar: cal) == want)
    }

    @Test func clockReadsAgainstTheEvening() {
        #expect(DeviceNotices.clock("22:40", evening: "2026-12-23", calendar: cal) == at(2026, 12, 23, 22, 40))
        #expect(DeviceNotices.clock("00:15", evening: "2026-12-23", calendar: cal) == at(2026, 12, 24, 0, 15))
        #expect(DeviceNotices.clock("12:00", evening: "2026-12-31", calendar: cal) == at(2026, 12, 31, 12))
        #expect(DeviceNotices.clock("00:30", evening: "2026-12-31", calendar: cal) == at(2027, 1, 1, 0, 30))
    }

    @Test(arguments: ["", "2240", "25:00", "22:60", "ab:cd"])
    func clockRefusesNonsense(_ s: String) {
        #expect(DeviceNotices.clock(s, evening: "2026-12-23", calendar: cal) == nil)
        #expect(DeviceNotices.clock("22:40", evening: "23-12", calendar: cal) == nil)
    }

    @Test func bedtimeGoesHalfAnHourBefore() throws {
        let b = try Fixture.decode(Bedtime.self, "bedtime")
        // Bed by 21:15 on the 23rd.
        #expect(DeviceNotices.bedtimeAt(b, now: at(2026, 12, 23, 18), calendar: cal) == at(2026, 12, 23, 20, 45))
        #expect(DeviceNotices.bedtimeAt(b, now: at(2026, 12, 23, 20, 44), calendar: cal) == at(2026, 12, 23, 20, 45))
        #expect(DeviceNotices.bedtimeAt(b, now: at(2026, 12, 23, 20, 45), calendar: cal) == nil)
        #expect(DeviceNotices.bedtimeAt(b, now: at(2026, 12, 23, 18), lead: 0, calendar: cal) == at(2026, 12, 23, 21, 15))
        let text = DeviceNotices.bedtimeText(b)
        #expect(text.title == "Bed by 21:15")
        #expect(text.body == "7h 30 short this week.")
    }
}

@Suite struct DeviceNoticesCallTests {
    // The fixture: the 23rd, recovery scored that day, "Train, but hold the weights".
    func today() throws -> Today { try Fixture.decode(Today.self, "today") }

    @Test func dueInTheMorningOnce() throws {
        let t = try today()
        #expect(DeviceNotices.callDue(t, now: at(2026, 12, 23, 7), lastSent: nil, calendar: cal))
        #expect(DeviceNotices.callDue(t, now: at(2026, 12, 23, 7), lastSent: "2026-12-22", calendar: cal))
        #expect(!DeviceNotices.callDue(t, now: at(2026, 12, 23, 7), lastSent: "2026-12-23", calendar: cal))
        #expect(DeviceNotices.callText(t) == (title: "Today's call", body: "Train, but hold the weights"))
    }

    @Test(arguments: [4, 12, 18])
    func notOutsideTheMorning(hour: Int) throws {
        #expect(!DeviceNotices.callDue(try today(), now: at(2026, 12, 23, hour), lastSent: nil, calendar: cal))
    }

    @Test func waitsForTheCall() throws {
        var t = try today()
        t.readiness.pending = true
        #expect(!DeviceNotices.callDue(t, now: at(2026, 12, 23, 7), lastSent: nil, calendar: cal))
        t.readiness.pending = nil
        t.recovery?.date = "2026-12-22"
        #expect(!DeviceNotices.callDue(t, now: at(2026, 12, 23, 7), lastSent: nil, calendar: cal))
        t.recovery = nil
        #expect(!DeviceNotices.callDue(t, now: at(2026, 12, 23, 7), lastSent: nil, calendar: cal))
    }

    @Test func notForAnotherDay() throws {
        #expect(!DeviceNotices.callDue(try today(), now: at(2026, 12, 24, 7), lastSent: nil, calendar: cal))
    }
}

@Suite struct RecoveryLineTests {
    let snap = WidgetSnapshot(
        date: "2026-12-23", readinessLevel: .hold, readinessTitle: "Train, but hold the weights", recoveryScore: 35,
        hrvMs: 60.9, restingHR: 59, updatedAt: Date(timeIntervalSince1970: 0))

    @Test func saysTheDay() {
        #expect(DeviceNotices.recoveryLine(snap, today: "2026-12-23")
            == "Recovery 35%, HRV 61 ms, resting heart rate 59. Train, but hold the weights.")
    }

    @Test func notScoredYet() {
        var s = snap
        s.recoveryScore = nil
        #expect(DeviceNotices.recoveryLine(s, today: "2026-12-23")
            == "Whoop hasn't scored today's recovery yet. Train, but hold the weights.")
    }

    @Test func nothingForToday() {
        let none = "Nothing for today yet. Open Domestique once it can reach the server."
        #expect(DeviceNotices.recoveryLine(snap, today: "2026-12-24") == none)
        #expect(DeviceNotices.recoveryLine(nil, today: "2026-12-23") == none)
    }
}
