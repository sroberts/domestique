import Foundation
import Testing

@testable import DomestiqueCore

@Suite struct RouteTests {
    // The PWA's router: path to screen.
    @Test(arguments: [
        ("/", Route.today),
        ("", .today),
        ("/activities", .activities),
        ("/activity/a_59a4778bd1bc8fb445", .activity(id: "a_59a4778bd1bc8fb445")),
        ("/activity/a1/", .activity(id: "a1")),
        ("/trends", .trends),
        ("/settings", .settings),
        ("/gear", .gear),
        ("/session/sess-1", .session(id: "sess-1")),
        ("/session/sess-1/summary", .summary(id: "sess-1")),
        ("/session/sess-1/summary/", .summary(id: "sess-1")),
        ("/workouts", .workouts),
        ("/workouts/new", .workout(id: Route.newWorkoutID)),
        ("/workouts/lower-a", .workout(id: "lower-a")),
        ("/workouts/log", .log),
        ("/ask", .ask),
        ("/sleep", .sleep),
        ("/activity/a1?source=garmin#map", .activity(id: "a1")),
        ("/nowhere", .notFound),
        ("/activity/a b", .notFound),
        ("/activity/", .notFound),
        ("/session/s1/other", .notFound),
        ("activities", .notFound),
    ])
    func parse(_ path: String, _ route: Route) {
        #expect(Route.parse(path) == route)
    }

    static let all: [Route] = [
        .today, .activities, .activity(id: "a_1"), .trends, .settings, .gear, .session(id: "s-1"), .summary(id: "s-1"),
        .workouts, .workout(id: "new"), .workout(id: "lower-a"), .ask, .sleep, .log,
    ]

    @Test(arguments: all)
    func pathAndURLRoundTrip(_ route: Route) throws {
        #expect(Route.parse(route.path) == route)
        #expect(route.url.scheme == "domestique")
        #expect(Route(url: route.url) == route)
        let coded = try JSONDecoder().decode(Route.self, from: JSONEncoder().encode(route))
        #expect(coded == route)
    }

    @Test func urls() throws {
        #expect(Route.today.url.absoluteString == "domestique://today")
        #expect(Route.summary(id: "s1").url.absoluteString == "domestique://session/s1/summary")
        #expect(Route(url: try #require(URL(string: "domestique://"))) == .today)
        #expect(Route(url: try #require(URL(string: "https://domestique.example.ts.net/activity/a1"))) == .activity(id: "a1"))
        #expect(Route(url: try #require(URL(string: "https://domestique.example.ts.net/"))) == .today)
        #expect(Route(url: try #require(URL(string: "mailto:someone@example.com"))) == nil)
        #expect(Route(url: try #require(URL(string: "domestique://unknown"))) == .notFound)
    }
}

@Suite struct WidgetSnapshotTests {
    @Test func fromToday() throws {
        let today = try Fixture.decode(Today.self, "today")
        let snap = WidgetSnapshot(today: today, updatedAt: Date(timeIntervalSince1970: 1_000))
        #expect(snap.date == today.date)
        #expect(snap.readinessLevel == today.readiness.level)
        #expect(snap.recoveryScore == today.recovery?.score)
        #expect(snap.planKind == .strength)
        #expect(snap.planTitle == today.plan?.name)
    }

    @Test func writesAndReadsBack() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(WidgetSnapshot.fileName)
        #expect(WidgetSnapshot.read(from: url) == nil)
        let snap = WidgetSnapshot(
            date: "2026-01-05", readinessLevel: .push, readinessTitle: "Push", recoveryScore: 81, hrvMs: 72.5,
            restingHR: 48, planTitle: "Tempo", planKind: .ride, updatedAt: Date(timeIntervalSince1970: 1_767_600_000)
        )
        try snap.write(to: url)
        #expect(WidgetSnapshot.read(from: url) == snap)
    }
}

@Suite struct SharedStateTests {
    @Test func liveStateRoundTrips() throws {
        let state = SessionLiveState(
            sessionID: "s1", title: "Lower A", exerciseName: "Back squat", setIndex: 2, setCount: 4,
            targetText: "6 × 100 kg", phase: .resting, restEndsAt: Date(timeIntervalSince1970: 1_000), bpm: 132
        )
        #expect(state.setLabel == "Set 3 of 4")
        #expect(try JSONDecoder().decode(SessionLiveState.self, from: JSONEncoder().encode(state)) == state)
    }

    @Test func appGroupFallsBackWithoutAnIdentifier() {
        // The test runner declares no group: the standard fallbacks apply.
        #expect(AppGroup.identifier == nil)
        #expect(AppGroup.defaults == .standard)
        #expect(AppGroup.containerURL.isFileURL)
    }
}
