import Foundation

// Gear's labels and small helpers (gear.ts); the types are in Models/Gear.
public enum GearLogic {
    public static let kindLabel: [ComponentKind: String] = [
        .chain: "Chain",
        .tyres: "Tyres",
        .cassette: "Cassette",
        .brakePads: "Brake pads",
        .other: "Other part",
    ]

    /// Typical replacement distances, km: a starting point the athlete edits.
    public static let kindLifeKm: [ComponentKind: Int] = [
        .chain: 3000,
        .tyres: 4000,
        .cassette: 10000,
        .brakePads: 2000,
        .other: 0,
    ]

    public static let statusLabel: [GearStatus: String] = [.ok: "OK", .soon: "Soon", .due: "Due"]

    /// A new id: the prefix and 18 random hex digits.
    public static func newID(_ prefix: String) -> String {
        var g = SystemRandomNumberGenerator()
        return prefix + (0..<9).map { _ in
            let b = UInt8.random(in: .min ... .max, using: &g)
            return (b < 16 ? "0" : "") + String(b, radix: 16)
        }.joined()
    }

    /// "3,120". Whole kilometres from metres.
    public static func kmWhole(_ m: Double) -> String {
        Format.thousands(m / 1000)
    }

    /// Local midnight of a YYYY-MM-DD date, as epoch ms.
    public static func dateToMs(_ d: String, calendar: Calendar = .current) -> Int64 {
        guard case let (y, m, day)? = Rides.ymd(d), let t = Calendar.gregorian(like: calendar).date(from: DateComponents(year: y, month: m, day: day)) else { return 0 }
        return Int64((t.timeIntervalSince1970 * 1000).rounded())
    }

    /// The local YYYY-MM-DD of an epoch ms.
    public static func msToDate(_ ms: Int64, calendar: Calendar = .current) -> String {
        let c = Calendar.gregorian(like: calendar).dateComponents([.year, .month, .day], from: Format.date(ms))
        return Rides.ymdText(c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
