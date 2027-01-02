import Foundation

// Planned rides and how they came out (internal/store/rides.go,
// internal/api/rides.go, plancheck.go).

/// A ride's planned intensity. `.unset` is the empty string: no intensity said.
public enum RideIntensity: OpenEnum {
    case recovery, endurance, tempo, threshold, vo2, unset, unknown(String)
    public static let cases: [(RideIntensity, String)] = [
        (.recovery, "recovery"), (.endurance, "endurance"), (.tempo, "tempo"), (.threshold, "threshold"), (.vo2, "vo2"),
        (.unset, ""),
    ]
}

public enum RideKind: OpenEnum {
    case indoor, outdoor, unknown(String)
    public static let cases: [(RideKind, String)] = [(.indoor, "indoor"), (.outdoor, "outdoor")]
}

/// A bike ride planned for a day: one a day, beside any lift. PUT
/// /v1/ride-plans/{date} replaces it.
public struct RidePlan: Codable, Hashable, Sendable {
    /// Stays with the ride when it moves to another day; set by the server.
    public var id: String?
    public var date: String
    public var name: String
    public var kind: RideKind
    public var durationMin: Int
    /// 0: no target.
    public var tss: Int
    public var intensity: RideIntensity
    public var notes: String
    public var updatedAt: Int64?

    public init(
        id: String? = nil, date: String, name: String, kind: RideKind, durationMin: Int, tss: Int = 0,
        intensity: RideIntensity = .unset, notes: String = "", updatedAt: Int64? = nil
    ) {
        self.id = id
        self.date = date
        self.name = name
        self.kind = kind
        self.durationMin = durationMin
        self.tss = tss
        self.intensity = intensity
        self.notes = notes
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, date, name, kind, tss, intensity, notes
        case durationMin = "duration_min"
        case updatedAt = "updated_at"
    }
}

/// How to ride the plan on a hold-back morning.
public struct RideEase: Codable, Hashable, Sendable {
    public var intensity: RideIntensity
    public var durationMin: Int
    /// When the plan had a target.
    public var tss: Int?
    public var reason: String

    enum CodingKeys: String, CodingKey {
        case intensity, tss, reason
        case durationMin = "duration_min"
    }
}

public enum PlanCheckBy: OpenEnum {
    case power, heartRate, unknown(String)
    public static let cases: [(PlanCheckBy, String)] = [(.power, "power"), (.heartRate, "heart_rate")]
}

/// A planned ride set against the ride recorded that day.
public struct PlanCheck: Codable, Hashable, Sendable {
    public var plan: RidePlan
    public var activityID: String
    /// Moving time.
    public var durationMin: Int
    public var tss: Int
    public var intensityFactor: Double?
    /// The plan intensity it came out at; absent with no power or heart rate.
    public var riddenAs: RideIntensity?
    public var by: PlanCheckBy?
    /// The planned intensity's zone (1-5) and seconds in it; detail only.
    public var zone: Int?
    public var zoneSeconds: Int?
    /// Absent when how hard it was ridden can't be told.
    public var asPlanned: Bool?
    public var line: String

    enum CodingKeys: String, CodingKey {
        case plan, tss, by, zone, line
        case activityID = "activity_id"
        case durationMin = "duration_min"
        case intensityFactor = "intensity_factor"
        case riddenAs = "ridden_as"
        case zoneSeconds = "zone_seconds"
        case asPlanned = "as_planned"
    }
}

/// Today's planned ride, with the ride done against it and any easing.
@dynamicMemberLookup
public struct RideView: Codable, Hashable, Sendable {
    public var plan: RidePlan
    /// A ride recorded that day.
    public var done: ActivityRow?
    /// The plan against done: how long and how hard it was ridden.
    public var check: PlanCheck?
    public var ease: RideEase?

    public subscript<T>(dynamicMember path: KeyPath<RidePlan, T>) -> T { plan[keyPath: path] }

    enum CodingKeys: String, CodingKey {
        case done, check, ease
    }

    public init(from decoder: any Decoder) throws {
        plan = try RidePlan(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        done = try c.decodeIfPresent(ActivityRow.self, forKey: .done)
        check = try c.decodeIfPresent(PlanCheck.self, forKey: .check)
        ease = try c.decodeIfPresent(RideEase.self, forKey: .ease)
    }

    public func encode(to encoder: any Encoder) throws {
        try plan.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(done, forKey: .done)
        try c.encodeIfPresent(check, forKey: .check)
        try c.encodeIfPresent(ease, forKey: .ease)
    }
}
