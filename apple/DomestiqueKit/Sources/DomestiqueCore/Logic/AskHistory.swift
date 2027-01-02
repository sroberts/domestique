import Foundation

// Asking about your own data (ask.ts): the conversation kept on screen, what
// goes back to the server with a follow-up, and the tools' names in words.
// The call itself, and whether Outpost gives an LLM (/v1/me), are the API
// client's.

/// One question and its answer, as the Ask screen keeps them.
public struct Turn: Hashable, Sendable {
    public var question: String
    public var answer: String
    public var tools: [String]
    public var checked: Bool

    public init(question: String, answer: String, tools: [String], checked: Bool) {
        self.question = question
        self.answer = answer
        self.tools = tools
        self.checked = checked
    }
}

public enum AskHistory {
    /// Earlier turns sent with a follow-up (the server keeps the last 4).
    public static let history = 4

    /// The body of POST /v1/ask: the question and the last few turns.
    public static func request(_ question: String, _ turns: [Turn]) -> AskRequest {
        AskRequest(question: question, history: turns.suffix(history).map { AskTurn(question: $0.question, answer: $0.answer) })
    }

    /// What each tool looked at, in the athlete's words.
    static let toolNames: [String: String] = [
        "get_today": "today",
        "get_recent_activities": "recent activities",
        "get_activity_detail": "one workout in detail",
        "get_week_note": "the week note",
        "get_training_load": "training load",
        "get_recovery": "recovery and sleep",
        "get_trends": "trends",
        "get_gear": "gear",
        "list_templates": "workouts",
    ]

    public static func lookedAt(_ tools: [String]) -> String {
        tools.map { t in
            if let name = toolNames[t] { return name }
            let bare = t.hasPrefix("get_") ? String(t.dropFirst(4)) : t
            return bare.replacingOccurrences(of: "_", with: " ")
        }.joined(separator: ", ")
    }
}
