import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// The activity page's words, worked out from the detail (Activity.svelte's
/// derived values), kept apart from the views so they read as plain rules.
enum ActivityText {
    // MARK: Versions

    /// At the same minute, bike computers before wrist bands and an app's own
    /// record before its file copy.
    private static let rank = ["wahoo", "garmin", "zwift", "device", "strava", "upload", "watch", "app", "whoop"]

    /// The recordings in time order.
    static func sorted(_ versions: [Version]) -> [Version] {
        func r(_ s: String) -> Int { rank.firstIndex(of: s) ?? -1 }
        return versions.sorted { x, y in
            let mx = x.startAt / 60000, my = y.startAt / 60000
            if mx != my { return mx < my }
            if r(x.source) != r(y.source) { return r(x.source) < r(y.source) }
            return !x.file && y.file
        }
    }

    /// A name for each recording, told apart when one app recorded twice
    /// (Whoop's own record and the copy it posted to Strava, or a split ride).
    static func names(_ versions: [Version]) -> [String: String] {
        let base = versions.map { Format.sourceLabel[$0.source] ?? $0.source }
        let named = versions.enumerated().map { i, v in
            base.filter { $0 == base[i] }.count > 1 && v.file ? "\(base[i]) file" : base[i]
        }
        var out: [String: String] = [:]
        for (i, v) in versions.enumerated() {
            out[v.id] = named.filter { $0 == named[i] }.count > 1 ? "\(named[i]) \(Format.time(v.startAt))" : named[i]
        }
        return out
    }

    private static func method(_ m: LoadMethod) -> String {
        switch m {
        case .power: "power"
        case .hr: "HR"
        case .strain: "strain"
        default: ""
        }
    }

    /// One row of the comparison: a measure, and what each recording says.
    struct VersionRow: Identifiable, Sendable {
        let label: String
        let value: @Sendable (Version) -> String
        var id: String { label }
    }

    private static let versionRows: [VersionRow] = [
        VersionRow(label: "Started") { Format.time($0.startAt) },
        VersionRow(label: "Duration") { Format.duration($0.movingS > 0 ? $0.movingS : $0.elapsedS) },
        VersionRow(label: "Distance") { $0.distanceM > 0 ? "\(Format.km($0.distanceM)) km" : "" },
        VersionRow(label: "Avg power") { $0.avgPower > 0 ? "\($0.avgPower) W" : "" },
        VersionRow(label: "NP") { $0.np > 0 ? "\($0.np) W" : "" },
        VersionRow(label: "Avg HR") { $0.avgHR > 0 ? "\($0.avgHR)" : "" },
        VersionRow(label: "Max HR") { $0.maxHR > 0 ? "\($0.maxHR)" : "" },
        VersionRow(label: "Cadence") { $0.avgCadence > 0 ? "\($0.avgCadence) rpm" : "" },
        VersionRow(label: "Strain") { $0.strain.map { Format.fixed($0, 1) } ?? "" },
        VersionRow(label: "Sets") { v in v.sets.map { "\($0) · \(Format.thousands(v.volumeKg ?? 0)) kg" } ?? "" },
        VersionRow(label: "TSS") { v in v.tss > 0 ? "\(Int(Format.jsRound(v.tss))) · \(method(v.loadMethod))" : "" },
    ]

    /// Only the measures some recording has.
    static func rows(for versions: [Version]) -> [VersionRow] {
        versionRows.filter { r in versions.contains { !r.value($0).isEmpty } }
    }

    // MARK: Notes

    /// "power, heart rate from Wahoo", one per source.
    static func channelNote(_ d: ActivityDetail) -> [String] {
        let names = ["power": "power", "hr": "heart rate", "cadence": "cadence", "gps": "GPS"]
        var order: [String] = []
        var by: [String: [String]] = [:]
        // Go's maps come back sorted by key; keep that order for the channels.
        for (ch, src) in d.channels.sorted(by: { $0.key < $1.key }) {
            if by[src] == nil { order.append(src) }
            by[src, default: []].append(names[ch] ?? ch)
        }
        return order.map { "\(by[$0]!.joined(separator: ", ")) from \(Format.sourceLabel[$0] ?? $0)" }
    }

    /// How the load was scored.
    static func loadNote(_ d: ActivityDetail) -> String {
        let a = d.activity
        switch a.loadMethod {
        case .power:
            return "Scored by power against an FTP of \(a.ftp) W on the day (IF \(Format.fixed(a.intensity, 2)))."
        case .hr:
            return d.hrZonesFrom == "whoop"
                ? "Scored by heart rate, from Whoop's time in each zone: no power meter on this one."
                : "Scored by heart rate: no power meter on this one."
        case .strain:
            return "Scored from Whoop strain \(a.strain.map { Format.fixed($0, 1) } ?? "")."
        default:
            return "No power or heart rate, so no load score."
        }
    }

    /// "Heart rate looked wrong (strap dropouts)", one per channel.
    static func badLines(_ d: ActivityDetail) -> [String] {
        let channel = ["hr": "Heart rate", "power": "Power"]
        return (d.badData ?? [:]).sorted { $0.key < $1.key }.map { ch, why in
            "\(channel[ch] ?? ch) looked wrong\(why.isEmpty ? "" : " (\(why))")"
        }
    }

    // MARK: Zones

    private static let powerZoneNames = ["Recovery", "Endurance", "Tempo", "Threshold", "VO2 max", "Anaerobic", "Sprint"]

    /// Seven power zones on five zone hues: the top three step through red so
    /// neighbours never share a colour (the label carries identity anyway).
    private static let powerZoneShades: [Color] = [
        .zone1, .zone2, .zone3, .zone4, .zone5,
        Color.zone5.mix(with: .ink, by: 0.3), Color.zone5.mix(with: .ink, by: 0.55),
    ]

    static func powerZones(_ d: ActivityDetail) -> [ZoneRow] {
        d.powerZones.enumerated().map { i, s in
            ZoneRow("Z\(i + 1)", hint: at(powerZoneNames, i), seconds: Double(s), color: at(powerZoneShades, i) ?? .zone5)
        }
    }

    private static let hrShades: [Color] = [.zone1, .zone2, .zone3, .zone4, .zone5]
    private static let hrFloors = [0.5, 0.6, 0.7, 0.8, 0.9]

    /// The five zone floors in bpm, the server's or a share of max HR.
    static func hrBounds(_ d: ActivityDetail) -> [Int] {
        hrFloors.enumerated().map { i, p in at(d.hrZoneBounds, i) ?? Int(Format.jsRound(p * Double(d.maxHR))) }
    }

    /// Zones 1-5; the first count is time below zone 1.
    static func hrZones(_ d: ActivityDetail) -> [ZoneRow] {
        let bounds = hrBounds(d)
        return d.hrZones.dropFirst().enumerated().map { i, s in
            ZoneRow("Z\(i + 1)", hint: at(bounds, i).map { "\($0)+" }, seconds: Double(s), color: at(hrShades, i) ?? .zone5)
        }
    }

    // MARK: Errors

    /// What a failed write says, as the PWA: the server's words, or offline.
    static func failure(_ error: any Error) -> String {
        switch error as? APIError {
        case .http(_, let message, _) where !message.isEmpty: message
        case .auth, .notConfigured: "Sign in again to change it."
        default: "No connection. Try again when online."
        }
    }
}

extension ActivityText {
    /// `a[i]`, or nil past the end: the server's arrays can be shorter.
    static func at<T>(_ a: [T]?, _ i: Int) -> T? {
        guard let a, a.indices.contains(i) else { return nil }
        return a[i]
    }
}
