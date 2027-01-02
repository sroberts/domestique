import Foundation

/// What a widget says, worked out from the last `WidgetSnapshot`. Kept here,
/// apart from the views, so the words and the states are tested: no
/// snapshot yet, one from today, or one from an earlier day (the app hasn't
/// opened since midnight). An earlier day's call isn't shown as today's.
public struct WidgetContent: Hashable, Sendable {
    public enum Freshness: Hashable, Sendable {
        /// The app hasn't written a snapshot (or the App Group is missing).
        case none
        case today
        /// The snapshot is from before today.
        case earlier
    }

    public var freshness: Freshness
    /// Whoop's recovery, 0–100, when today is scored.
    public var recoveryScore: Int?
    /// The day's call ("Go hard today"), or what to do to get one.
    public var verdict: String
    /// "Sat 5 Dec" for the snapshot's day; empty without one.
    public var dayLabel: String
    public var planKind: WidgetSnapshot.PlanKind?
    /// The workout or ride, "Rest day", or what to do to get the plan.
    public var planTitle: String
    /// "Lift", "Ride", "Rest": the data label over the plan.
    public var planLabel: String
    /// "62 ms", "48 bpm" when today has them.
    public var hrvText: String?
    public var restingHRText: String?
    /// Where a tap goes. Today has the call, the plan and Start.
    public var route: Route { .today }

    public static let openPrompt = "Open Domestique"

    public init(snapshot: WidgetSnapshot?, now: Date, calendar: Calendar = .current) {
        guard let s = snapshot else {
            self.init(freshness: .none, verdict: Self.openPrompt, dayLabel: "", planTitle: Self.openPrompt, planLabel: "Today")
            return
        }
        let day = Self.date(s.date, calendar: calendar).map { Format.day($0, calendar: calendar) } ?? s.date
        guard s.date == localDate(now, calendar: calendar) else {
            self.init(
                freshness: .earlier, verdict: "Open Domestique for today's call", dayLabel: day,
                planTitle: "Open Domestique for today's plan", planLabel: "Today")
            return
        }
        let title = s.planTitle?.trimmingCharacters(in: .whitespaces) ?? ""
        let plan: (label: String, title: String) = switch s.planKind {
        case .strength: ("Lift", title.isEmpty ? "Workout" : title)
        case .ride: ("Ride", title.isEmpty ? "Ride" : title)
        case .rest: ("Rest", "Rest day")
        }
        self.init(
            freshness: .today, recoveryScore: s.recoveryScore.map { min(100, max(0, $0)) },
            verdict: s.readinessTitle.isEmpty ? "Today" : s.readinessTitle, dayLabel: day, planKind: s.planKind,
            planTitle: plan.title, planLabel: plan.label,
            hrvText: s.hrvMs.map { "\(Int($0.rounded())) ms" }, restingHRText: s.restingHR.map { "\($0) bpm" })
    }

    init(
        freshness: Freshness, recoveryScore: Int? = nil, verdict: String, dayLabel: String,
        planKind: WidgetSnapshot.PlanKind? = nil, planTitle: String, planLabel: String, hrvText: String? = nil,
        restingHRText: String? = nil
    ) {
        self.freshness = freshness
        self.recoveryScore = recoveryScore
        self.verdict = verdict
        self.dayLabel = dayLabel
        self.planKind = planKind
        self.planTitle = planTitle
        self.planLabel = planLabel
        self.hrvText = hrvText
        self.restingHRText = restingHRText
    }

    /// "72%", or "–" when today isn't scored.
    public var scoreText: String { recoveryScore.map { "\($0)%" } ?? "–" }

    /// The Lock Screen's one line: "72% · Lower A".
    public var inlineText: String {
        guard freshness == .today else { return Self.openPrompt }
        return recoveryScore.map { "\($0)% · \(planTitle)" } ?? planTitle
    }

    /// What VoiceOver says for the readiness widget.
    public var readinessAccessibility: String {
        guard freshness == .today else { return verdict }
        let score = recoveryScore.map { "Recovery \($0)%, \(Self.band($0))" } ?? "Recovery not scored yet"
        return "\(score). \(verdict). Today: \(planTitle)."
    }

    /// What VoiceOver says for the plan widget.
    public var planAccessibility: String {
        guard freshness == .today else { return planTitle }
        return planKind == .rest ? "Today: rest day." : "Today: \(planLabel.lowercased()), \(planTitle)."
    }

    /// Whoop's band word, said beside the score since colour alone says nothing.
    public static func band(_ score: Int) -> String {
        score >= 67 ? "green" : score >= 34 ? "amber" : "red"
    }

    /// The next local midnight: when today's snapshot turns into an earlier
    /// day's, so the timeline has an entry there.
    public static func nextDay(after now: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(24 * 3600)
    }

    private static func date(_ ymd: String, calendar: Calendar) -> Date? {
        let p = ymd.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.gregorian(like: calendar).date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }
}
