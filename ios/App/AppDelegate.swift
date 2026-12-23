@preconcurrency import BackgroundTasks
import BandSync
import Foundation
import os
import UIKit

/// Builds the band's store, uploader and central at launch, and runs the
/// background refresh that drains and uploads when iOS chooses.
final class AppDelegate: NSObject, UIApplicationDelegate {
    nonisolated static let refreshTask = "net.domestique.app.drain"

    let band: BandCentral
    let model: BandModel

    override init() {
        let store = FrameStore(root: Self.storeRoot())
        let uploader = Uploader(store: store, config: {
            guard let server = AppSettings.currentServer(), let token = TokenStore.read() else { return nil }
            return UploadConfig(server: server, token: token)
        }, transport: URLSessionTransport(session: NoRedirectSession.shared))
        band = BandCentral(store: store, uploader: uploader)
        model = BandModel(band: band)
        super.init()
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Before launch returns, so a connection iOS restores has a central to go to.
        band.startNow()
        let band = band
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTask, using: nil) { task in
            Self.refresh(task, band: band)
        }
        return true
    }

    /// Asks iOS for a refresh in about 30 minutes. Call on going to the
    /// background; each refresh asks for the next.
    nonisolated static func scheduleRefresh() {
        let r = BGAppRefreshTaskRequest(identifier: refreshTask)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        do { try BGTaskScheduler.shared.submit(r) } catch {
            Logger(subsystem: "net.domestique.app", category: "band")
                .info("refresh not scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }

    private nonisolated static func refresh(_ task: BGTask, band: BandCentral) {
        scheduleRefresh()
        let finished = OSAllocatedUnfairLock(initialState: false)
        let finish: @Sendable (Bool) -> Void = { ok in
            guard finished.withLock({ done in defer { done = true }; return !done }) else { return }
            task.setTaskCompleted(success: ok)
        }
        task.expirationHandler = { finish(false) }
        Task {
            await band.sync(.refresh)
            finish(true)
        }
    }

    /// Application Support/Band, kept out of backups: batches leave the
    /// phone for Domestique within days.
    private static func storeRoot() -> URL {
        var root = URL.applicationSupportDirectory.appending(path: "Band", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        return root
    }
}

/// Keeps the app running while some work finishes, if it goes to the
/// background meanwhile.
enum BackgroundTime {
    static func run<T: Sendable>(_ name: String, _ work: @Sendable () async -> T) async -> T {
        let token = await Token(name)
        let result = await work()
        await token.end()
        return result
    }

    @MainActor
    private final class Token {
        private var id = UIBackgroundTaskIdentifier.invalid

        init(_ name: String) {
            id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
        }

        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }
}
