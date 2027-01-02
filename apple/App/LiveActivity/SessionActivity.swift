import ActivityKit
import AppIntents
import DomestiqueCore
import Foundation

// Compiled into the app and the widgets extension: both need the Live
// Activity's attributes and its buttons' intents. The extension draws the
// buttons; a `LiveActivityIntent` runs in the app's process, so the step is
// taken there, on the same SessionModel and LocalStore the session screen
// uses. In the extension `SessionActivitySteps.perform` is never set, so an
// intent that somehow ran there would do nothing rather than fork the session.

/// A lifting session's Live Activity. What changes is `SessionLiveState`.
struct SessionActivityAttributes: ActivityAttributes {
    typealias ContentState = SessionLiveState

    var sessionID: String
}

/// The two steps the Lock Screen offers. Undo and everything else stay in
/// the app, where the set can be seen and corrected.
enum SessionActivityStep: String, Sendable {
    /// Log the set at its target (starting it first if it wasn't).
    case setDone
    /// End the rest early and start the next set.
    case skipRest
}

/// Set by the app at launch: takes a step on the session.
@MainActor
enum SessionActivitySteps {
    static var perform: (@MainActor (SessionActivityStep, String) async -> Void)?

    static func run(_ step: SessionActivityStep, _ sessionID: String) async {
        await perform?(step, sessionID)
    }
}

/// Set done, from the Lock Screen or the Dynamic Island.
struct SetDoneIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Set done"
    static let description = IntentDescription("Logs the set at its target.")
    static let isDiscoverable = false

    @Parameter(title: "Session")
    var sessionID: String

    init() {}

    init(sessionID: String) {
        self.sessionID = sessionID
    }

    func perform() async throws -> some IntentResult {
        await SessionActivitySteps.run(.setDone, sessionID)
        return .result()
    }
}

/// Skip rest: start the next set now.
struct SkipRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Skip rest"
    static let description = IntentDescription("Ends the rest and starts the next set.")
    static let isDiscoverable = false

    @Parameter(title: "Session")
    var sessionID: String

    init() {}

    init(sessionID: String) {
        self.sessionID = sessionID
    }

    func perform() async throws -> some IntentResult {
        await SessionActivitySteps.run(.skipRest, sessionID)
        return .result()
    }
}
