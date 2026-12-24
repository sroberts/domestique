import Foundation

// Numbers, times and labels as the PWA writes them (format.ts). The PWA
// formats with a fixed en-GB locale in the device's time zone, so these take a
// Calendar (for its time zone) and keep the locale fixed. JavaScript's
// rounding and toFixed differ from Swift's at the halves, so both are ported
// too: the same number reads the same on every screen.
public enum Format {
    /// en-GB, as every Intl formatter in the PWA is.
    static let locale = Locale(identifier: "en_GB")

    // MARK: - JavaScript's numbers

    /// `Math.round`: halves go up, towards +∞ (-2.5 is -2).
    public static func jsRound(_ x: Double) -> Double {
        guard x.isFinite else { return x }
        let down = x.rounded(.down)
        let r = x - down >= 0.5 ? down + 1 : down
        // From -0.5 up to 0 it is -0, as JavaScript keeps the sign.
        return r == 0 && x.sign == .minus ? -0.0 : r
    }

    /// `Number.prototype.toFixed`: from the double's exact value, with an
    /// exact half going up, so 0.25 is "0.3" where printf says "0.2".
    public static func fixed(_ x: Double, _ digits: Int) -> String {
        if x.isNaN { return "NaN" }
        if x.isInfinite { return x < 0 ? "-Infinity" : "Infinity" }
        if abs(x) >= 1e21 { return numberText(x) }
        let negative = x < 0
        // Every double past about 2^-60 prints exactly in 100 places.
        let exact = String(format: "%.100f", abs(x))
        let parts = exact.split(separator: ".", omittingEmptySubsequences: false)
        var whole = Array(parts[0])
        let frac = Array(parts.count > 1 ? parts[1] : "")
        var kept = Array(frac.prefix(digits))
        while kept.count < digits { kept.append("0") }
        if digits < frac.count, let next = frac[digits].wholeNumberValue, next >= 5 {
            var all = whole + kept
            var i = all.count - 1
            while i >= 0 {
                if all[i] == "9" {
                    all[i] = "0"
                    i -= 1
                } else {
                    all[i] = Character(String(all[i].wholeNumberValue! + 1))
                    break
                }
            }
            if i < 0 { all.insert("1", at: 0) }
            whole = Array(all.prefix(all.count - digits))
            kept = Array(all.suffix(digits))
        }
        let body = digits > 0 ? String(whole) + "." + String(kept) : String(whole)
        return negative ? "-" + body : body
    }

    /// `String(n)` for a number: whole numbers without a point, others in
    /// their shortest form ("1.5").
    public static func numberText(_ x: Double) -> String {
        if x.isNaN { return "NaN" }
        if x.isInfinite { return x < 0 ? "-Infinity" : "Infinity" }
        if x == x.rounded(.towardZero) && abs(x) < 1e21 {
            return x == 0 ? "0" : String(format: "%.0f", x)
        }
        return x.description
    }

    /// `n.toLocaleString('en-GB')` for a whole number: "3,120".
    static func grouped(_ x: Double) -> String {
        if x.isNaN { return "NaN" }
        if x.isInfinite { return x < 0 ? "-∞" : "∞" }
        let digits = String(format: "%.0f", abs(x))
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        // Intl writes negative zero as "-0", as Math.round(-0.3) gives.
        return x.sign == .minus ? "-" + out : out
    }

    // MARK: - Weights and sets

    /// "BW" for bodyweight, "100", "102.5".
    public static func weight(_ kg: Double) -> String {
        if kg == 0 { return "BW" }
        return kg == kg.rounded(.towardZero) ? numberText(kg) : fixed(kg, 1)
    }

    /// "6 × 100 kg", or "6 × BW" for bodyweight.
    public static func setText(_ reps: Int, _ kg: Double) -> String {
        kg == 0 ? "\(reps) × BW" : "\(reps) × \(weight(kg)) kg"
    }

    /// "1 round", "4 rounds".
    public static func roundsText(_ n: Int) -> String {
        "\(n) \(n == 1 ? "round" : "rounds")"
    }

    // MARK: - Durations

    /// m:ss, or h:mm:ss past an hour.
    public static func clock(_ totalSeconds: Double) -> String {
        let s = whole(max(0, totalSeconds.rounded(.down)))
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = pad2(s % 60)
        return h > 0 ? "\(h):\(pad2(m)):\(sec)" : "\(m):\(sec)"
    }

    public static func clock(_ totalSeconds: Int) -> String { clock(Double(totalSeconds)) }

    /// A stretch of time that mustn't read as a clock: "8h 09", "48 min".
    public static func hm(_ totalSeconds: Double) -> String {
        let min = whole(jsRound(abs(totalSeconds) / 60))
        return min < 60 ? "\(min) min" : "\(min / 60)h \(pad2(min % 60))"
    }

    public static func hm(_ totalSeconds: Int) -> String { hm(Double(totalSeconds)) }

    /// "46 min", "1 h 12 min".
    public static func duration(_ totalSeconds: Double) -> String {
        let min = whole(jsRound(totalSeconds / 60))
        if min < 60 { return "\(min) min" }
        return "\(min / 60) h \(min % 60) min"
    }

    public static func duration(_ totalSeconds: Int) -> String { duration(Double(totalSeconds)) }

    /// "45 s", "5 min", "1:05", "1 h", "1 h 30", for power-curve durations.
    public static func dur(_ s: Int) -> String {
        if s < 60 { return "\(s) s" }
        if s < 3600 { return s % 60 == 0 ? "\(s / 60) min" : clock(s) }
        return s % 3600 == 0 ? "\(s / 3600) h" : "\(s / 3600) h \(Int(jsRound(Double(s % 3600) / 60)))"
    }

    // MARK: - Days and times

    /// "Tue 3 Nov".
    public static func day(_ ms: Int64, calendar: Calendar = .current) -> String {
        day(date(ms), calendar: calendar)
    }

    public static func day(_ d: Date, calendar: Calendar = .current) -> String {
        let style = Date.VerbatimFormatStyle(
            format: "\(weekday: .abbreviated) \(day: .defaultDigits) \(month: .abbreviated)",
            locale: locale, timeZone: calendar.timeZone, calendar: gregorian(calendar)
        )
        return d.formatted(style)
    }

    /// "06:12", on the 24-hour clock.
    public static func time(_ ms: Int64, calendar: Calendar = .current) -> String {
        let style = Date.VerbatimFormatStyle(
            format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            locale: locale, timeZone: calendar.timeZone, calendar: gregorian(calendar)
        )
        return date(ms).formatted(style)
    }

    /// "Thursday".
    static func weekday(_ d: Date, calendar: Calendar) -> String {
        let style = Date.VerbatimFormatStyle(
            format: "\(weekday: .wide)", locale: locale, timeZone: calendar.timeZone, calendar: gregorian(calendar)
        )
        return d.formatted(style)
    }

    /// Relative day: "Today", "Yesterday", "Sat 31 Oct".
    public static func relDay(_ ms: Int64, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = daysBetween(date(ms), now, calendar: calendar)
        if days == 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        return day(ms, calendar: calendar)
    }

    /// Whole calendar days from `from`'s day to `to`'s, across clock changes.
    static func daysBetween(_ from: Date, _ to: Date, calendar: Calendar) -> Int {
        let a = calendar.startOfDay(for: from).timeIntervalSince1970
        let b = calendar.startOfDay(for: to).timeIntervalSince1970
        return Int(jsRound((b - a) / 86400))
    }

    // MARK: - Numbers

    /// "12,345", rounded to a whole number.
    public static func thousands(_ n: Double) -> String {
        grouped(jsRound(n))
    }

    /// Kilometres from metres: "42.2", or "123" from 100 km up.
    public static func km(_ m: Double) -> String {
        let v = m / 1000
        return v >= 100 ? fixed(v, 0) : fixed(v, 1)
    }

    /// Whoop's bands: "green" 67+, "yellow" 34-66, "red" 0-33.
    public static func recoveryBand(_ score: Double) -> String {
        if score >= 67 { return "green" }
        if score >= 34 { return "yellow" }
        return "red"
    }

    // MARK: - Labels

    public static let sportLabel: [String: String] = [
        "ride": "Ride",
        "virtual_ride": "Indoor ride",
        "run": "Run",
        "walk": "Walk",
        "hike": "Hike",
        "swim": "Swim",
        "strength": "Strength",
        "other": "Workout",
    ]

    public static let sourceLabel: [String: String] = [
        "wahoo": "Wahoo",
        "zwift": "Zwift",
        "whoop": "Whoop",
        "garmin": "Garmin",
        "strava": "Strava",
        "app": "Domestique",
        "upload": "Upload",
        "watch": "Folder",
        "device": "Device",
    ]

    public enum SportGroup: String, Hashable, Sendable {
        case ride, strength, other
    }

    public static func sportGroup(_ s: String) -> SportGroup {
        if s == "ride" || s == "virtual_ride" { return .ride }
        if s == "strength" { return .strength }
        return .other
    }

    // MARK: - Helpers

    static func date(_ ms: Int64) -> Date {
        Date(timeIntervalSince1970: Double(ms) / 1000)
    }

    /// A rounded double as an Int; 0 for NaN or ±∞, which never reach a screen.
    static func whole(_ x: Double) -> Int {
        x.isFinite ? Int(x) : 0
    }

    static func pad2(_ n: Int) -> String {
        n < 10 && n >= 0 ? "0\(n)" : "\(n)"
    }

    /// Intl's en-GB is Gregorian, whatever the device's calendar.
    static func gregorian(_ calendar: Calendar) -> Calendar {
        var g = Calendar(identifier: .gregorian)
        g.timeZone = calendar.timeZone
        g.locale = locale
        return g
    }
}
