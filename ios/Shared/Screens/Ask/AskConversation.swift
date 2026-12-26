import DomestiqueCore
import Foundation
import Observation

/// The conversation on the Ask screen. It outlives the screen, as the PWA's
/// does: going to look at a ride and coming back keeps it, and so does a
/// question still being answered. One per running app; it isn't saved.
@MainActor @Observable
final class AskConversation {
    static let shared = AskConversation()

    /// Turns shown; older ones drop off.
    static let shown = 10
    /// The server takes up to 500 characters.
    static let maxLength = 500

    private(set) var turns: [Turn] = []
    /// What's in the box. Another screen's "Ask about this" fills it.
    var draft = ""
    /// The question being answered, while it is.
    private(set) var asking: String?
    /// When it was sent, for the elapsed time.
    private(set) var askedAt: Date?
    private(set) var error: String?

    @ObservationIgnored private var task: Task<Void, Never>?

    var canSubmit: Bool {
        asking == nil && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Puts a question in the box, for a screen's "Ask about this". Leaves a
    /// question being answered alone.
    func prefill(_ question: String) {
        guard asking == nil, !question.isEmpty else { return }
        draft = question
        error = nil
    }

    /// Sends the box's question with the last few turns. One JSON answer,
    /// up to two minutes on a local model.
    func submit(api: APIClient) {
        let q = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxLength))
        guard !q.isEmpty, asking == nil else { return }
        let request = AskHistory.request(q, turns)
        asking = q
        askedAt = .now
        error = nil
        draft = ""
        task = Task {
            do {
                let r = try await api.send(Endpoints.ask(request))
                turns = Array((turns + [Turn(question: q, answer: r.answer, tools: r.tools, checked: r.checked)]).suffix(Self.shown))
            } catch is CancellationError {
                draft = q
            } catch {
                draft = q // give it back to edit or retry
                self.error = Self.message(error, waited: askedAt.map { Date.now.timeIntervalSince($0) } ?? 0)
            }
            asking = nil
            askedAt = nil
            task = nil
        }
    }

    /// Stops waiting; the question goes back in the box.
    func cancel() {
        task?.cancel()
    }

    func clear() {
        guard asking == nil else { return }
        turns = []
        error = nil
    }

    /// What went wrong, in words. The client's own two-minute timeout
    /// arrives as a lost connection, so a long wait reads as one.
    static func message(_ error: any Error, waited: TimeInterval) -> String {
        switch error as? APIError {
        case .offline? where waited >= APIClient.askTimeout - 5:
            "That took too long. Try a narrower question, like one week or one ride."
        case .offline?:
            "No connection. Your question is still here; ask again when you’re back online."
        case .auth?, .notConfigured?:
            "Signed out. Sign in again in Settings, then ask again."
        case .http(503, _, _)?:
            "The AI model isn’t available right now. Try again later."
        case .http(504, _, _)?:
            "That took too long. Try a narrower question, like one week or one ride."
        default:
            "Something went wrong getting an answer. Try again."
        }
    }
}
