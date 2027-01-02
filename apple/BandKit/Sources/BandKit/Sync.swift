import Foundation

/// Packet types (inner[0]).
public enum PacketType {
    public static let command: UInt8 = 0x23
    public static let commandResponse: UInt8 = 0x24
    public static let historical: UInt8 = 0x2F
    public static let event: UInt8 = 0x30
    public static let metadata: UInt8 = 0x31
}

/// The command opcodes the app may send, and no others: reads, the clock,
/// the drain and live heart rate. Anything that writes the band's flash,
/// reboots or powers it down, or runs its radio or LEDs hot (high-frequency
/// sync, persistent optical, ship mode, DFU, firmware loads) can't be built.
/// A command joins `allowed` only with a test that sends it.
public enum Opcode {
    public static let linkValid: UInt8 = 0x01
    public static let toggleRealtimeHR: UInt8 = 0x03
    public static let setClock: UInt8 = 0x0A
    public static let getClock: UInt8 = 0x0B
    public static let abortHistorical: UInt8 = 0x14
    public static let sendHistorical: UInt8 = 0x16
    public static let historicalResult: UInt8 = 0x17
    public static let getBatteryLevel: UInt8 = 0x1A
    public static let getDataRange: UInt8 = 0x22
    public static let getHelloHarvard: UInt8 = 0x23
    public static let getAlarmTime: UInt8 = 0x43
    public static let getAdvertisingNameHarvard: UInt8 = 0x4C
    public static let getHello: UInt8 = 0x91

    static let allowed: Set<UInt8> = [
        linkValid, toggleRealtimeHR, setClock, getClock, abortHistorical, sendHistorical,
        historicalResult, getBatteryLevel, getDataRange, getHelloHarvard, getAlarmTime,
        getAdvertisingNameHarvard, getHello,
    ]
}

public enum Command {
    /// A framed command, or nil for an opcode not on the allowlist.
    public static func build(_ gen: Gen, seq: UInt8, opcode: UInt8, payload: [UInt8] = [0]) -> Data? {
        guard Opcode.allowed.contains(opcode) else { return nil }
        return Envelope.build(gen, [PacketType.command, seq, opcode] + payload)
    }

    /// Sets the band's clock. A band whose battery died counts from 1970
    /// until this is sent.
    public static func setClock(_ gen: Gen, seq: UInt8, date: Date) -> Data {
        var p: [UInt8] = []
        p.appendLE(UInt32(clamping: Int64(date.timeIntervalSince1970)))
        p.appendLE(UInt32(0))
        return build(gen, seq: seq, opcode: Opcode.setClock, payload: p)!
    }

    /// Acknowledges a batch: the band resends it until this arrives.
    public static func ack(_ gen: Gen, seq: UInt8, token: Data) -> Data {
        build(gen, seq: seq, opcode: Opcode.historicalResult, payload: [0x01] + Array(token))!
    }
}

/// What the app must do next, from `SyncSession.receive`.
public enum SyncStep: Equatable, Sendable {
    /// Nothing yet.
    case none
    /// Save `frames` durably, then write `ack` to the command characteristic
    /// (with response). Never the other way round.
    case batch(frames: [Data], ack: Data)
    /// The band is drained. Save `frames`; nothing to acknowledge.
    case complete(frames: [Data])
}

/// One drain of the band's history, as a pure state machine: frames in,
/// steps out. The app owns the Bluetooth and the storage.
public struct SyncSession: Sendable {
    public let gen: Gen
    private var seq: UInt8 = 0
    private var pending: [Data] = []
    public private(set) var batches = 0
    public private(set) var isComplete = false

    public init(gen: Gen) { self.gen = gen }

    /// The commands that open a drain, in order: set the clock, then the
    /// opening sequence ending in SEND_HISTORICAL_DATA. Write each with
    /// response and wait for it before the next.
    ///
    /// The 4.0's sequence matches packets captured from a real band. The
    /// 5.0's is unverified: the same requests, with its own hello.
    public mutating func start(now: Date) -> [Data] {
        var out = [Command.setClock(gen, seq: next(), date: now)]
        let steps: [(UInt8, [UInt8])] = switch gen {
        case .four: [
                (Opcode.getHelloHarvard, [0]), (Opcode.getAdvertisingNameHarvard, [0]),
                (Opcode.getDataRange, [0]), (Opcode.getAlarmTime, [1]), (Opcode.sendHistorical, [0]),
            ]
        case .five: [(Opcode.getHello, [1]), (Opcode.getDataRange, [0]), (Opcode.sendHistorical, [0])]
        }
        for (op, payload) in steps {
            out.append(Command.build(gen, seq: next(), opcode: op, payload: payload)!)
        }
        return out
    }

    /// Takes one frame from the data, event or response characteristic.
    public mutating func receive(_ f: Frame) -> SyncStep {
        guard !isComplete else { return .none }
        pending.append(f.raw)
        guard f.type == PacketType.metadata, f.inner.count >= 3 else { return .none }
        let inner = [UInt8](f.inner)
        switch inner[2] {
        case 2 where inner.count >= 21: // HistoryEnd
            let token = Data(inner[13..<21])
            defer { pending = []; batches += 1 }
            return .batch(frames: pending, ack: Command.ack(gen, seq: next(), token: token))
        case 3: // HistoryComplete
            isComplete = true
            defer { pending = [] }
            return .complete(frames: pending)
        default:
            return .none
        }
    }

    /// Frames received since the last batch, for when the band goes quiet
    /// or disconnects mid-batch. They're unacknowledged, so the band sends
    /// them again next time; keeping them is optional.
    public mutating func drainPending() -> [Data] {
        defer { pending = [] }
        return pending
    }

    private mutating func next() -> UInt8 {
        defer { seq &+= 1 }
        return seq
    }
}
