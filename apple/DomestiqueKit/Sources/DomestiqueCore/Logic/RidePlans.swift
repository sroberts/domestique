import Foundation

// Planned rides (rides.ts): the words and numbers Today and the plan sheet show.

/// The plan sheet's fields as typed, before they're checked.
public struct RideForm: Hashable, Sendable {
    public var date: String
    public var name: String
    public var kind: RideKind
    public var minutes: String
    public var intensity: RideIntensity
    public var tss: String
    public var notes: String

    public init(date: String, name: String, kind: RideKind, minutes: String, intensity: RideIntensity, tss: String, notes: String) {
        self.date = date
        self.name = name
        self.kind = kind
        self.minutes = minutes
        self.intensity = intensity
        self.tss = tss
        self.notes = notes
    }
}

public enum Rides {
    public struct IntensityText: Hashable, Sendable {
        public var k: RideIntensity
        public var label: String
        public var hint: String
    }

    public static let intensities: [IntensityText] = [
        IntensityText(k: .recovery, label: "Recovery", hint: "Zone 1, spin the legs"),
        IntensityText(k: .endurance, label: "Endurance", hint: "Zone 2, all day pace"),
        IntensityText(k: .tempo, label: "Tempo", hint: "Zone 3, or sweet spot"),
        IntensityText(k: .threshold, label: "Threshold", hint: "Efforts around FTP"),
        IntensityText(k: .vo2, label: "VO2 max", hint: "Short, hard efforts above FTP"),
    ]

    public static func intensityLabel(_ k: RideIntensity) -> String {
        intensities.first { $0.k == k }?.label ?? ""
    }

    /// "90 min", "2 h 30", "2 h".
    public static func minutesText(_ min: Int) -> String {
        if min < 60 { return "\(min) min" }
        let h = min / 60
        let m = min % 60
        return m != 0 ? "\(h) h \(Format.pad2(m))" : "\(h) h"
    }

    /// "Indoor · 90 min · Threshold · 95 TSS".
    public static func rideMeta(_ p: RidePlan, withKind: Bool = true) -> String {
        var parts = [minutesText(p.durationMin)]
        if withKind { parts.insert(p.kind == .indoor ? "Indoor" : "Outdoor", at: 0) }
        if p.intensity != .unset { parts.append(intensityLabel(p.intensity)) }
        if p.tss > 0 { parts.append("\(p.tss) TSS") }
        return parts.joined(separator: " · ")
    }

    /// The YYYY-MM-DD n days after date, in calendar days. An unreadable date
    /// comes back as it was.
    public static func addDays(_ date: String, _ n: Int) -> String {
        guard case let (y, m, d)? = ymd(date) else { return date }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        guard let t = utc.date(from: DateComponents(year: y, month: m, day: d + n)) else { return date }
        let c = utc.dateComponents([.year, .month, .day], from: t)
        return ymdText(c.year!, c.month!, c.day!)
    }

    /// Noon on a YYYY-MM-DD, for formatting it as a day.
    public static func dateMs(_ date: String, calendar: Calendar = .current) -> Int64 {
        guard case let (y, m, d)? = ymd(date),
              let t = Calendar.gregorian(like: calendar).date(from: DateComponents(year: y, month: m, day: d, hour: 12))
        else { return 0 }
        return Int64((t.timeIntervalSince1970 * 1000).rounded())
    }

    /// The form checked: a plan to save, or what's wrong with it.
    public enum FormResult: Hashable, Sendable {
        case plan(RidePlan)
        case problem(String)
    }

    /// The form's values as a plan, or what's wrong with them.
    public static func formToPlan(_ f: RideForm, today: String) -> FormResult {
        let name = f.name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let minutes = jsNumber(f.minutes)
        let tssText = f.tss.trimmingCharacters(in: .whitespacesAndNewlines)
        let tss = tssText.isEmpty ? 0 : jsNumber(tssText)
        if !isDate(f.date) { return .problem("Pick a day.") }
        if f.date < today { return .problem("Pick today or a day to come.") }
        if name.isEmpty { return .problem("Give the ride a name.") }
        if name.utf16.count > 80 { return .problem("Keep the name under 80 characters.") }
        if !isInteger(minutes) || minutes < 10 || minutes > 600 { return .problem("Length is 10 to 600 minutes.") }
        if !isInteger(tss) || tss < 0 || tss > 600 { return .problem("Target TSS is a whole number up to 600, or blank.") }
        return .plan(RidePlan(
            date: f.date, name: name, kind: f.kind, durationMin: Int(minutes), tss: Int(tss), intensity: f.intensity,
            notes: f.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        ))
    }

    /// "34 min in zone 4.", the time a ride spent at the planned intensity.
    public static func zoneText(zone: Int?, zoneSeconds: Int?) -> String {
        guard let zone, zone != 0, let zoneSeconds else { return "" }
        return "\(minutesText(Int(Format.jsRound(Double(zoneSeconds) / 60)))) in zone \(zone)."
    }

    public static func zoneText(_ c: PlanCheck) -> String {
        zoneText(zone: c.zone, zoneSeconds: c.zoneSeconds)
    }

    /// "5 of 7 planned rides ridden as planned; 1 harder, 1 missed."
    public static func spanLine(_ s: PlanSpan) -> String {
        if s.planned == 0 { return "" }
        let head = "\(s.asPlanned) of \(s.planned) planned \(s.planned == 1 ? "ride" : "rides") ridden as planned"
        var rest: [String] = []
        if s.harder != 0 { rest.append("\(s.harder) harder") }
        if s.easier != 0 { rest.append("\(s.easier) easier") }
        if s.short != 0 { rest.append("\(s.short) cut short") }
        if s.planned - s.ridden != 0 { rest.append("\(s.planned - s.ridden) missed") }
        if s.unknown != 0 { rest.append("\(s.unknown) with no power or heart rate") }
        return rest.isEmpty ? "\(head)." : "\(head); \(rest.joined(separator: ", "))."
    }

    // MARK: - Helpers

    static func isDate(_ s: String) -> Bool {
        let c = Array(s.unicodeScalars)
        guard c.count == 10 else { return false }
        return c.enumerated().allSatisfy { i, ch in i == 4 || i == 7 ? ch == "-" : (ch.value >= 48 && ch.value <= 57) }
    }

    static func ymd(_ s: String) -> (Int, Int, Int)? {
        let p = s.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]) else { return nil }
        return (y, m, d)
    }

    static func ymdText(_ y: Int, _ m: Int, _ d: Int) -> String {
        "\(y)-\(Format.pad2(m))-\(Format.pad2(d))"
    }

    static func isInteger(_ x: Double) -> Bool {
        x.isFinite && x == x.rounded(.towardZero)
    }

    /// JavaScript's `Number(s)`: blank is 0, hex/octal/binary literals and
    /// Infinity read, anything else unreadable is NaN.
    static func jsNumber(_ raw: String) -> Double {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return 0 }
        switch s {
        case "Infinity", "+Infinity": return .infinity
        case "-Infinity": return -.infinity
        default: break
        }
        let lower = s.lowercased()
        for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where lower.hasPrefix(prefix) {
            let digits = s.dropFirst(2)
            guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.hexDigitValue.map { $0 < radix } == true }) else { return .nan }
            return digits.reduce(0.0) { $0 * Double(radix) + Double($1.hexDigitValue!) }
        }
        // A plain decimal: digits, one point, an exponent. Swift's Double()
        // would also take hex floats, "nan" and "inf".
        let decimal = #/^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?$/#
        guard s.wholeMatch(of: decimal) != nil, let v = Double(s) else { return .nan }
        return v
    }
}
