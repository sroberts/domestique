import Foundation

/// When this device's own notifications go, and what they say: rest over,
/// bedtime and the day's call. The server sends the same nudges to browsers
/// through Outpost (internal/nudge); the windows here follow it, so a phone
/// and a browser say the same thing at the same time.
public enum DeviceNotices {
    /// Notification identifiers, also the App Group keys of what was sent.
    public static func restID(_ sessionID: String) -> String { "rest.\(sessionID)" }
    public static func bedtimeID(_ evening: String) -> String { "bedtime.\(evening)" }
    public static func callID(_ day: String) -> String { "call.\(day)" }

    /// The day's call goes from 05:00 until noon, as the server's does.
    public static let callHours = 5..<12
    /// Bedtime goes half an hour before Bed by.
    public static let bedLead: TimeInterval = 30 * 60
    /// Shorter than this and the rest is over before the notice could land.
    public static let restMinimum: TimeInterval = 5

    // MARK: - Rest

    /// What to do with the rest-over notice after a session step.
    public enum RestPlan: Equatable, Sendable {
        case schedule(id: String, at: Date, title: String, body: String)
        case cancel(id: String)
    }

    /// Resting with time left: the notice goes when rest ends. Anything
    /// else (lifting, rest already over) takes it back.
    public static func rest(_ s: SessionLiveState, now: Date) -> RestPlan {
        let id = restID(s.sessionID)
        guard s.phase == .resting, let end = s.restEndsAt, end.timeIntervalSince(now) >= restMinimum else {
            return .cancel(id: id)
        }
        return .schedule(id: id, at: end, title: "Rest's over", body: restBody(s))
    }

    /// "Squat. Set 3 of 4. 6 × 100 kg." The next set, as the screen shows it.
    public static func restBody(_ s: SessionLiveState) -> String {
        [s.exerciseName, s.setLabel, s.targetText]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { $0.hasSuffix(".") ? $0 : $0 + "." }
            .joined(separator: " ")
    }

    /// Follows the live session's updates and says only what changed: heart
    /// rate ticks every second, and each would otherwise reschedule.
    public struct RestTracker: Sendable {
        private var last: RestPlan?

        public init() {}

        public mutating func next(_ s: SessionLiveState, now: Date) -> RestPlan? {
            let plan = rest(s, now: now)
            if plan == last { return nil }
            // A cancel with nothing scheduled is still said once, in case a
            // notice from before a relaunch is waiting.
            last = plan
            return plan
        }

        /// The session ended: forget it, so a new one starts clean.
        public mutating func reset() {
            last = nil
        }
    }

    // MARK: - Bedtime

    /// The evening `now` belongs to: until 04:00 it's still last night's.
    public static func evening(_ now: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: now)
        let day = hour < 4 ? calendar.date(byAdding: .day, value: -1, to: now) ?? now : now
        return localDate(day, calendar: calendar)
    }

    /// "22:40" on the evening `date` ("YYYY-MM-DD"); a time before noon is
    /// after midnight, the next day (clockOn in internal/nudge).
    public static func clock(_ hhmm: String, evening date: String, calendar: Calendar = .current) -> Date? {
        let hm = hhmm.split(separator: ":")
        let d = date.split(separator: "-")
        guard hm.count == 2, d.count == 3, let h = Int(hm[0]), let m = Int(hm[1]), (0..<24).contains(h), (0..<60).contains(m),
              let y = Int(d[0]), let mo = Int(d[1]), let day = Int(d[2])
        else { return nil }
        let calendar = Calendar.gregorian(like: calendar)
        guard let at = calendar.date(from: DateComponents(year: y, month: mo, day: day, hour: h, minute: m)) else { return nil }
        return h < 12 ? calendar.date(byAdding: .day, value: 1, to: at) : at
    }

    /// When tonight's bedtime notice goes, or nil once that's passed.
    public static func bedtimeAt(_ b: Bedtime, now: Date, lead: TimeInterval = bedLead, calendar: Calendar = .current) -> Date? {
        guard let bed = clock(b.bedBy, evening: b.date, calendar: calendar) else { return nil }
        let at = bed.addingTimeInterval(-lead)
        return at > now ? at : nil
    }

    /// "Bed by 22:40", with the server's reason.
    public static func bedtimeText(_ b: Bedtime) -> (title: String, body: String) {
        ("Bed by \(b.bedBy)", b.why)
    }

    // MARK: - The day's call

    /// The call is ready to send: Whoop has scored today's recovery, the
    /// call is written, it's the morning, and none went today.
    public static func callDue(_ t: Today, now: Date, lastSent: String?, calendar: Calendar = .current) -> Bool {
        let day = localDate(now, calendar: calendar)
        return t.date == day && t.recovery?.date == day && !t.readiness.title.isEmpty && t.readiness.pending != true
            && callHours.contains(calendar.component(.hour, from: now)) && lastSent != day
    }

    /// "Today's call", then the call itself.
    public static func callText(_ t: Today) -> (title: String, body: String) {
        ("Today's call", t.readiness.title)
    }

    // MARK: - Recovery, spoken

    /// What Siri says for "How's my recovery?", from the widgets' copy of
    /// Today, so it answers without the network.
    public static func recoveryLine(_ s: WidgetSnapshot?, today: String) -> String {
        guard let s, s.date == today else {
            return "Nothing for today yet. Open Domestique once it can reach the server."
        }
        let call = s.readinessTitle.isEmpty ? "" : " " + sentence(s.readinessTitle)
        guard let score = s.recoveryScore else {
            return "Whoop hasn't scored today's recovery yet." + call
        }
        var parts = ["Recovery \(score)%"]
        if let hrv = s.hrvMs { parts.append("HRV \(Int(hrv.rounded())) ms") }
        if let rhr = s.restingHR { parts.append("resting heart rate \(rhr)") }
        return parts.joined(separator: ", ") + "." + call
    }

    private static func sentence(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let last = t.last else { return t }
        return ".!?".contains(last) ? t : t + "."
    }
}
