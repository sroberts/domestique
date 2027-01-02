import DomestiqueCore
import Foundation
import Observation

/// Something outside the session screen that follows a live session: the
/// Live Activity, the rest-over notification. The session screen reports to
/// `AppModel.observers`; it never knows who's listening.
protocol SessionObserver: Sendable {
    /// The session moved on: a set started or finished, rest began, live HR.
    func update(_ s: SessionLiveState) async
    /// The session finished or was discarded.
    func ended(_ id: String) async
}

/// The observers registered at launch, told in the order they registered.
/// Screens watch `endings` to refresh when a session ends somewhere they
/// can't see, like the Mac's workout window.
@MainActor @Observable
final class SessionObservers {
    @ObservationIgnored private var list: [any SessionObserver] = []
    /// How many sessions have finished or been discarded since launch.
    private(set) var endings = 0

    func register(_ observer: any SessionObserver) {
        list.append(observer)
    }

    func update(_ s: SessionLiveState) async {
        for o in list { await o.update(s) }
    }

    func ended(_ id: String) async {
        endings += 1
        for o in list { await o.ended(id) }
    }
}
