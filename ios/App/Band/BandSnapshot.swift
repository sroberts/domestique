import BandKit
import BandSync
import Foundation

/// Everything the screens show about the band, sent by `BandCentral` on
/// every change.
struct BandSnapshot: Sendable, Equatable {
    enum Bluetooth: Sendable, Equatable {
        /// Not known yet, or resetting.
        case unknown
        case unsupported, unauthorized, off, on
    }

    enum Connection: Sendable, Equatable {
        /// No band paired, or Bluetooth is off.
        case none
        /// Waiting for the band to come into range. Never times out.
        case connecting
        /// Connected, still finding the band's characteristics.
        case connected
        /// Subscribed and idle between drains.
        case ready
        case draining
    }

    /// A band found while scanning.
    struct Found: Sendable, Equatable, Identifiable {
        var id: UUID
        var name: String
        var gen: Gen
        var rssi: Int
    }

    enum UploadStatus: Sendable, Equatable {
        /// Nothing tried since launch.
        case none
        /// The last run finished; `batches` went up in it.
        case ok(batches: Int, at: Date)
        case failed(String)
    }

    var bluetooth = Bluetooth.unknown
    var paired: PairedBand?
    var connection = Connection.none
    var lastSync: Date?
    /// Batches saved on the phone that Domestique hasn't confirmed.
    var pending = 0
    var upload = UploadStatus.none
    var uploading = false
    var scanning = false
    var found: [Found] = []
    /// The last thing that went wrong with the band, in plain words.
    var error: String?
    /// After failures in a row, when the next drain or reconnect is tried.
    var retryAt: Date?
    /// The band is streaming live heart rate (`BandModel.liveBPM`).
    var liveHR = false
}

extension UploadFailure {
    /// What went wrong, for the status sheet.
    var message: String {
        switch self {
        case .notConfigured: "Add a server and token in Settings."
        case .status(let code) where code == 401 || (300..<400).contains(code): "Token not accepted."
        case .status(let code): "Server answered \(code)."
        case .network: "Couldn't reach Domestique. Check that the phone is on the tailnet."
        case .badBody: "Token not accepted."
        case .store: "Uploaded, but the phone couldn't file it. It goes again next time."
        }
    }
}
