import Foundation

// POST /v1/ask: a question answered by Outpost's LLM from the athlete's own
// data (internal/api/ask.go, internal/coach/ask.go). One JSON answer, not a
// stream.

/// A question asked earlier in the conversation, and its answer.
public struct AskTurn: Codable, Hashable, Sendable {
    public var question: String
    public var answer: String

    public init(question: String, answer: String) {
        self.question = question
        self.answer = answer
    }
}

public struct AskRequest: Codable, Hashable, Sendable {
    /// 1 to 500 characters.
    public var question: String
    /// The server keeps the last few turns.
    public var history: [AskTurn]

    public init(question: String, history: [AskTurn] = []) {
        self.question = question
        self.history = history
    }
}

public struct AskResult: Codable, Hashable, Sendable {
    public var answer: String
    public var model: String?
    /// The read-only tools it called, e.g. "get_training_load".
    @OrEmpty public var tools: [String]
    /// False when the model's answer failed the number check and `answer` is
    /// the fallback.
    public var checked: Bool
}
