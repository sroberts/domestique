import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// Tonight's bedtime, from 16:00 until 04:00: when to be in bed to wake at
/// the usual time having slept what tonight is likely to need. Advice only.
struct BedtimeCard: View {
    @Environment(AppModel.self) private var app
    /// Moves on by the minute while the screen is open: "6h 44 left" mustn't freeze.
    let now: Date
    /// Bumped by the screen's refresh, so a pull reloads the card too.
    let reload: Int
    let openSleep: () -> Void

    @State private var bedtime: Bedtime?

    /// The evening the card is about: tonight from 16:00, last night before 04:00.
    private var date: String {
        let cal = Calendar.current
        let hour = cal.component(.hour, from: now)
        if hour >= 16 { return localDate(now) }
        if hour < 4, let y = cal.date(byAdding: .day, value: -1, to: now) { return localDate(y) }
        return ""
    }

    var body: some View {
        Group {
            if let b = bedtime, !date.isEmpty {
                card(b)
            }
        }
        .task(id: "\(date)/\(reload)") {
            guard !date.isEmpty else {
                bedtime = nil
                return
            }
            bedtime = (try? await app.api.bedtime(date: date)) ?? nil
        }
    }

    private func card(_ b: Bedtime) -> some View {
        let late = Self.minutesLate(b, now: now)
        return VStack(alignment: .leading, spacing: Space.s1) {
            Rule(strong: true).padding(.bottom, Space.s3)
            Text("Bedtime")
                .font(.bodyStrong)
                .foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Space.s1)
            if late > 0 {
                // Past the target: what's left, said plainly, not the time that's gone.
                when(Format.hm(Self.secondsLeft(b, now: now)), "left before \(b.wake)")
                Text("The target was \(b.bedBy). Every minute in bed from now still counts.")
                    .font(.smallText).foregroundStyle(.inkMuted)
            } else {
                Text("Bed by").dataLabel()
                when(b.bedBy, "to wake at \(b.wake)\(b.wakeFrom == .usual ? ", your usual" : "")")
                if b.stepped {
                    let week = b.stepWeek == 1 ? "this week" : "week \(b.stepWeek ?? 1)"
                    Text("Stepping toward \(b.fullBedBy), the time for a full night: \(week), \(Self.stepMinutes(b)) min before your usual \(b.usualBed ?? "").")
                        .font(.smallText).foregroundStyle(.ink)
                    Text("\(b.why) Tonight's estimate: \(Format.hm(b.needS)) of sleep.")
                        .font(.smallText).foregroundStyle(.inkMuted)
                } else {
                    Text("\(b.why) Tonight's estimate: \(Format.hm(b.needS)) of sleep, \(Format.hm(b.inBedS)) in bed.")
                        .font(.smallText).foregroundStyle(.ink)
                }
            }
            Button("Open sleep", action: openSleep)
                .buttonStyle(.quiet)
                .padding(.leading, -Space.s2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func when(_ big: String, _ small: String) -> some View {
        FlowLayout(spacing: Space.s3) {
            Text(big).font(.target).foregroundStyle(.ink)
            Text(small).font(.smallText).foregroundStyle(.inkMuted)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Clock sums (BedtimeCard.svelte)

    private static func hm(_ t: String) -> (Int, Int) {
        let p = t.split(separator: ":").compactMap { Int($0) }
        return (p.first ?? 0, p.count > 1 ? p[1] : 0)
    }

    /// A clock time on the evening's date, or the morning after for `nextDay`.
    private static func on(_ date: String, _ t: String, nextDay: Bool) -> Date {
        let (h, m) = hm(t)
        let cal = Calendar.gregorian()
        let eve = Date(timeIntervalSince1970: Double(Rides.dateMs(date)) / 1000)
        var c = cal.dateComponents([.year, .month, .day], from: eve)
        c.day = (c.day ?? 0) + (nextDay ? 1 : 0)
        c.hour = h
        c.minute = m
        return cal.date(from: c) ?? eve
    }

    /// Minutes since the bedtime, once it has gone by.
    static func minutesLate(_ b: Bedtime, now: Date) -> Int {
        let bed = on(b.date, b.bedBy, nextDay: hm(b.bedBy).0 < 12)
        return max(0, Int(Format.jsRound(now.timeIntervalSince(bed) / 60)))
    }

    /// Seconds from now until the wake time.
    static func secondsLeft(_ b: Bedtime, now: Date) -> Int {
        max(0, Int(Format.jsRound(on(b.date, b.wake, nextDay: true).timeIntervalSince(now))))
    }

    /// How far before the usual bedtime this week's step is.
    static func stepMinutes(_ b: Bedtime) -> Int {
        guard b.stepped, let usual = b.usualBed else { return 0 }
        func fromNoon(_ t: String) -> Int {
            let (h, m) = hm(t)
            return ((h - 12 + 24) % 24) * 60 + m
        }
        return fromNoon(usual) - fromNoon(b.bedBy)
    }
}
