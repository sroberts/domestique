import Foundation

// GET /v1/today and what hangs off it: recovery, the day's call, plans, the
// evening log and bedtime (internal/api/api.go, internal/strength,
// internal/sleep).

public struct Recovery: Codable, Hashable, Sendable {
    public var date: String
    public var score: Int
    public var hrvMs: Double
    public var restingHR: Int
    public var source: String

    public init(date: String, score: Int, hrvMs: Double, restingHR: Int, source: String) {
        self.date = date
        self.score = score
        self.hrvMs = hrvMs
        self.restingHR = restingHR
        self.source = source
    }

    enum CodingKeys: String, CodingKey {
        case date, score, source
        case hrvMs = "hrv_ms"
        case restingHR = "resting_hr"
    }
}

/// Whoop's steps for a day: the whole day, not only workouts.
public struct DaySteps: Codable, Hashable, Sendable {
    public var date: String
    public var steps: Int
    /// Still being counted (today).
    public var partial: Bool?
    /// When Whoop last counted, epoch ms.
    public var asOf: Int64?

    enum CodingKeys: String, CodingKey {
        case date, steps, partial
        case asOf = "as_of"
    }
}

public enum ReadinessLevel: OpenEnum {
    case push, normal, hold, easy, unknown(String)
    public static let cases: [(ReadinessLevel, String)] = [(.push, "push"), (.normal, "normal"), (.hold, "hold"), (.easy, "easy")]
}

/// The day's call. The level is always the rules'; the words may be the LLM's.
public struct Readiness: Codable, Hashable, Sendable {
    public var level: ReadinessLevel
    public var title: String
    public var detail: String
    /// "llm" when Outpost's model wrote title and detail.
    public var source: String?
    /// The model is writing today's call now; ask again shortly.
    public var pending: Bool?

    public init(level: ReadinessLevel, title: String, detail: String, source: String? = nil, pending: Bool? = nil) {
        self.level = level
        self.title = title
        self.detail = detail
        self.source = source
        self.pending = pending
    }
}

public struct LoadDay: Codable, Hashable, Sendable {
    public var date: String
    public var tss: Double
    public var rideTSS: Double
    public var strengthTSS: Double
    public var otherTSS: Double
    /// Fitness, 42-day.
    public var ctl: Double
    /// Fatigue, 7-day.
    public var atl: Double
    /// Form: yesterday's fitness minus fatigue.
    public var tsb: Double
    public var hours: Double

    enum CodingKeys: String, CodingKey {
        case date, tss, ctl, atl, tsb, hours
        case rideTSS = "ride_tss"
        case strengthTSS = "strength_tss"
        case otherTSS = "other_tss"
    }
}

public enum FTPSource: OpenEnum {
    case override, detected, none, unknown(String)
    public static let cases: [(FTPSource, String)] = [(.override, "override"), (.detected, "detected"), (.none, "none")]
}

/// The athlete's thresholds as the server uses them now.
public struct Athlete: Codable, Hashable, Sendable {
    public var ftp: Int
    public var ftpSource: FTPSource
    public var maxHR: Int
    /// override, detected, whoop or default.
    public var maxHRSource: String
    public var restHR: Int
    public var lthr: Int

    enum CodingKeys: String, CodingKey {
        case ftp, lthr
        case ftpSource = "ftp_source"
        case maxHR = "max_hr"
        case maxHRSource = "max_hr_source"
        case restHR = "rest_hr"
    }
}

/// GET /v1/load.
public struct LoadSeries: Codable, Hashable, Sendable {
    @OrEmpty public var days: [LoadDay]
    public var athlete: Athlete
}

/// An easier session the LLM proposes on a hold-back day.
public struct EaseView: Codable, Hashable, Sendable {
    public var reason: String
    @OrEmpty public var exercises: [Exercise]
    public var model: String?
}

/// POST /v1/plans/{date}/ease: take the eased session, or keep the plan.
public struct EaseRequest: Codable, Hashable, Sendable {
    public var keep: Bool
    public var exercises: [Exercise]

    public init(keep: Bool, exercises: [Exercise] = []) {
        self.keep = keep
        self.exercises = exercises
    }
}

public enum PlanMoveKind: OpenEnum {
    case ride, strength, unknown(String)
    public static let cases: [(PlanMoveKind, String)] = [(.ride, "ride"), (.strength, "strength")]
}

public struct PlanMove: Codable, Hashable, Sendable {
    public var kind: PlanMoveKind
    public var from: String
    public var to: String
}

/// A leg day and a hard ride too close together, and a day to move one to.
public struct Interference: Codable, Hashable, Sendable {
    public var text: String
    public var move: PlanMove?
}

/// `{"to": "YYYY-MM-DD"}`: the body of a plan move.
public struct MoveRequest: Codable, Hashable, Sendable {
    public var to: String

    public init(to: String) {
        self.to = to
    }
}

public struct Today: Codable, Hashable, Sendable {
    public var date: String
    public var recovery: Recovery?
    public var sleep: Sleep?
    public var steps: DaySteps?
    /// The workout for the day, adjusted for readiness.
    public var plan: Template?
    /// The day's planned ride.
    public var ride: RideView?
    public var interference: Interference?
    /// A recent workout the athlete hasn't said how it went.
    public var checkin: PendingCheckIn?
    /// The plan before today's adjustments.
    public var template: Template?
    public var readiness: Readiness
    public var load: LoadDay?
    /// Fitness change over 7 days.
    public var rampCTL: Double
    /// Monday to today.
    @OrEmpty public var week: [LoadDay]
    @OrEmpty public var recent: [Session]
    @OrEmpty public var latest: [ActivityRow]
    public var athlete: Athlete
    public var ease: EaseView?
    /// The plan is the eased one the athlete took.
    public var eased: Bool?
    /// System 1 thinks the last mornings look like an illness coming on.
    public var runDown: Bool?

    enum CodingKeys: String, CodingKey {
        case date, recovery, sleep, steps, plan, ride, interference, checkin, template, readiness, load, week, recent
        case latest, athlete, ease, eased
        case rampCTL = "ramp_ctl"
        case runDown = "run_down"
    }
}

/// GET /v1/recovery: the recent history behind Today.
public struct RecoveryHistory: Codable, Hashable, Sendable {
    @OrEmpty public var recovery: [Recovery]
    @OrEmpty public var sleep: [Sleep]
    @OrEmpty public var steps: [DaySteps]
}

// MARK: - Bedtime and the evening log

public enum WakeFrom: OpenEnum {
    case set, usual, unknown(String)
    public static let cases: [(WakeFrom, String)] = [(.set, "set"), (.usual, "usual")]
}

/// GET /v1/bedtime: tonight's advice. The server sends null with too little
/// sleep history.
public struct Bedtime: Codable, Hashable, Sendable {
    /// The evening.
    public var date: String
    /// "22:40", to the nearest five minutes.
    public var bedBy: String
    public var wake: String
    public var wakeFrom: WakeFrom
    public var needS: Int
    public var inBedS: Int
    public var baselineS: Int
    public var debtS: Int
    public var heavyS: Int
    public var why: String
    public var fullBedBy: String
    public var usualBed: String?
    public var stepped: Bool
    /// 1 in the first week.
    public var stepWeek: Int?

    enum CodingKeys: String, CodingKey {
        case date, wake, why, stepped
        case bedBy = "bed_by"
        case wakeFrom = "wake_from"
        case needS = "need_s"
        case inBedS = "in_bed_s"
        case baselineS = "baseline_s"
        case debtS = "debt_s"
        case heavyS = "heavy_s"
        case fullBedBy = "full_bed_by"
        case usualBed = "usual_bed"
        case stepWeek = "step_week"
    }
}

public struct EveningItem: Codable, Hashable, Sendable {
    public var key: String
    public var label: String
}

/// GET /v1/evenings/{date}. `logged` false is unknown, not the same as clear.
public struct Evening: Codable, Hashable, Sendable {
    public var date: String
    public var logged: Bool
    @OrEmpty public var items: [String]
    @OrEmpty public var choices: [EveningItem]
}

/// PUT /v1/evenings/{date}: the evening's items, replacing any before.
public struct EveningUpdate: Codable, Hashable, Sendable {
    public var items: [String]

    public init(items: [String]) {
        self.items = items
    }
}

/// GET /v1/wake-times: wake times set per weekday ("mon": "06:30"), the
/// usual from recent nights, and the weekdays in order.
public struct WakeTimes: Codable, Hashable, Sendable {
    @OrEmpty public var wakeTimes: [String: String]
    @OrEmpty public var usual: [String: String]
    @OrEmpty public var days: [String]

    enum CodingKeys: String, CodingKey {
        case usual, days
        case wakeTimes = "wake_times"
    }
}

/// PUT /v1/wake-times: every weekday's time; "" clears one back to the usual.
public struct WakeTimesUpdate: Codable, Hashable, Sendable {
    public var wakeTimes: [String: String]

    public init(wakeTimes: [String: String]) {
        self.wakeTimes = wakeTimes
    }

    enum CodingKeys: String, CodingKey {
        case wakeTimes = "wake_times"
    }
}
