import DomestiqueCore
import Foundation

/// The Gear screen's words (Gear.svelte's partStatus, sensorStatus and
/// defaults), kept together so the rows and VoiceOver say the same thing.
enum GearText {
    /// "1,880 km left", "Soon: 120 km left", "Due: 40 km over".
    static func partStatus(_ c: ComponentView) -> String {
        guard c.replaceAtM > 0 else { return "No replace-at distance set" }
        let left = c.replaceAtM - c.distanceM
        switch c.status {
        case .due: return left < 0 ? "Due: \(GearLogic.kmWhole(-left)) km over" : "Due now"
        case .soon: return "Soon: \(GearLogic.kmWhole(left)) km left"
        default: return "\(GearLogic.kmWhole(left)) km left"
        }
    }

    /// The same for a battery, in hours.
    static func sensorStatus(_ s: SensorView) -> String {
        let left = s.batteryLifeH - Double(s.usedS) / 3600
        switch s.status {
        case .due: return left < 0 ? "Due: \(Format.thousands(-left)) h over" : "Due now"
        case .soon: return "Soon: \(Format.thousands(left)) h left"
        default: return "\(Format.thousands(left)) h left"
        }
    }

    /// Which rides a bike takes when they come in without one; "" for none.
    static func defaults(_ b: BikeView) -> String {
        switch (b.defaultRide, b.defaultVirtual) {
        case (true, true): "Default for all rides"
        case (true, false): "Default for outdoor rides"
        case (false, true): "Default for indoor rides"
        default: ""
        }
    }

    /// Whole hours from seconds: "12".
    static func hours(_ s: Int) -> String {
        Format.thousands(Double(s) / 3600)
    }

    static func rides(_ n: Int) -> String {
        "\(Format.thousands(Double(n))) \(n == 1 ? "ride" : "rides")"
    }

    /// The kind's name: "Chain".
    static func kind(_ k: ComponentKind) -> String {
        GearLogic.kindLabel[k] ?? "Part"
    }

    /// What a failed write says, as the PWA does. Writes are online only.
    static func saveError(_ error: any Error) -> String {
        switch error as? APIError {
        case .auth?, .notConfigured?: "Sign in again to save."
        case .offline?: "Couldn't save: no connection. Gear changes need the Mac Mini."
        default: "Couldn't save: \(error.localizedDescription)"
        }
    }
}

/// Distances and hours as typed into a field: the PWA's kmNum, which keeps
/// the digits and the point and reads "3,000" as 3000.
enum GearNumber {
    /// The value typed, 0 when blank; nil when it isn't a number at all.
    static func parse(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return 0 }
        guard t.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," || $0 == " " }) else { return nil }
        let digits = t.filter { $0.isNumber || $0 == "." }
        guard let v = Double(digits), v.isFinite else { return digits.isEmpty ? 0 : nil }
        return max(0, v)
    }

    /// Whole km from metres for a field, "" for none.
    static func kmField(_ m: Double) -> String {
        m > 0 ? String(Int((m / 1000).rounded())) : ""
    }

    /// A whole number for a field: "400".
    static func field(_ v: Double) -> String {
        v.rounded() == v ? String(Int(v)) : String(v)
    }
}

/// Dates picked in the editors, as the PWA's `when`: today means now (so a
/// ride later today counts), any other day its local midnight.
enum GearDate {
    static func ms(_ d: Date, now: Date = .now, calendar: Calendar = .current) -> Int64 {
        if calendar.isDate(d, inSameDayAs: now) { return Int64((now.timeIntervalSince1970 * 1000).rounded()) }
        return Int64((calendar.startOfDay(for: d).timeIntervalSince1970 * 1000).rounded())
    }

    static func date(_ ms: Int64) -> Date {
        Date(timeIntervalSince1970: Double(ms) / 1000)
    }

    static func nowMs() -> Int64 {
        Int64((Date.now.timeIntervalSince1970 * 1000).rounded())
    }
}
