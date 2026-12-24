import Foundation

// How a workout went, in the athlete's words (internal/store/checkins.go,
// internal/checkin, internal/api/checkins.go).

public enum Question: OpenEnum {
    case effort, legs, plan, pain, fuel, unknown(String)
    public static let cases: [(Question, String)] = [
        (.effort, "effort"), (.legs, "legs"), (.plan, "plan"), (.pain, "pain"), (.fuel, "fuel"),
    ]
}

/// The athlete's check-in after a workout. Each answer is one of its
/// question's values (internal/checkin.Answers); nil or "" is unanswered.
/// PUT replaces the whole check-in; `{"skipped": true}` records a pass.
public struct CheckIn: Codable, Hashable, Sendable {
    public var effort: String?
    public var legs: String?
    public var plan: String?
    public var pain: String?
    /// Body parts, with a niggle or pain.
    public var `where`: [String]?
    public var fuel: String?
    public var notes: String?
    public var skipped: Bool?
    /// Set by the server.
    public var workoutAt: Int64?
    public var updatedAt: Int64?

    public init(
        effort: String? = nil, legs: String? = nil, plan: String? = nil, pain: String? = nil, where: [String]? = nil,
        fuel: String? = nil, notes: String? = nil, skipped: Bool? = nil, workoutAt: Int64? = nil, updatedAt: Int64? = nil
    ) {
        self.effort = effort
        self.legs = legs
        self.plan = plan
        self.pain = pain
        self.where = `where`
        self.fuel = fuel
        self.notes = notes
        self.skipped = skipped
        self.workoutAt = workoutAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case effort, legs, plan, pain, `where`, fuel, notes, skipped
        case workoutAt = "workout_at"
        case updatedAt = "updated_at"
    }
}

/// GET and PUT /v1/{activities|sessions}/{id}/checkin: the questions for
/// this workout, and its check-in if there is one.
public struct CheckInResponse: Codable, Hashable, Sendable {
    @OrEmpty public var questions: [Question]
    public var checkin: CheckIn?
    public var minutes: Int
    /// Session RPE load: CR-10 effort × minutes.
    public var srpe: Int?
}

/// GET /v1/checkin/pending (204 when there's none): the one recent workout
/// Today asks about.
public struct PendingCheckIn: Codable, Hashable, Sendable {
    public var activity: ActivityRow
    @OrEmpty public var questions: [Question]
}
