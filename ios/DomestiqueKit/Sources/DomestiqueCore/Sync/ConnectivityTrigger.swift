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
    /// the network is back. One task delivers every change in order, so a
    /// quick offline-then-online can't land the wrong way round.
    public convenience init(engine: SyncEngine) {
        let (changes, sink) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
        Task {
            for await online in changes { await engine.networkChanged(online: online) }
        }
        self.init { online in sink.yield(online) }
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
