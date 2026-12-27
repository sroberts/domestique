import ActivityKit
import DomestiqueCore
import Foundation
import os

/// Follows the live session onto the Lock Screen and into the Dynamic
/// Island: starts the Live Activity on the session's first state, updates it
/// as the session moves (heart rate alone at most every 10 s, through
/// `LiveUpdateGate`), and ends it when the session finishes or is thrown
/// away. Does nothing when Live Activities are off in Settings.
actor SessionActivityController: SessionObserver {
    private var gate = LiveUpdateGate()
    /// The newest state, sent when a heart-rate wait is up.
    private var latest: SessionLiveState?
    private var waiting: Task<Void, Never>?
    private let log = Logger(subsystem: "net.domestique.app", category: "live-activity")

    func update(_ s: SessionLiveState) async {
        latest = s
        switch gate.decide(s, now: Date()) {
        case .skip:
            return
        case .send:
            waiting?.cancel()
            waiting = nil
            await send(s)
        case .wait(let until):
            guard waiting == nil else { return }
            waiting = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                await self?.sendLatest()
            }
        }
    }

    func ended(_ id: String) async {
        waiting?.cancel()
        waiting = nil
        latest = nil
        gate.reset()
        for a in Activity<SessionActivityAttributes>.activities where a.attributes.sessionID == id {
            await a.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// Ends Live Activities left from a session that isn't live any more:
    /// the app was closed mid-session and the session finished elsewhere,
    /// or was discarded. Run at launch.
    func endStale(live id: String?) async {
        for a in Activity<SessionActivityAttributes>.activities where a.attributes.sessionID != id {
            await a.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func sendLatest() async {
        waiting = nil
        guard let s = latest, gate.decide(s, now: Date()) == .send else { return }
        await send(s)
    }

    private func send(_ s: SessionLiveState) async {
        gate.sent(s, at: Date())
        // Stale once rest runs out: the views say "Rest over" without an update.
        let content = ActivityContent(state: s, staleDate: s.phase == .resting ? s.restEndsAt : nil)
        let all = Activity<SessionActivityAttributes>.activities
        if let current = all.first(where: { $0.attributes.sessionID == s.sessionID }) {
            await current.update(content)
            return
        }
        // One session at a time: an older one's activity goes.
        for a in all { await a.end(nil, dismissalPolicy: .immediate) }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            _ = try Activity.request(attributes: SessionActivityAttributes(sessionID: s.sessionID), content: content)
        } catch {
            // Not in the foreground, or too many activities: the app still
            // logs the session, and the next step tries again.
            log.info("live activity not started: \(error.localizedDescription, privacy: .public)")
        }
    }
}
