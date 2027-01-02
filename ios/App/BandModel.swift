import BandKit
import Foundation
import Observation

/// The band's state for SwiftUI, from `BandCentral`'s snapshots.
@MainActor
@Observable
final class BandModel {
    private(set) var snapshot = BandSnapshot()
    /// Live heart rate while `wantLiveHR(true)` holds, or nil when none has
    /// come for `liveStale`: out of range, off the wrist, or mid-drain.
    private(set) var liveBPM: Int?
    @ObservationIgnored let band: BandCentral
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var liveListener: Task<Void, Never>?
    /// Clears `liveBPM` once the band has gone quiet.
    @ObservationIgnored private var staleTimer: Task<Void, Never>?
    @ObservationIgnored private var liveWanted = false

    /// How long a reading counts as live. The band sends one a second.
    static let liveStale: Duration = .seconds(5)

    init(band: BandCentral) {
        self.band = band
        let stream = band.snapshots
        listener = Task { [weak self] in
            for await s in stream {
                guard let self else { return }
                if self.snapshot != s { self.snapshot = s }
            }
        }
        let live = band.liveHR
        liveListener = Task { [weak self] in
            for await hr in live {
                guard let self else { return }
                self.took(hr)
            }
        }
    }

    /// Asks the band for live heart rate, or lets it go. The live session
    /// owns this: on when it opens, off when it closes. Drains the band
    /// would start on its own wait until it's off.
    func wantLiveHR(_ on: Bool) {
        guard liveWanted != on else { return }
        liveWanted = on
        if !on {
            staleTimer?.cancel()
            liveBPM = nil
        }
        // Each task sends the newest wish, so tasks that run out of order
        // still leave the band as last asked.
        Task { await band.setLiveHR(self.liveWanted) }
    }

    private func took(_ hr: RealtimeHR) {
        guard liveWanted else { return }
        if liveBPM != hr.bpm { liveBPM = hr.bpm }
        staleTimer?.cancel()
        staleTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.liveStale)
            guard !Task.isCancelled else { return }
            self?.liveBPM = nil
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
