import Foundation
import Observation

/// The band's state for SwiftUI, from `BandCentral`'s snapshots.
@MainActor
@Observable
final class BandModel {
    private(set) var snapshot = BandSnapshot()
    @ObservationIgnored let band: BandCentral
    @ObservationIgnored private var listener: Task<Void, Never>?

    init(band: BandCentral) {
        self.band = band
        let stream = band.snapshots
        listener = Task { [weak self] in
            for await s in stream {
                guard let self else { return }
                if self.snapshot != s { self.snapshot = s }
            }
        }
    }

    /// Scans for bands from now until the calling task is cancelled, then
    /// stops. Awaiting the stop here, not from a cancellation handler, keeps
    /// a quick re-entry from being stopped by the previous scan's cleanup.
    func scanUntilCancelled() async {
        await band.scan()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
        await band.stopScan()
    }

    func pair(_ id: UUID) { Task { await band.pair(id) } }
    func forget() { Task { await band.forget() } }

    /// Drains the band if it's connected, then uploads.
    func sync(_ reason: DrainReason) async { await band.sync(reason) }

    func upload() { Task { await band.upload() } }
}
