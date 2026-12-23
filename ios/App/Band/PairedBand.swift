import BandKit
import Foundation

/// The band this phone keeps connected, in UserDefaults. `id` is the
/// peripheral identifier iOS gave it, which is stable on this phone only.
struct PairedBand: Codable, Sendable, Equatable {
    var id: UUID
    var gen: Gen
    var name: String

    private static let key = "band.paired"

    static func load() -> PairedBand? {
        guard let d = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(PairedBand.self, from: d)
    }

    static func save(_ band: PairedBand?) {
        if let band, let d = try? JSONEncoder().encode(band) {
            UserDefaults.standard.set(d, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

extension Gen {
    /// The model as Whoop sells it.
    var model: String {
        switch self {
        case .four: "WHOOP 4.0"
        case .five: "WHOOP 5.0"
        }
    }
}
