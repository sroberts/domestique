import Foundation

// The check-in after a workout (checkin.ts): the questions' words, and how a
// check-in reads back. Answers are the server's fixed values; only the words
// live here.

/// A question's words and its answers' words.
public struct QuestionText: Hashable, Sendable {
    public struct Answer: Hashable, Sendable {
        public var v: String
        public var label: String
    }

    public var k: Question
    public var label: String
    public var answers: [Answer]
}

public enum CheckInText {
    private static func q(_ k: Question, _ label: String, _ answers: [(String, String)]) -> QuestionText {
        QuestionText(k: k, label: label, answers: answers.map { QuestionText.Answer(v: $0.0, label: $0.1) })
    }

    static let effort = q(.effort, "How hard?", [
        ("easy", "Easy"), ("moderate", "Moderate"), ("hard", "Hard"), ("very_hard", "Very hard"), ("all_out", "All out"),
    ])
    static let legs = q(.legs, "Legs?", [("fresh", "Fresh"), ("normal", "Normal"), ("heavy", "Heavy"), ("dead", "Dead")])
    static let plan = q(.plan, "To plan?", [
        ("more", "Did more"), ("as_planned", "As planned"), ("cut_short", "Cut short"), ("couldnt", "Couldn't"),
    ])
    static let pain = q(.pain, "Anything hurting?", [("none", "Nothing"), ("niggle", "A niggle"), ("pain", "Pain")])
    static let fuel = q(.fuel, "Fuel?", [("good", "Good"), ("low_energy", "Low energy"), ("fuelled_badly", "Fuelled badly")])

    /// A question's words; nil for one this build doesn't know.
    public static func text(_ k: Question) -> QuestionText? {
        switch k {
        case .effort: effort
        case .legs: legs
        case .plan: plan
        case .pain: pain
        case .fuel: fuel
        case .unknown: nil
        }
    }

    /// The words for these questions; a lifting session asks about the body,
    /// not the legs. Questions this build doesn't know are left out.
    public static func questionTexts(_ qs: [Question], session: Bool = false) -> [QuestionText] {
        qs.compactMap { k in
            guard var t = text(k) else { return nil }
            if k == .legs && session { t.label = "Body?" }
            return t
        }
    }

    public static let bodyParts: [QuestionText.Answer] = [
        ("knee", "Knee"), ("back", "Back"), ("hip", "Hip"), ("hamstring", "Hamstring"), ("calf", "Calf"),
        ("quads", "Quads"), ("shoulder", "Shoulder"), ("neck", "Neck"), ("ankle", "Ankle"), ("foot", "Foot"),
        ("wrist", "Wrist"), ("elbow", "Elbow"), ("other", "Other"),
    ].map { QuestionText.Answer(v: $0.0, label: $0.1) }

    static func label(_ k: Question, _ v: String?) -> String {
        text(k)?.answers.first { $0.v == v }?.label ?? ""
    }

    static func partLabel(_ v: String) -> String {
        bodyParts.first { $0.v == v }?.label.lowercased() ?? v
    }

    /// The answer when there is one: nil and "" are both unanswered.
    static func given(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s
    }

    /// Whether anything is answered, or there's a note.
    public static func answered(_ c: CheckIn?) -> Bool {
        guard let c else { return false }
        return [c.effort, c.legs, c.plan, c.pain, c.fuel, c.notes].contains { given($0) != nil }
    }

    /// A check-in read back in a few words: "Hard · legs heavy · niggle: knee".
    public static func feltText(_ c: CheckIn, session: Bool = false) -> String {
        var parts: [String] = []
        if let v = given(c.effort) { parts.append(label(.effort, v)) }
        if let v = given(c.legs) { parts.append("\(session ? "body" : "legs") \(label(.legs, v).lowercased())") }
        if let v = given(c.plan) { parts.append(label(.plan, v).lowercased()) }
        if let p = c.pain, p == "niggle" || p == "pain" {
            let at = (c.where ?? []).map(partLabel).joined(separator: ", ")
            parts.append(at.isEmpty ? p : "\(p): \(at)")
        }
        if let v = given(c.fuel), v != "good" { parts.append(label(.fuel, v).lowercased()) }
        let s = parts.joined(separator: " · ")
        guard let first = s.first else { return "" }
        return first.uppercased() + s.dropFirst()
    }

    static let noun: [String: String] = [
        "ride": "ride", "virtual_ride": "ride", "strength": "session", "run": "run", "walk": "walk", "hike": "hike", "swim": "swim",
    ]

    /// "How was this morning's ride?", "How was yesterday's run?"
    public static func askText(_ sport: String, _ startMs: Int64, now: Date = Date(), calendar: Calendar = .current) -> String {
        let at = Format.date(startMs)
        let noun = Self.noun[sport] ?? "workout"
        let days = Format.daysBetween(at, now, calendar: calendar)
        let h = calendar.component(.hour, from: at)
        let part = h < 12 ? "morning" : h < 17 ? "afternoon" : h < 21 ? "evening" : "night"
        let when: String
        if days == 0 {
            when = part == "night" ? "tonight" : "this \(part)"
        } else if days == 1 {
            when = part == "night" ? "last night" : "yesterday \(part)"
        } else {
            when = Format.weekday(at, calendar: calendar)
        }
        return "How was \(when)'s \(noun)?"
    }
}
