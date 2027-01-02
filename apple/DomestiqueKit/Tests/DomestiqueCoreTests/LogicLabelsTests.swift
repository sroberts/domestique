import Foundation
import Testing

@testable import DomestiqueCore

// templates.ts, gear.ts, export.ts, ask.ts and nudges.ts have no TS tests;
// these pin their words and helpers.
@Suite struct TemplatesTests {
    let london: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }()

    func ex(_ circuit: String? = nil) -> Exercise {
        Exercise(name: "Lift", sets: [TargetSet(reps: 5, weightKg: 50)], restSeconds: 60, circuit: circuit)
    }

    @Test func shapeCountsLiftsAndRealCircuits() {
        #expect(Templates.shapeText([]) == "0 lifts")
        #expect(Templates.shapeText([ex()]) == "1 lift")
        #expect(Templates.shapeText([ex(), ex("a"), ex("a"), ex()]) == "4 lifts · 1 circuit")
        #expect(Templates.shapeText([ex("a"), ex("a"), ex("b"), ex("b")]) == "4 lifts · 2 circuits")
        #expect(Templates.shapeText([ex("a"), ex(), ex("a")]) == "3 lifts", "a lone circuit key is no circuit")
        #expect(Templates.shapeText([ex(""), ex("")]) == "2 lifts")
    }

    @Test func refusedDeleteSaysWhenItsPlanned() {
        #expect(Templates.plannedText("this is today's plan; delete with clear_plans=1 to clear it too", calendar: london) == "It's today's plan.")
        #expect(Templates.plannedText(
            "this workout is planned for 2026-11-03, 2026-11-04; delete with clear_plans=1 to clear those plans too", calendar: london
        ) == "It's planned for Tue 3 Nov, Wed 4 Nov.")
    }
}

@Suite struct GearLogicTests {
    @Test func labelsAndLives() {
        #expect(GearLogic.kindLabel[.brakePads] == "Brake pads")
        #expect(GearLogic.kindLabel[.other] == "Other part")
        #expect(GearLogic.kindLifeKm[.chain] == 3000)
        #expect(GearLogic.kindLifeKm[.cassette] == 10000)
        #expect(GearLogic.statusLabel[.soon] == "Soon")
    }

    @Test func idsArePrefixedHex() {
        let id = GearLogic.newID("b_")
        #expect(id.hasPrefix("b_") && id.count == 20)
        #expect(id.dropFirst(2).allSatisfy { $0.isHexDigit && !$0.isUppercase })
        #expect(id != GearLogic.newID("b_"))
    }

    @Test func kilometresAndDates() {
        #expect(GearLogic.kmWhole(3_120_400) == "3,120")
        #expect(GearLogic.kmWhole(499) == "0")
        #expect(GearLogic.kmWhole(500) == "1")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        // BST: local midnight on 1 July is 23:00 UTC the day before.
        #expect(GearLogic.dateToMs("2026-07-01", calendar: cal) == 1_782_860_400_000)
        #expect(GearLogic.msToDate(1_782_860_400_000, calendar: cal) == "2026-07-01")
        #expect(GearLogic.msToDate(1_782_860_399_999, calendar: cal) == "2026-06-30")
    }
}

@Suite struct ExportItemsTests {
    @Test func sessionExportsOfferFITOnlyWithHeartRate() {
        #expect(ExportItems.sessionExports("s 1", hasHR: false) == [
            ExportItem(href: "/v1/sessions/s%201/export?format=csv", label: "Sets as CSV", hint: "Reps, weight and times"),
        ])
        #expect(ExportItems.sessionExports("s1", hasHR: true).map(\.label) == ["Sets as CSV", "FIT file"])
        #expect(ExportItems.sessionExports("s1", hasHR: true)[1].hint == "Heart rate, a lap per set")
    }

    @Test func rangeURL() {
        #expect(ExportItems.rangeURL("2026-01-01", "2026-03-31", .originals) == "/v1/export?from=2026-01-01&to=2026-03-31&files=originals")
    }

    @Test func activityExportsFromTheFixture() throws {
        let url = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        let decoder = JSONDecoder()
        let details = files.filter { $0.lastPathComponent.hasPrefix("activity") }.compactMap {
            try? decoder.decode(ActivityDetail.self, from: Data(contentsOf: $0))
        }
        try #require(!details.isEmpty)
        #expect(details.flatMap(ExportItems.activityExports).contains { $0.hint == "TCX, as imported" })
        for d in details {
            let items = ExportItems.activityExports(d)
            let id = ExportItems.enc(d.activity.id)
            #expect(items.contains { $0.href == "/v1/activities/\(id)/export?format=fit" } == !d.stream.t.isEmpty)
            let originals = d.sources.filter { !($0.rawSHA256 ?? "").isEmpty }
            #expect(items.filter { $0.label.hasPrefix("Original from ") }.count == originals.count)
            for s in originals {
                let item = items.first { $0.href == "/v1/sources/\(ExportItems.enc(s.id))/raw" }
                #expect(item?.label == "Original from \(Format.sourceLabel[s.source] ?? s.source)")
                #expect(item?.hint.hasSuffix(", as imported") == true)
            }
        }
    }

    @Test func encodesAsEncodeURIComponent() {
        #expect(ExportItems.enc("a b/c?d#e&f+g") == "a%20b%2Fc%3Fd%23e%26f%2Bg")
        #expect(ExportItems.enc("!'()*-._~") == "!'()*-._~")
    }
}

@Suite struct AskHistoryTests {
    @Test func toolsReadInWords() {
        #expect(AskHistory.lookedAt(["get_today", "get_training_load", "list_templates"]) == "today, training load, workouts")
        #expect(AskHistory.lookedAt(["get_power_curve", "search_notes_text"]) == "power curve, search notes text")
        #expect(AskHistory.lookedAt([]) == "")
    }

    @Test func followUpCarriesTheLastFourTurns() {
        let turns = (1...6).map { Turn(question: "q\($0)", answer: "a\($0)", tools: [], checked: true) }
        let r = AskHistory.request("next", turns)
        #expect(r.question == "next")
        #expect(r.history == (3...6).map { AskTurn(question: "q\($0)", answer: "a\($0)") })
        #expect(AskHistory.request("first", []).history.isEmpty)
    }
}

@Suite struct NudgesTests {
    @Test func settingsListsTheNudgesInOrder() {
        #expect(Nudges.all.map(\.key) == [.call, .bedtime, .checkin, .evening])
        #expect(Nudges.all.map(\.label) == ["Today's call", "Bedtime", "Ride check-in", "Evening log"])
        var n = NotificationSettings(call: false, bedtime: false, checkin: false, evening: false, eveningAt: "21:00")
        n[keyPath: Nudges.Key.evening.keyPath] = true
        #expect(n.evening && !n.call)
    }
}
