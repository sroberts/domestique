import Foundation

/// What the app does when it comes to the front. The band drains to the
/// phone with or without a server, so it never waits on sign-in; the rest
/// talks to the server and needs one.
public struct ForegroundWork: Equatable, Sendable {
    /// Sync the band (iPhone only).
    public var syncBand = false
    /// Drain the outbox and look for merges.
    public var drainQueue = false
    /// Load GET /v1/me, not loaded yet.
    public var loadMe = false

    public init(syncBand: Bool = false, drainQueue: Bool = false, loadMe: Bool = false) {
        self.syncBand = syncBand
        self.drainQueue = drainQueue
        self.loadMe = loadMe
    }

    public static func becameActive(hasBand: Bool, configured: Bool, haveMe: Bool) -> ForegroundWork {
        ForegroundWork(syncBand: hasBand, drainQueue: configured, loadMe: configured && !haveMe)
    }
}
