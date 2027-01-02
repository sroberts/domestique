import DomestiqueCore
import Foundation

/// The Domestique server this device talks to. Kept in the App Group's
/// defaults, so widgets and intents see the same server as the app; the
/// token lives in the Keychain (`TokenStore`). `AppModel` holds the live copy.
enum AppSettings {
    static let serverKey = "serverURL"

    /// The saved server, or nil until one is set. Safe off the main actor.
    static func currentServer() -> URL? {
        migrate()
        guard let s = AppGroup.defaults.string(forKey: serverKey) else { return nil }
        return normalize(s)
    }

    static func save(_ url: URL) {
        AppGroup.defaults.set(url.absoluteString, forKey: serverKey)
    }

    /// Earlier builds kept the server in `.standard`; it moves to the group
    /// once, the first time it's read.
    private static func migrate() {
        let group = AppGroup.defaults
        let standard = UserDefaults.standard
        guard group != standard,
              group.string(forKey: serverKey) == nil,
              let old = standard.string(forKey: serverKey)
        else { return }
        group.set(old, forKey: serverKey)
        standard.removeObject(forKey: serverKey)
    }

    /// Turns what was typed into a server root. Adds `https://` when there is
    /// no scheme. Only https is accepted; a debug build also takes http for
    /// localhost and 127.0.0.1 (`make run` on the simulator, with no gateway
    /// in front). Nil if there is no host.
    static func normalize(_ text: String) -> URL? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard var c = URLComponents(string: s),
              let scheme = c.scheme?.lowercased(),
              let host = c.host, !host.isEmpty
        else { return nil }
        switch scheme {
        case "https": break
        case "http":
            #if DEBUG
            guard host == "localhost" || host == "127.0.0.1" else { return nil }
            #else
            return nil
            #endif
        default: return nil
        }
        c.scheme = scheme
        c.query = nil
        c.fragment = nil
        return c.url
    }
}
