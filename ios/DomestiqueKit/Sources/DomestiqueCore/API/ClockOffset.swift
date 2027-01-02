import Foundation
import Synchronization

// The device's clock against the server's (port of web/src/lib/clock.ts).
// Sets are timestamped on the device; heart rate lives on true time. Every
// JSON answer carries X-Server-Time, and the round trip brackets it, so
//   offset ≈ server − (sent + received) / 2
// to within half the round trip. Only quick round trips count, and the
// median of the last few readings rides out a slow one.

/// Where the readings are kept between launches.
public protocol ClockOffsetStore: Sendable {
    func load() -> [Int64]
    func save(_ readings: [Int64])
}

/// The App Group's defaults suite (`.standard` without one), so the widgets
/// and intents read the same offset as the app.
public struct DefaultsClockOffsetStore: ClockOffsetStore {
    public static let key = "clock-offset"

    /// nil: `AppGroup.defaults`.
    private let suite: String?

    public init(suite: String? = nil) {
        self.suite = suite
    }

    private var defaults: UserDefaults {
        suite.flatMap { UserDefaults(suiteName: $0) } ?? AppGroup.defaults
    }

    public func load() -> [Int64] {
        (defaults.array(forKey: Self.key) ?? []).compactMap { ($0 as? NSNumber)?.int64Value }
    }

    public func save(_ readings: [Int64]) {
        defaults.set(readings.map { NSNumber(value: $0) }, forKey: Self.key)
    }
}

/// Readings in memory only: tests, previews.
public final class MemoryClockOffsetStore: ClockOffsetStore {
    private let readings: Mutex<[Int64]>

    public init(_ readings: [Int64] = []) {
        self.readings = Mutex(readings)
    }

    public func load() -> [Int64] { readings.withLock { $0 } }
    public func save(_ readings: [Int64]) { self.readings.withLock { $0 = readings } }
}

public final class ClockOffset: Sendable {
    /// A reading from a slower round trip is too loose to keep.
    public static let maxRTT: Int64 = 1500
    public static let keep = 7

    public static let shared = ClockOffset()

    private let store: any ClockOffsetStore
    private let state: Mutex<[Int64]>

    public init(store: any ClockOffsetStore = DefaultsClockOffsetStore()) {
        self.store = store
        state = Mutex(Array(store.load().suffix(Self.keep)))
    }

    /// Records one reading from an answer; `sent` and `received` are the
    /// device's epoch ms either side of the request.
    public func observe(sent: Int64, received: Int64, header: String?) {
        guard let header, let server = Double(header.trimmingCharacters(in: .whitespaces)), server.isFinite,
              received - sent <= Self.maxRTT, received >= sent
        else { return }
        // Math.round: halves go up.
        let reading = Int64((server - Double(sent + received) / 2 + 0.5).rounded(.down))
        let kept = state.withLock { r in
            r = Array((r + [reading]).suffix(Self.keep))
            return r
        }
        store.save(kept)
    }

    /// The readings kept, oldest first.
    public var readings: [Int64] { state.withLock { $0 } }

    /// Server time minus device time, in ms; 0 until measured.
    public var current: Int64 {
        let r = readings.sorted()
        return r.isEmpty ? 0 : r[r.count / 2]
    }

    /// Epoch ms now, as Date.now() gives it.
    static func nowMs() -> Int64 {
        Int64((Date().timeIntervalSince1970 * 1000).rounded(.down))
    }
}
