import Foundation

// GET /v1/trends and /v1/week-note (internal/api/activities.go, plancheck.go,
// groups.go, ai.go).

public struct CurvePoint: Codable, Hashable, Sendable {
    /// Seconds.
    public var duration: Int
    public var watts: Int
    public var activityID: String?
    public var at: Int64?

    enum CodingKeys: String, CodingKey {
        case duration, watts, at
        case activityID = "activity_id"
    }
}

/// A Monday-to-Sunday week of training.
public struct Week: Codable, Hashable, Sendable {
    /// The Monday.
    public var start: String
    public var rideTSS: Double
    public var strengthTSS: Double
    public var otherTSS: Double
    public var hours: Double
    public var rideKm: Double
    public var count: Int

    enum CodingKeys: String, CodingKey {
        case start, hours, count
        case rideTSS = "ride_tss"
        case strengthTSS = "strength_tss"
        case otherTSS = "other_tss"
        case rideKm = "ride_km"
    }
}

public struct FTPPoint: Codable, Hashable, Sendable {
    /// "YYYY-MM".
    public var month: String
    public var ftp: Int
}

/// One session's best estimated one-rep max, sent as `[epoch ms, kg]`.
public struct LiftPoint: Codable, Hashable, Sendable {
    public var at: Int64
    public var e1rm: Double

    public init(from decoder: any Decoder) throws {
        var c = try decoder.unkeyedContainer()
        at = Int64(try c.decode(Double.self))
        e1rm = try c.decode(Double.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(at)
        try c.encode(e1rm)
    }
}

public struct LiftPR: Codable, Hashable, Sendable {
    public var exercise: String
    public var bestE1RM: Double
    /// "6 × 100 kg".
    public var bestSet: String
    public var bestAt: Int64
    public var latestE1RM: Double
    public var latestAt: Int64
    public var sessions: Int
    @OrEmpty public var history: [LiftPoint]

    enum CodingKeys: String, CodingKey {
        case exercise, sessions, history
        case bestE1RM = "best_e1rm"
        case bestSet = "best_set"
        case bestAt = "best_at"
        case latestE1RM = "latest_e1rm"
        case latestAt = "latest_at"
    }
}

public struct DurabilityRide: Codable, Hashable, Sendable {
    public var activityID: String
    public var at: Int64
    public var ef: Double
    public var decouplingPct: Double

    enum CodingKeys: String, CodingKey {
        case at, ef
        case activityID = "activity_id"
        case decouplingPct = "decoupling_pct"
    }
}

public struct DurabilitySpan: Codable, Hashable, Sendable {
    public var rides: Int
    public var ef: Double?
    public var decouplingPct: Double?

    enum CodingKeys: String, CodingKey {
        case rides, ef
        case decouplingPct = "decoupling_pct"
    }
}

/// Endurance rides over the last 12 weeks.
public struct DurabilityTrend: Codable, Hashable, Sendable {
    @OrEmpty public var rides: [DurabilityRide]
    public var last4Weeks: DurabilitySpan
    public var weeks5To12: DurabilitySpan

    enum CodingKeys: String, CodingKey {
        case rides
        case last4Weeks = "last_4_weeks"
        case weeks5To12 = "weeks_5_to_12"
    }
}

/// Planned rides over a run of weeks, and how they came out.
public struct PlanSpan: Codable, Hashable, Sendable {
    public var planned: Int
    public var ridden: Int
    public var asPlanned: Int
    /// A step harder than planned, or more.
    public var harder: Int
    public var easier: Int
    /// The right intensity, cut short.
    public var short: Int
    /// No power or heart rate to tell.
    public var unknown: Int

    enum CodingKeys: String, CodingKey {
        case planned, ridden, harder, easier, short, unknown
        case asPlanned = "as_planned"
    }
}

public struct PlanRide: Codable, Hashable, Sendable {
    public var date: String
    public var intensity: RideIntensity?
    /// Absent when it wasn't ridden.
    public var activityID: String?
    public var riddenAs: RideIntensity?
    public var asPlanned: Bool?

    enum CodingKeys: String, CodingKey {
        case date, intensity
        case activityID = "activity_id"
        case riddenAs = "ridden_as"
        case asPlanned = "as_planned"
    }
}

public struct PlanTrend: Codable, Hashable, Sendable {
    public var last4Weeks: PlanSpan
    public var last12Weeks: PlanSpan
    @OrEmpty public var rides: [PlanRide]

    enum CodingKeys: String, CodingKey {
        case rides
        case last4Weeks = "last_4_weeks"
        case last12Weeks = "last_12_weeks"
    }
}

/// Hard planned rides' intensity factor, as a median with its count.
public struct KeySpan: Codable, Hashable, Sendable {
    public var rides: Int
    public var medianIF: Double?

    enum CodingKeys: String, CodingKey {
        case rides
        case medianIF = "median_if"
    }
}

public struct KeyRides: Codable, Hashable, Sendable {
    public var afterLegDay: KeySpan
    public var other: KeySpan

    enum CodingKeys: String, CodingKey {
        case other
        case afterLegDay = "after_leg_day"
    }
}

public struct MuscleWeek: Codable, Hashable, Sendable {
    /// The Monday.
    public var start: String
    /// Working sets by muscle group key.
    @OrEmpty public var sets: [String: Int]
}

public struct MuscleTrend: Codable, Hashable, Sendable {
    @OrEmpty public var groups: [GroupLabel]
    /// 12 weeks, oldest first.
    @OrEmpty public var weeks: [MuscleWeek]
    public var keyRides: KeyRides

    enum CodingKeys: String, CodingKey {
        case groups, weeks
        case keyRides = "key_rides"
    }
}

/// GET /v1/trends. The optional parts are absent from answers cached before
/// the server computed them.
public struct Trends: Codable, Hashable, Sendable {
    @OrEmpty public var curveAllTime: [CurvePoint]
    @OrEmpty public var curve90d: [CurvePoint]
    @OrEmpty public var weeks: [Week]
    @OrEmpty public var ftpHistory: [FTPPoint]
    @OrEmpty public var lifts: [LiftPR]
    public var durability: DurabilityTrend?
    public var plans: PlanTrend?
    public var muscleGroups: MuscleTrend?
    public var athlete: Athlete

    enum CodingKeys: String, CodingKey {
        case weeks, lifts, durability, plans, athlete
        case curveAllTime = "curve_all_time"
        case curve90d = "curve_90d"
        case ftpHistory = "ftp_history"
        case muscleGroups = "muscle_groups"
    }
}

/// GET /v1/week-note: the LLM's note on the week so far.
public struct WeekNote: Codable, Hashable, Sendable {
    /// The Monday.
    public var week: String
    /// Outpost's models are available at all.
    public var ai: Bool
    public var note: AINote?
    /// What the athlete kept writing about: "knee, 4 times in 3 weeks".
    public var keepsComingUp: [String]?

    enum CodingKeys: String, CodingKey {
        case week, ai, note
        case keepsComingUp = "keeps_coming_up"
    }
}
