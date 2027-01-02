import Foundation
import Testing

@testable import DomestiqueCore

// The fixtures are the demo server's real answers, captured by
// ios/Scripts/fixtures.sh. Every one must decode into its model, and the
// records the apps PUT back must re-encode with exactly the keys and values
// they came with: PUT replaces the record, so a dropped key is lost data.

enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    static func names() throws -> [String] {
        let dir = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        return try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(5)) }
            .sorted()
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder().decode(type, from: data(name))
    }

    /// The fixture as Foundation objects, for comparing with an encoding.
    static func object(_ name: String) throws -> Any {
        try JSONSerialization.jsonObject(with: data(name), options: [.fragmentsAllowed])
    }
}

/// Every fixture and the model it decodes into.
let decoders: [String: @Sendable (Data) throws -> Void] = {
    func d<T: Decodable & SendableMetatype>(_ t: T.Type) -> @Sendable (Data) throws -> Void {
        { _ = try JSONDecoder().decode(T.self, from: $0) }
    }
    return [
        "activities": d(ActivityPage.self),
        "activity-bike": d(ActivityBike.self),
        "activity-checkin": d(CheckInResponse.self),
        "activity-ride": d(ActivityDetail.self),
        "activity-strength": d(ActivityDetail.self),
        "athlete": d(AthleteSettings.self),
        "bedtime": d(Bedtime?.self),
        "checkin-pending": d(PendingCheckIn.self),
        "connections": d(Connections.self),
        "evening": d(Evening.self),
        "exercise-aliases": d([ExerciseAlias].self),
        "exercise-groups": d(ExerciseGroups.self),
        "exercises": d([ExerciseSuggestion].self),
        "gear": d(GearView.self),
        "gear-suggestions": d(GearSuggestions.self),
        "imports": d(ImportJobs.self),
        "load": d(LoadSeries.self),
        "me": d(Me.self),
        "merge-preview": d(MergePreview.self),
        "merges": d([Merge].self),
        "notifications": d(NotificationSettings.self),
        "plan": d(PlanDay.self),
        "prescribed": d(Prescribed.self),
        "recovery": d(RecoveryHistory.self),
        "ride-plan": d(RidePlan.self),
        "ride-plans": d([RidePlan].self),
        "session-checkin": d(CheckInResponse.self),
        "sessions": d([Session].self),
        "sleep": d(SleepRange.self),
        "sleep-trends": d(SleepTrends.self),
        "summary": d(Summary.self),
        "template": d(Template.self),
        "template-circuit": d(Template.self),
        "templates": d([TemplateRow].self),
        "today": d(Today.self),
        "trends": d(Trends.self),
        "upload": d(UploadResponse.self),
        "wake-times": d(WakeTimes.self),
        "week-note": d(WeekNote.self),
    ]
}()

@Suite struct ModelDecodingTests {
    @Test(arguments: decoders.keys.sorted())
    func fixtureDecodes(_ name: String) throws {
        let decode = try #require(decoders[name])
        try decode(Fixture.data(name))
    }

    @Test func everyFixtureHasAModel() throws {
        let names = try Fixture.names()
        #expect(!names.isEmpty)
        #expect(Set(names) == Set(decoders.keys), "fixtures without a model, or models without a fixture")
    }

    // MARK: Spot checks: the fields the screens lean on came through.

    @Test func today() throws {
        let t = try Fixture.decode(Today.self, "today")
        #expect(t.readiness.level != .unknown(""))
        #expect(t.recovery != nil)
        #expect(t.sleep?.need != nil)
        #expect(t.ride?.kind == .indoor)
        #expect(t.checkin?.activity.sport == .strength)
        #expect(t.checkin?.questions.contains(.effort) == true)
        #expect(!t.week.isEmpty)
        #expect(!t.latest.isEmpty)
    }

    @Test func rideDetail() throws {
        let d = try Fixture.decode(ActivityDetail.self, "activity-ride")
        #expect(d.activity.sport == .ride)
        #expect(d.versions?.count == 2)
        #expect(d.stream.route?.isEmpty == false)
        #expect(d.stream.power?.count == d.stream.t.count)
        #expect(d.metrics.durability != nil)
        #expect(d.planned?.plan.intensity == .endurance)
        #expect(d.checkin?.checkin?.where == ["knee"])
        #expect(d.sources.first?.extra?["format"]?.string == "tcx")
        #expect(d.hrZoneBounds?.count == 5)
    }

    @Test func strengthDetail() throws {
        let d = try Fixture.decode(ActivityDetail.self, "activity-strength")
        #expect(d.activity.sport == .strength)
        #expect(d.strength != nil)
        #expect(d.muscleGroups?.isEmpty == false)
    }

    @Test func summary() throws {
        let s = try Fixture.decode(Summary.self, "summary")
        #expect(s.hrStatus == .ready)
        #expect(!s.sets.isEmpty)
        #expect(s.setStats.count == s.sets.count)
        #expect(s.zones.count == 5)
        #expect(s.zoneSeconds.count == 6)
        #expect(s.sameDay?.isEmpty == false)
        #expect(s.alignment?.source == .auto)
    }

    @Test func circuitTemplate() throws {
        let t = try Fixture.decode(Template.self, "template-circuit")
        let specs = try #require(t.circuits)
        #expect(specs.map(\.key) == ["a", "b"])
        #expect(specs[0].rounds == 3)
        #expect(specs[1].amrap == true)
        #expect(specs[1].capSeconds == 600)
        #expect(t.exercises[2].amrap == true)
    }

    @Test func gear() throws {
        let g = try Fixture.decode(GearView.self, "gear")
        let bike = try #require(g.bikes.first)
        #expect(bike.name == "Road bike")
        #expect(bike.components.first?.kind == .chain)
        #expect(bike.components.first?.removedAt == nil)
        #expect(g.sensors.first?.kind == .hrStrap)
    }

    @Test func trends() throws {
        let t = try Fixture.decode(Trends.self, "trends")
        #expect(t.lifts.first?.history.isEmpty == false)
        #expect(t.muscleGroups?.groups.count == 5)
        #expect(t.plans != nil)
    }

    @Test func importProgressKeysAreCapitalised() throws {
        let json = Data(#"{"jobs":[{"id":"j","name":"export.zip","state":"running","progress":{"Total":3,"Done":1,"Imported":1,"Merged":0,"Duplicates":0,"Failed":0,"Last":"a.fit"},"started":1}]}"#.utf8)
        let jobs = try JSONDecoder().decode(ImportJobs.self, from: json)
        #expect(jobs.jobs.first?.progress.total == 3)
        #expect(jobs.jobs.first?.state == .running)
    }

    @Test func nullCollectionsDecodeEmpty() throws {
        let json = Data(#"{"activities":null,"next_before":0}"#.utf8)
        #expect(try JSONDecoder().decode(ActivityPage.self, from: json).activities.isEmpty)
        let missing = Data(#"{"next_before":0}"#.utf8)
        #expect(try JSONDecoder().decode(ActivityPage.self, from: missing).activities.isEmpty)
    }

    @Test func unknownEnumValuesSurvive() throws {
        let sport = try JSONDecoder().decode([Sport].self, from: Data(#"["virtual_ride","rowing"]"#.utf8))
        #expect(sport == [.virtualRide, .unknown("rowing")])
        #expect(sport[1].rawValue == "rowing")
        let back = try JSONEncoder().encode(sport)
        #expect(String(decoding: back, as: UTF8.self) == #"["virtual_ride","rowing"]"#)
        #expect(RideIntensity(rawValue: "") == .unset)
    }

    @Test func jsonValueRoundTrips() throws {
        let json = Data(#"{"a":[1,2.5,"x",true,null],"b":{"c":false}}"#.utf8)
        let v = try JSONDecoder().decode(JSONValue.self, from: json)
        #expect(v["b"]?["c"]?.bool == false)
        let again = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(v))
        #expect(again == v)
    }

    @Test func dictionaryKeysAreLeftAlone() throws {
        // Set IDs and exercise indices are map keys: never snake- or camel-cased.
        let cursor = Cursor(phaseStartedAt: 1, weightOverride: ["0": 100, "12": 42.5], lastSetID: "set_ab")
        let obj = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(cursor)) as? [String: Any])
        #expect((obj["weight_override"] as? [String: Double]) == ["0": 100, "12": 42.5])
        #expect(obj["last_set_id"] as? String == "set_ab")
        #expect(obj.keys.contains("ended") == false)
    }
}

// MARK: - Round trips

@Suite struct RoundTripTests {
    /// Decodes `T` from each object at `pick` in the fixture, encodes it, and
    /// checks the result has exactly the fixture's keys and values.
    func roundTrip<T: Codable>(_ type: T.Type, _ name: String, pick: (Any) -> [Any] = { [$0] }) throws {
        let objects = pick(try Fixture.object(name))
        #expect(!objects.isEmpty, "nothing to check in \(name)")
        for (i, original) in objects.enumerated() {
            let data = try JSONSerialization.data(withJSONObject: original, options: [.fragmentsAllowed])
            let model = try JSONDecoder().decode(T.self, from: data)
            let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(model), options: [.fragmentsAllowed])
            if let diff = difference(original, encoded, at: "\(name)[\(i)]") {
                Issue.record("\(T.self) changed on the way back: \(diff)")
            }
        }
    }

    @Test func sessions() throws {
        try roundTrip(Session.self, "sessions", pick: array)
        try roundTrip(Session.self, "summary") { [field($0, "session")] }
    }

    @Test func sets() throws {
        try roundTrip(SetRecord.self, "summary") { array(field($0, "sets")) }
    }

    @Test func templates() throws {
        try roundTrip(Template.self, "template")
        try roundTrip(Template.self, "template-circuit")
        try roundTrip(TemplateRow.self, "templates", pick: array)
        try roundTrip(Template.self, "prescribed") { [field($0, "plan"), field($0, "template")] }
    }

    @Test func ridePlans() throws {
        try roundTrip(RidePlan.self, "ride-plan")
        try roundTrip(RidePlan.self, "ride-plans", pick: array)
        try roundTrip(RideView.self, "today") { [field($0, "ride")] }
    }

    @Test func checkIn() throws {
        try roundTrip(CheckIn.self, "activity-checkin") { [field($0, "checkin")] }
    }

    @Test func gear() throws {
        try roundTrip(BikeView.self, "gear") { array(field($0, "bikes")) }
        try roundTrip(ComponentView.self, "gear") { array(field(array(field($0, "bikes"))[0], "components")) }
        try roundTrip(SensorView.self, "gear") { array(field($0, "sensors")) }
    }

    @Test func settings() throws {
        try roundTrip(NotificationSettings.self, "notifications")
        try roundTrip(Athlete.self, "athlete") { [field($0, "current")] }
        try roundTrip(WakeTimes.self, "wake-times")
        try roundTrip(Evening.self, "evening")
        try roundTrip(Recovery.self, "recovery") { array(field($0, "recovery")) }
    }

    @Test func viewsKeepTheirRecords() throws {
        // The PUT bodies built from a view carry the record's keys only.
        let gear = try Fixture.decode(GearView.self, "gear")
        let bike = try #require(gear.bikes.first)
        let keys = try Set(#require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(bike.bike)) as? [String: Any]).keys)
        #expect(keys == ["id", "name", "aliases", "default_ride", "default_virtual", "start_distance_m", "retired", "created_at", "updated_at"])
        let component = try #require(bike.components.first)
        let update = ComponentUpdate(component: component.component, replaces: "")
        let body = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(update)) as? [String: Any])
        #expect(body["replaces"] as? String == "")
        #expect(body["removed_at"] is NSNull)
        #expect(body["label"] == nil)
    }

    @Test func nullableFieldsAreSentAsNull() throws {
        let s = Session(id: "s1", templateID: "t", name: "Lower A", plan: [], startedAt: 1, updatedAt: 2)
        let obj = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        #expect(obj["finished_at"] is NSNull)
        #expect(obj["hr_shift_ms"] is NSNull)
        #expect(obj["clock_offset_ms"] as? Int == 0)
        #expect(obj["progress"] == nil)
        let clear = try JSONSerialization.jsonObject(with: JSONEncoder().encode(HRShiftRequest(shiftMs: nil))) as? [String: Any]
        #expect(clear?["shift_ms"] is NSNull)
        let none = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ActivityBikeUpdate(bikeID: nil))) as? [String: Any]
        #expect(none?["bike_id"] is NSNull)
    }

    @Test func localSessionCarriesItsCursor() throws {
        let session = try Fixture.decode([Session].self, "sessions")[0]
        let local = LocalSession(session: session, cursor: Cursor(index: 3, phase: .rest, phaseStartedAt: 5, restS: 90))
        let back = try JSONDecoder().decode(LocalSession.self, from: JSONEncoder().encode(local))
        #expect(back == local)
        #expect(back.name == session.name)
    }
}

private func array(_ any: Any) -> [Any] { any as? [Any] ?? [] }
private func field(_ any: Any, _ key: String) -> Any { (any as? [String: Any])?[key] ?? NSNull() }

/// The first place two JSON trees differ, or nil when they're the same.
private func difference(_ a: Any, _ b: Any, at path: String) -> String? {
    switch (a, b) {
    case let (x as [String: Any], y as [String: Any]):
        let missing = Set(x.keys).subtracting(y.keys), extra = Set(y.keys).subtracting(x.keys)
        if !missing.isEmpty { return "\(path): lost \(missing.sorted())" }
        if !extra.isEmpty { return "\(path): added \(extra.sorted())" }
        for k in x.keys.sorted() {
            if let d = difference(x[k]!, y[k]!, at: "\(path).\(k)") { return d }
        }
        return nil
    case let (x as [Any], y as [Any]):
        if x.count != y.count { return "\(path): \(x.count) items became \(y.count)" }
        for (i, (p, q)) in zip(x, y).enumerated() {
            if let d = difference(p, q, at: "\(path)[\(i)]") { return d }
        }
        return nil
    default:
        return (a as AnyObject).isEqual(b) ? nil : "\(path): \(a) became \(b)"
    }
}
