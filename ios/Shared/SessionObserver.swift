import DomestiqueCore
import Foundation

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
@MainActor
final class SessionObservers {
    private var list: [any SessionObserver] = []

    func register(_ observer: any SessionObserver) {
        list.append(observer)
    }

    func update(_ s: SessionLiveState) async {
        for o in list { await o.update(s) }
    }

    func ended(_ id: String) async {
        for o in list { await o.ended(id) }
    }
}
