import BandKit
import Foundation

/// The characteristic a notification came in on.
public enum Channel: Sendable, Hashable, CaseIterable {
    /// Command responses (`…0003`).
    case response
    /// Events (`…0004`).
    case events
    /// History and live data (`…0005`).
    case data

    /// The channel for a characteristic of `gen`'s service, in either letter
    /// case, or nil for the command characteristic and anything else.
    public init?(gen: Gen, characteristicUUID: String) {
        switch characteristicUUID.lowercased() {
        case gen.responseUUID: self = .response
        case gen.eventsUUID: self = .events
        case gen.dataUUID: self = .data
        default: return nil
        }
    }
}

/// One connection's sync, as a pure state machine: notifications and write
/// results in, writes out. The app owns the Bluetooth; this owns the order.
///
/// This is the one place the save-before-ack rule lives: a batch's
/// acknowledgement is queued only after `save` has returned, and never if it
/// throws. Writes go one at a time, each after the last one's response.
public struct SyncDriver: Sendable {
    public enum Phase: Sendable, Equatable {
        case idle, draining, failed
    }

    /// What the app does after a notification.
    public enum Output: Sendable, Equatable {
        case none
        /// Write this to the command characteristic, with response.
        case write(Data)
        /// The band is drained. Write the data too, if any: a last ack still to go.
        case done(write: Data?)
        /// The drain stopped; nothing more is acknowledged. Disconnect, and
        /// the band sends the unacknowledged batch again next time.
        case failed(String)
    }

    public let gen: Gen
    public private(set) var phase = Phase.idle
    /// Why the phase is `.failed`.
    public private(set) var failure: String?
    public private(set) var lastFrameAt: Date?
    /// When the band was last drained to the end.
    public private(set) var lastSync: Date?
    /// Frames saved in this drain.
    public private(set) var savedFrames = 0
    /// How long a drain may go without a frame before it counts as stalled.
    public var stallAfter: TimeInterval = 30

    private var session: SyncSession
    private var reassemblers: [Channel: Reassembler]
    private var queue: [Data] = []
    private var inFlight = false
    private var beganAt: Date?

    public init(gen: Gen) {
        self.gen = gen
        session = SyncSession(gen: gen)
        reassemblers = Self.fresh(gen)
    }

    /// Opens a drain and returns the first write. Nil while one is running.
    public mutating func begin(now: Date) -> Data? {
        guard phase != .draining else { return nil }
        session = SyncSession(gen: gen)
        reassemblers = Self.fresh(gen)
        queue = session.start(now: now)
        inFlight = false
        phase = .draining
        failure = nil
        savedFrames = 0
        beganAt = now
        return next()
    }

    /// Call when a write's response arrives. Returns the next write, if any.
    public mutating func didWrite(error: (any Error)?) -> Data? {
        inFlight = false
        if let error {
            fail("write failed: \(error.localizedDescription)")
            return nil
        }
        return phase == .failed ? nil : next()
    }

    /// Takes one notification. Each batch goes to `save` before its ack is
    /// queued; a `save` that throws fails the drain.
    public mutating func receive(_ chunk: Data, on channel: Channel, now: Date,
                                 save: ([Data]) throws -> Void) -> Output {
        guard phase == .draining else { return .none }
        let frames = reassemblers[channel]!.feed(chunk)
        if !frames.isEmpty { lastFrameAt = now }
        for f in frames {
            switch session.receive(f) {
            case .none:
                continue
            case let .batch(batch, ack):
                do { try save(batch) } catch { return fail("save failed: \(error.localizedDescription)") }
                savedFrames += batch.count
                queue.append(ack)
            case let .complete(rest):
                if !rest.isEmpty {
                    do { try save(rest) } catch { return fail("save failed: \(error.localizedDescription)") }
                    savedFrames += rest.count
                }
                phase = .idle
                lastSync = now
                return .done(write: next())
            }
        }
        return next().map(Output.write) ?? .none
    }

    /// The band went away. What it sent since the last ack is dropped: it
    /// sends that again next time.
    public mutating func disconnected() {
        _ = session.drainPending()
        reassemblers = Self.fresh(gen)
        queue = []
        inFlight = false
        phase = .idle
        beganAt = nil
    }

    /// Draining, with nothing heard for `stallAfter` since the last frame or
    /// the start, whichever is later.
    public func isStalled(now: Date) -> Bool {
        guard phase == .draining, let beganAt else { return false }
        let last = max(beganAt, lastFrameAt ?? beganAt)
        return now.timeIntervalSince(last) > stallAfter
    }

    /// The next queued write, if none is in flight.
    private mutating func next() -> Data? {
        guard !inFlight, !queue.isEmpty else { return nil }
        inFlight = true
        return queue.removeFirst()
    }

    @discardableResult
    private mutating func fail(_ why: String) -> Output {
        phase = .failed
        failure = why
        queue = []
        return .failed(why)
    }

    private static func fresh(_ gen: Gen) -> [Channel: Reassembler] {
        Dictionary(uniqueKeysWithValues: Channel.allCases.map { ($0, Reassembler(gen: gen)) })
    }
}
