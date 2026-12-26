import DomestiqueCore
import Foundation
import Observation
import Synchronization

/// One activity's page (Activity.svelte): the detail through the offline
/// cache, which recording is shown, and the page's few writes.
@MainActor @Observable
final class ActivityModel {
    let id: String
    private(set) var detail: ActivityDetail?
    /// When the copy on screen was saved, if it isn't fresh.
    private(set) var stale: Date?
    /// Nothing to show: not on the server, or offline and never opened here.
    private(set) var failed = false
    private(set) var loading = false
    /// The recording shown alone, or nil for everything merged.
    var view: String?
    /// An index into the stream, shared by the charts and the map.
    var cursor: Int?
    /// Where this page should be instead: the activity it was merged into,
    /// or a lifting session's own summary.
    private(set) var redirect: Route?
    /// Bumped to fetch again while Outpost's model writes the note or name.
    private(set) var tick = 0
    /// Rechecks so far; the model gets nine before the page stops asking.
    @ObservationIgnored private var rechecks = 0

    private(set) var keeping = false
    private(set) var keepError: String?
    private(set) var restoring = false
    private(set) var restoreError: String?
    private(set) var naming = false
    private(set) var nameError: String?

    init(id: String) {
        self.id = id
    }

    /// What the load is keyed on: the recording, and each recheck.
    struct Key: Hashable {
        let view: String?
        let tick: Int
    }

    var key: Key { Key(view: view, tick: tick) }

    /// Something is still being written, so the page asks again.
    var pending: Bool {
        guard let d = detail, stale == nil else { return false }
        return d.note?.pending == true || d.nameSuggestion?.pending == true
    }

    func load(_ app: AppModel) async {
        let want = view
        loading = true
        let endpoint = Endpoints.activity(id: id, source: want)
        let api = app.api
        let merged = MergedBox()
        let res = await app.loader.load(endpoint.path) {
            do {
                return try await api.send(endpoint)
            } catch APIError.mergedInto(let into) {
                merged.into = into
                throw APIError.mergedInto(into)
            }
        }
        guard want == view else { return } // switched again before this arrived
        loading = false
        if let into = merged.into, into != id {
            redirect = .activity(id: into)
            return
        }
        // Keep what's on screen when only the switch failed to load.
        if res.data == nil, detail != nil { return }
        detail = res.data
        stale = res.stale
        failed = res.data == nil
        cursor = nil
        // A logged lifting session has its own, richer screen, unless another
        // app recorded it too and there are versions to compare.
        if let d = res.data, let sid = d.activity.sessionID, want == nil, d.versions == nil {
            redirect = .summary(id: sid)
        }
    }

    /// After a load: wait, then ask again if the note is still coming.
    func recheckLater() async {
        guard pending, rechecks < 9 else { return }
        try? await Task.sleep(for: .seconds(20))
        guard !Task.isCancelled else { return }
        rechecks += 1
        tick += 1
    }

    func reload() {
        tick += 1
    }

    // MARK: Writes (online only, as the PWA)

    /// Overrule System 1: this was a real workout, so count its load.
    func keep(_ app: AppModel) async {
        guard let d = detail, !keeping else { return }
        keeping = true
        keepError = nil
        defer { keeping = false }
        do {
            try await app.api.keepActivity(id: d.activity.id)
            detail?.stray = false
        } catch {
            keepError = ActivityText.failure(error)
        }
    }

    /// Overrule System 1: the data it left out was fine, so put it back.
    func dataOK(_ app: AppModel) async {
        guard let d = detail, !restoring else { return }
        restoring = true
        restoreError = nil
        defer { restoring = false }
        do {
            try await app.api.dataOK(id: d.activity.id)
            tick += 1 // zones, charts and load change: fetch again
        } catch {
            restoreError = ActivityText.failure(error)
        }
    }

    /// Take the suggested name (in Domestique only), or hide it for good.
    func useName(_ take: Bool, app: AppModel) async {
        guard let d = detail, let s = d.nameSuggestion?.text, !naming else { return }
        naming = true
        nameError = nil
        defer { naming = false }
        do {
            if take {
                try await app.api.rename(activityID: d.activity.id, name: s)
                detail?.activity.name = s
            } else {
                try await app.api.dismissNameSuggestion(activityID: d.activity.id)
            }
            detail?.nameSuggestion = nil
        } catch {
            nameError = ActivityText.failure(error)
        }
    }
}

/// Carries a 410's new id out of the cache loader's fetch.
private final class MergedBox: Sendable {
    private let state = Mutex<String?>(nil)

    var into: String? {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }
}
