import Foundation

// Activities: the merged workout, its recordings, streams and the bike it was
// on (internal/api/activities.go, internal/store/activities.go,
// internal/activity).

public enum Sport: OpenEnum {
    case ride, virtualRide, run, walk, hike, swim, strength, other, unknown(String)
    public static let cases: [(Sport, String)] = [
        (.ride, "ride"), (.virtualRide, "virtual_ride"), (.run, "run"), (.walk, "walk"), (.hike, "hike"),
        (.swim, "swim"), (.strength, "strength"), (.other, "other"),
    ]
}

/// How an activity's load was worked out. Empty until the server's first
/// recalculation after an import, which decodes as `unknown("")`.
public enum LoadMethod: OpenEnum {
    case power, hr, strain, none, unknown(String)
    public static let cases: [(LoadMethod, String)] = [(.power, "power"), (.hr, "hr"), (.strain, "strain"), (.none, "none")]
}

/// One recording behind a row: where it came from and what it measured.
public struct Badge: Codable, Hashable, Sendable {
    public var source: String
    public var hasPower: Bool
    public var hasHR: Bool
    public var hasGPS: Bool

    enum CodingKeys: String, CodingKey {
        case source
        case hasPower = "has_power"
        case hasHR = "has_hr"
        case hasGPS = "has_gps"
    }
}

/// The merged workout (store.Activity). Named apart from ActivityKit's `Activity`,
/// which the Live Activity code imports alongside.
public struct ActivityRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var sport: Sport
    public var name: String
    public var startAt: Int64
    public var elapsedS: Int
    public var movingS: Int
    public var distanceM: Double
    /// The stored metrics blob; rows and detail send their own fields instead.
    public var metrics: JSONValue?
    public var route: String
    public var strain: Double?
    public var sessionID: String?
    public var ftp: Int
    public var tss: Double
    public var intensity: Double
    public var loadMethod: LoadMethod
    public var updatedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id, sport, name, metrics, route, strain, ftp, tss, intensity
        case startAt = "start_at"
        case elapsedS = "elapsed_s"
        case movingS = "moving_s"
        case distanceM = "distance_m"
        case sessionID = "session_id"
        case loadMethod = "load_method"
        case updatedAt = "updated_at"
    }
}

/// A row's headline numbers.
public struct RowMetrics: Codable, Hashable, Sendable {
    public var avgPower: Int
    public var np: Int
    public var avgHR: Int
    public var maxHR: Int
    public var ascentM: Double
    public var kj: Double

    enum CodingKeys: String, CodingKey {
        case np, kj
        case avgPower = "avg_power"
        case avgHR = "avg_hr"
        case maxHR = "max_hr"
        case ascentM = "ascent_m"
    }
}

/// An activity in a list: the record plus its recordings and headline numbers.
@dynamicMemberLookup
public struct ActivityRow: Codable, Hashable, Sendable, Identifiable {
    public var activity: ActivityRecord
    public var sources: [Badge]
    public var summary: RowMetrics
    /// A lifting session's: how much of the plan was lifted.
    public var progress: SessionProgress?

    public var id: String { activity.id }

    public subscript<T>(dynamicMember path: KeyPath<ActivityRecord, T>) -> T { activity[keyPath: path] }

    enum CodingKeys: String, CodingKey {
        case sources, summary, progress
    }

    public init(from decoder: any Decoder) throws {
        activity = try ActivityRecord(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sources = try c.decodeIfPresent([Badge].self, forKey: .sources) ?? []
        summary = try c.decode(RowMetrics.self, forKey: .summary)
        progress = try c.decodeIfPresent(SessionProgress.self, forKey: .progress)
    }

    public func encode(to encoder: any Encoder) throws {
        try activity.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sources, forKey: .sources)
        try c.encode(summary, forKey: .summary)
        try c.encodeIfPresent(progress, forKey: .progress)
    }
}

/// GET /v1/activities: a page, newest first. `nextBefore` 0 is the last page.
public struct ActivityPage: Codable, Hashable, Sendable {
    @OrEmpty public var activities: [ActivityRow]
    public var nextBefore: Int64

    enum CodingKeys: String, CodingKey {
        case activities
        case nextBefore = "next_before"
    }
}

/// How well heart rate held to power on one long steady ride.
public struct Durability: Codable, Hashable, Sendable {
    /// Normalised power per beat.
    public var ef: Double
    /// How far power per beat fell from the first half to the second, %.
    public var decouplingPct: Double
    public var seconds: Int

    enum CodingKeys: String, CodingKey {
        case ef, seconds
        case decouplingPct = "decoupling_pct"
    }
}

public struct Metrics: Codable, Hashable, Sendable {
    public var avgPower: Int
    public var np: Int
    public var maxPower: Int
    public var kj: Double
    public var avgHR: Int
    public var maxHR: Int
    public var avgCadence: Int
    public var ascentM: Double
    /// Best watts for each of the detail's curve durations.
    @OrEmpty public var powerCurve: [Int]
    @OrEmpty public var hrHist: [Int]
    public var powerSeconds: Int
    public var circuitShare: Double?
    public var durability: Durability?

    enum CodingKeys: String, CodingKey {
        case np, kj, durability
        case avgPower = "avg_power"
        case maxPower = "max_power"
        case avgHR = "avg_hr"
        case maxHR = "max_hr"
        case avgCadence = "avg_cadence"
        case ascentM = "ascent_m"
        case powerCurve = "power_curve"
        case hrHist = "hr_hist"
        case powerSeconds = "power_seconds"
        case circuitShare = "circuit_share"
    }
}

/// One recording as imported, before merging.
public struct SourceRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var activityID: String
    public var source: String
    public var externalID: String
    public var rawSHA256: String?
    public var sport: Sport
    public var name: String
    public var startAt: Int64
    public var elapsedS: Int
    public var movingS: Int
    public var distanceM: Double
    public var device: String
    public var hasPower: Bool
    public var hasHR: Bool
    public var hasGPS: Bool
    /// Source-specific fields (a file's format; a session's sets and volume).
    public var extra: JSONValue?
    public var importedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id, source, sport, name, device, extra
        case activityID = "activity_id"
        case externalID = "external_id"
        case rawSHA256 = "raw_sha256"
        case startAt = "start_at"
        case elapsedS = "elapsed_s"
        case movingS = "moving_s"
        case distanceM = "distance_m"
        case hasPower = "has_power"
        case hasHR = "has_hr"
        case hasGPS = "has_gps"
        case importedAt = "imported_at"
    }
}

/// A Zwift world. `real` when it sits on the place it copies, so a real map
/// can show it.
public struct ZwiftWorld: Codable, Hashable, Sendable {
    public var name: String
    public var slug: String
    public var real: Bool
    /// The map image's top-left, top-right, bottom-right and bottom-left
    /// corners; absent when no image lines up.
    public var mapCorners: [LatLng]?
    /// Colour at the image's edges, to fill the map beyond it.
    public var background: String?

    enum CodingKeys: String, CodingKey {
        case name, slug, real, background
        case mapCorners = "map_corners"
    }
}

/// The detail's charts, downsampled. Speed is km/h, distance km.
public struct ChartStream: Codable, Hashable, Sendable {
    /// Seconds from the start.
    @OrEmpty public var t: [Int]
    public var power: [Int]?
    public var hr: [Int]?
    public var cadence: [Int]?
    public var speed: [Double]?
    public var altitude: [Double]?
    public var distance: [Double]?
    public var route: [LatLng]?
    public var world: ZwiftWorld?
}

/// One recording's own numbers, when more than one recorded the workout.
public struct Version: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var source: String
    public var device: String
    /// Came from a file rather than an API.
    public var file: Bool
    public var startAt: Int64
    public var elapsedS: Int
    public var movingS: Int
    public var distanceM: Double
    public var avgHR: Int
    public var maxHR: Int
    public var avgPower: Int
    public var np: Int
    public var avgCadence: Int
    public var strain: Double?
    public var tss: Double
    public var loadMethod: LoadMethod
    public var hasPower: Bool
    public var hasHR: Bool
    public var hasGPS: Bool
    public var sets: Int?
    public var volumeKg: Double?

    enum CodingKeys: String, CodingKey {
        case id, source, device, file, np, strain, tss, sets
        case startAt = "start_at"
        case elapsedS = "elapsed_s"
        case movingS = "moving_s"
        case distanceM = "distance_m"
        case avgHR = "avg_hr"
        case maxHR = "max_hr"
        case avgPower = "avg_power"
        case avgCadence = "avg_cadence"
        case loadMethod = "load_method"
        case hasPower = "has_power"
        case hasHR = "has_hr"
        case hasGPS = "has_gps"
        case volumeKg = "volume_kg"
    }
}

/// GET /v1/activities/{id}[?source=…].
public struct ActivityDetail: Codable, Hashable, Sendable {
    public var activity: ActivityRecord
    /// How the athlete said it went.
    public var checkin: CheckInResponse?
    public var metrics: Metrics
    @OrEmpty public var sources: [SourceRecord]
    /// Which source each channel ("power", "hr", "gps", "cadence") came from.
    @OrEmpty public var channels: [String: String]
    public var stream: ChartStream
    /// Seconds in each power zone (7).
    @OrEmpty public var powerZones: [Int]
    /// Seconds below zone 1, then in each heart rate zone (6).
    @OrEmpty public var hrZones: [Int]
    /// "whoop" when the zones are Whoop's.
    public var hrZonesFrom: String?
    public var maxHR: Int
    /// The five zone floors, bpm.
    public var hrZoneBounds: [Int]?
    @OrEmpty public var curveDurations: [Int]
    /// All-time best at each duration, before this ride; empty with none.
    @OrEmpty public var bestCurve: [Int]
    public var strength: Summary?
    public var versions: [Version]?
    /// The source shown alone, or nil for the merged view.
    public var view: String?
    public var note: AINote?
    public var tags: [String]?
    public var tagNote: String?
    /// System 1 judged this a stray entry; it carries no load until kept.
    public var stray: Bool?
    /// Channels judged broken and left out ("hr", "power"), with why.
    public var badData: [String: String]?
    /// endurance, tempo, intervals, race, commute or recovery.
    public var rideType: String?
    /// A name the LLM suggests for one still called "Afternoon Ride".
    public var nameSuggestion: AINote?
    /// The ride planned that day, set against this one.
    public var planned: PlanCheck?
    /// A lifting session's working sets by muscle group.
    public var muscleGroups: [String: Int]?

    enum CodingKeys: String, CodingKey {
        case activity, checkin, metrics, sources, channels, stream, strength, versions, view, note, tags, stray, planned
        case powerZones = "power_zones"
        case hrZones = "hr_zones"
        case hrZonesFrom = "hr_zones_from"
        case maxHR = "max_hr"
        case hrZoneBounds = "hr_zone_bounds"
        case curveDurations = "curve_durations"
        case bestCurve = "best_curve"
        case tagNote = "tag_note"
        case badData = "bad_data"
        case rideType = "ride_type"
        case nameSuggestion = "name_suggestion"
        case muscleGroups = "muscle_groups"
    }
}

/// PUT /v1/activities/{id}/name.
public struct NameRequest: Codable, Hashable, Sendable {
    public var name: String

    public init(name: String) {
        self.name = name
    }
}

/// POST /v1/activities/{id}/keep: a stray entry kept after all.
public struct KeepResult: Codable, Hashable, Sendable {
    public var id: String
    public var stray: Bool
}

/// The file formats /v1/activities/{id}/export and /v1/sessions/{id}/export offer.
public enum ExportFormat: String, Codable, Hashable, Sendable, CaseIterable {
    case csv, fit
}

// MARK: - Bike link

public struct BikeChoice: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var retired: Bool
}

public enum BikeHow: OpenEnum {
    case manual, strava, `default`, none, unknown(String)
    public static let cases: [(BikeHow, String)] = [(.manual, "manual"), (.strava, "strava"), (.default, "default"), (.none, "none")]
}

/// GET /v1/activities/{id}/bike: the bike a ride was on, and how that was decided.
public struct ActivityBike: Codable, Hashable, Sendable {
    public var activityID: String
    public var bike: BikeChoice?
    public var how: BikeHow
    public var stravaGear: String?
    @OrEmpty public var bikes: [BikeChoice]

    enum CodingKeys: String, CodingKey {
        case bike, how, bikes
        case activityID = "activity_id"
        case stravaGear = "strava_gear"
    }
}

/// PUT /v1/activities/{id}/bike. nil: on no bike of mine. (DELETE goes back
/// to automatic.)
public struct ActivityBikeUpdate: Codable, Hashable, Sendable {
    public var bikeID: String?

    public init(bikeID: String?) {
        self.bikeID = bikeID
    }

    enum CodingKeys: String, CodingKey {
        case bikeID = "bike_id"
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeNullable(bikeID, forKey: .bikeID)
    }
}
