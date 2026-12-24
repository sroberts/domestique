import Foundation
import Network

/// Tells the sync engine when the network comes and goes, the native
/// stand-in for the browser's online and offline events.
public final class ConnectivityTrigger: Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "net.domestique.connectivity")
    private let onChange: @Sendable (Bool) -> Void

    /// `onChange` gets whether the path is usable, on every path update.
    public init(onChange: @escaping @Sendable (Bool) -> Void) {
        self.onChange = onChange
    }

    /// Feeds `engine.networkChanged(online:)`, which drains the queue when
    /// the network is back.
    public convenience init(engine: SyncEngine) {
        self.init { online in
            Task { await engine.networkChanged(online: online) }
        }
    }

    public func start() {
        let onChange = onChange
        monitor.pathUpdateHandler = { path in
            onChange(path.status == .satisfied)
        }
        monitor.start(queue: queue)
    }

    public func cancel() {
        monitor.cancel()
    }
}
