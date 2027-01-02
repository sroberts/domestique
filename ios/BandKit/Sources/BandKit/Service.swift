/// The band's Bluetooth service and characteristics (docs/band.md, Envelopes).
/// Plain strings, so BandKit stays free of CoreBluetooth: the app wraps them
/// in `CBUUID`.
extension Gen {
    /// The service the band advertises.
    public var serviceUUID: String {
        switch self {
        case .four: "61080001-8d6d-82b8-614a-1c8cb0f8dcc6"
        case .five: "fd4b0001-cce1-4033-93ce-002d5875f58a"
        }
    }

    /// Commands to the band. Write with response.
    public var commandUUID: String { characteristic("0002") }
    /// Command responses, as notifications.
    public var responseUUID: String { characteristic("0003") }
    /// Events, as notifications.
    public var eventsUUID: String { characteristic("0004") }
    /// History and live data, as notifications.
    public var dataUUID: String { characteristic("0005") }

    /// The generation that advertises this service, in either letter case
    /// (`CBUUID.uuidString` is upper case).
    public init?(serviceUUID: String) {
        guard let g = [Gen.four, .five].first(where: { $0.serviceUUID == serviceUUID.lowercased() }) else { return nil }
        self = g
    }

    /// The service's UUID with `n` in place of its `0001`.
    private func characteristic(_ n: String) -> String {
        String(serviceUUID.prefix(4)) + n + String(serviceUUID.dropFirst(8))
    }
}
