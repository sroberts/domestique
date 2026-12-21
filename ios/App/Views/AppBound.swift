import Foundation

/// The hosts built in as app-bound domains (Scripts/app-bound-domains.sh).
/// Only on these does WKWebView run the PWA's service worker, so only these
/// open offline. The list is fixed when the app is built.
enum AppBound {
    static let hosts: [String] =
        (Bundle.main.object(forInfoDictionaryKey: "WKAppBoundDomains") as? [String] ?? []).map { $0.lowercased() }

    static func contains(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return hosts.contains(host)
    }
}

/// Why the web view isn't showing the PWA.
enum WebFailure: Equatable {
    /// The server didn't answer.
    case unreachable
    /// A step outside the app-bound hosts, usually the Outpost sign-in.
    case blocked(host: String)
}
