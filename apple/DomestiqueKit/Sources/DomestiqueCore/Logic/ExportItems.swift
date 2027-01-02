import Foundation

// Export links (export.ts): what an activity or session can be downloaded
// as. `href` is a /v1 path for the API client's download.

public struct ExportItem: Hashable, Sendable {
    public var href: String
    public var label: String
    public var hint: String

    public init(href: String, label: String, hint: String) {
        self.href = href
        self.label = label
        self.hint = hint
    }
}

public enum ExportItems {
    /// encodeURIComponent: everything but A-Z a-z 0-9 - _ . ! ~ * ' ( ) escaped.
    static func enc(_ s: String) -> String {
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    public static func activityExports(_ d: ActivityDetail) -> [ExportItem] {
        let id = enc(d.activity.id)
        var items: [ExportItem] = []
        if !d.stream.t.isEmpty {
            items.append(ExportItem(href: "/v1/activities/\(id)/export?format=fit", label: "FIT file", hint: "Merged from every recording"))
            items.append(ExportItem(href: "/v1/activities/\(id)/export?format=csv", label: "CSV", hint: "One row per second"))
        }
        for s in d.sources {
            guard let sha = s.rawSHA256, !sha.isEmpty else { continue }
            let fmt = s.extra?["format"]?.string.map { $0.uppercased() } ?? "file"
            items.append(ExportItem(
                href: "/v1/sources/\(enc(s.id))/raw",
                label: "Original from \(Format.sourceLabel[s.source] ?? s.source)",
                hint: "\(fmt), as imported"
            ))
        }
        return items
    }

    public static func sessionExports(_ sessionID: String, hasHR: Bool) -> [ExportItem] {
        let id = enc(sessionID)
        var items = [ExportItem(href: "/v1/sessions/\(id)/export?format=csv", label: "Sets as CSV", hint: "Reps, weight and times")]
        if hasHR { items.append(ExportItem(href: "/v1/sessions/\(id)/export?format=fit", label: "FIT file", hint: "Heart rate, a lap per set")) }
        return items
    }

    /// Which files a range export carries.
    public enum RangeFiles: String, Hashable, Sendable {
        case generated, originals
    }

    public static func rangeURL(_ from: String, _ to: String, _ files: RangeFiles) -> String {
        "/v1/export?from=\(from)&to=\(to)&files=\(files.rawValue)"
    }
}
