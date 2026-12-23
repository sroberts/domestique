import Foundation
import Observation

/// The Domestique server this phone talks to. Kept in UserDefaults; the
/// token lives in the Keychain (`TokenStore`).
@MainActor
@Observable
final class AppSettings {
    nonisolated static let serverKey = "serverURL"

    /// The saved server, or nil until one is set.
    private(set) var serverURL: URL?

    init() {
        serverURL = Self.currentServer()
    }

    /// Normalizes `text` and saves it. Returns false, saving nothing, if it
    /// isn't a usable address.
    @discardableResult
    func save(_ text: String) -> Bool {
        guard let url = Self.normalize(text) else { return false }
        UserDefaults.standard.set(url.absoluteString, forKey: Self.serverKey)
        serverURL = url
        return true
    }

    /// Reads the saved server from UserDefaults, for code off the main actor.
    nonisolated static func currentServer() -> URL? {
        guard let s = UserDefaults.standard.string(forKey: serverKey) else { return nil }
        return normalize(s)
    }

    /// Turns what was typed into a server root. Adds `https://` when there is
    /// no scheme. Only https is accepted, except http for localhost and
    /// 127.0.0.1 (`make run` on the simulator). Nil if there is no host.
    nonisolated static func normalize(_ text: String) -> URL? {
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
        case "http": guard host == "localhost" || host == "127.0.0.1" else { return nil }
        default: return nil
        }
        c.scheme = scheme
        c.query = nil
        c.fragment = nil
        return c.url
    }
}
