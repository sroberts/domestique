import Foundation

// Saved workouts' words (templates.ts): a workout's shape before it's opened,
// and why the server refused to delete one.
public enum Templates {
    /// "4 lifts · 1 circuit": the shape of a workout before you open it. A
    /// circuit key on a lone exercise isn't a circuit.
    public static func shapeText(_ ex: [Exercise]) -> String {
        var circuits = Set<String>()
        for (i, e) in ex.enumerated() {
            guard let key = e.circuit, !key.isEmpty else { continue }
            let before = i > 0 ? ex[i - 1].circuit : nil
            let after = i + 1 < ex.count ? ex[i + 1].circuit : nil
            if before == key || after == key { circuits.insert(key) }
        }
        let lifts = "\(ex.count) \(ex.count == 1 ? "lift" : "lifts")"
        guard !circuits.isEmpty else { return lifts }
        return "\(lifts) · \(circuits.count) \(circuits.count == 1 ? "circuit" : "circuits")"
    }

    /// The reason a delete answered 409: "It's today's plan.", or "It's
    /// planned for Tue 3 Nov, Wed 4 Nov." from the dates in the server's
    /// message. The caller retries with clear_plans once the athlete agrees.
    public static func plannedText(_ message: String, calendar: Calendar = .current) -> String {
        if message.contains("today's plan") { return "It's today's plan." }
        let days = dates(in: message).map { Format.day(Rides.dateMs($0, calendar: calendar), calendar: calendar) }
        return "It's planned for \(days.joined(separator: ", "))."
    }

    /// Every YYYY-MM-DD in a string, in order.
    static func dates(in s: String) -> [String] {
        let chars = Array(s.unicodeScalars)
        var out: [String] = []
        var i = 0
        let digit = { (c: Unicode.Scalar) in c.value >= 48 && c.value <= 57 }
        while i + 10 <= chars.count {
            let w = chars[i..<i + 10]
            let ok = w.enumerated().allSatisfy { j, c in j == 4 || j == 7 ? c == "-" : digit(c) }
            if ok {
                out.append(String(String.UnicodeScalarView(w)))
                i += 10
            } else {
                i += 1
            }
        }
        return out
    }
}
