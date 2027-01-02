import Foundation

/// A live lifting session as the Live Activity shows it: the ActivityKit
/// content state, kept here so the app, its widgets extension and the Live
/// Activity's intents agree on one shape without importing ActivityKit.
public struct SessionLiveState: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Hashable, Sendable {
        /// Lifting, or ready to: the next set is shown.
        case working
        /// Between sets: the rest clock runs to `restEndsAt`.
        case resting
    }

    public var sessionID: String
    /// The workout ("Lower A").
    public var title: String
    public var exerciseName: String
    /// Zero-based; shown as "Set 3 of 4".
    public var setIndex: Int
    public var setCount: Int
    /// "6 × 100 kg".
    public var targetText: String
    public var phase: Phase
    public var restEndsAt: Date?
    /// Live heart rate from the band, when it's streaming.
    public var bpm: Int?
    /// Every set is in: only Finish is left, and that stays in the app.
    public var allSetsIn: Bool

    public init(
        sessionID: String, title: String, exerciseName: String, setIndex: Int, setCount: Int, targetText: String,
        phase: Phase, restEndsAt: Date? = nil, bpm: Int? = nil, allSetsIn: Bool = false
    ) {
        self.sessionID = sessionID
        self.title = title
        self.exerciseName = exerciseName
        self.setIndex = setIndex
        self.setCount = setCount
        self.targetText = targetText
        self.phase = phase
        self.restEndsAt = restEndsAt
        self.bpm = bpm
        self.allSetsIn = allSetsIn
    }

    /// The same state, live heart rate aside: what decides whether the Live
    /// Activity needs an update now or can wait.
    public var withoutBPM: SessionLiveState {
        var s = self
        s.bpm = nil
        return s
    }

    /// "Set 3 of 4", for the Lock Screen and VoiceOver.
    public var setLabel: String { "Set \(setIndex + 1) of \(setCount)" }

    enum CodingKeys: String, CodingKey {
        case title, phase, bpm
        case sessionID = "session_id"
        case exerciseName = "exercise_name"
        case setIndex = "set_index"
        case setCount = "set_count"
        case targetText = "target_text"
        case restEndsAt = "rest_ends_at"
        case allSetsIn = "all_sets_in"
    }

    /// `all_sets_in` is optional, so a Live Activity started by an older
    /// build still decodes.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        title = try c.decode(String.self, forKey: .title)
        exerciseName = try c.decode(String.self, forKey: .exerciseName)
        setIndex = try c.decode(Int.self, forKey: .setIndex)
        setCount = try c.decode(Int.self, forKey: .setCount)
        targetText = try c.decode(String.self, forKey: .targetText)
        phase = try c.decode(Phase.self, forKey: .phase)
        restEndsAt = try c.decodeIfPresent(Date.self, forKey: .restEndsAt)
        bpm = try c.decodeIfPresent(Int.self, forKey: .bpm)
        allSetsIn = try c.decodeIfPresent(Bool.self, forKey: .allSetsIn) ?? false
    }
}
