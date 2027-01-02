import Foundation

/// A screen, by the PWA's paths (web/src/lib/router.svelte.ts). Navigation
/// stacks hold these, and `domestique://…` links, widgets, notifications and
/// intents name screens with them, so a PWA link pasted in opens the same
/// screen natively.
public enum Route: Hashable, Sendable {
    case today
    case activities
    case activity(id: String)
    case trends
    case settings
    case gear
    case session(id: String)
    case summary(id: String)
    case workouts
    /// `newWorkoutID` for a new workout.
    case workout(id: String)
    case ask
    case sleep
    /// A workout already done, logged from text.
    case log
    case notFound

    public static let scheme = "domestique"
    public static let newWorkoutID = "new"

    /// Parses a PWA path ("/activity/a_123"). Query and fragment are ignored.
    public static func parse(_ path: String) -> Route {
        let bare = String(path.prefix { $0 != "?" && $0 != "#" })
        if bare == "/" || bare.isEmpty { return .today }
        var parts = bare.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        // "/a/b/" has a trailing slash the PWA allows; a leading "/" is required.
        guard parts.first == "" else { return .notFound }
        parts.removeFirst()
        if parts.count > 1, parts.last == "" { parts.removeLast() }

        switch parts.count {
        case 1:
            switch parts[0] {
            case "activities": return .activities
            case "trends": return .trends
            case "settings": return .settings
            case "workouts": return .workouts
            case "ask": return .ask
            case "sleep": return .sleep
            case "gear": return .gear
            default: return .notFound
            }
        case 2 where isID(parts[1]):
            switch parts[0] {
            case "workouts": return parts[1] == "log" ? .log : .workout(id: parts[1])
            case "activity": return .activity(id: parts[1])
            case "session": return .session(id: parts[1])
            default: return .notFound
            }
        case 3 where parts[0] == "session" && isID(parts[1]) && parts[2] == "summary":
            return .summary(id: parts[1])
        default:
            return .notFound
        }
    }

    /// The PWA path for this screen. `.notFound` has none and maps to Today.
    public var path: String {
        switch self {
        case .today, .notFound: "/"
        case .activities: "/activities"
        case .activity(let id): "/activity/\(id)"
        case .trends: "/trends"
        case .settings: "/settings"
        case .gear: "/gear"
        case .session(let id): "/session/\(id)"
        case .summary(let id): "/session/\(id)/summary"
        case .workouts: "/workouts"
        case .workout(let id): "/workouts/\(id)"
        case .ask: "/ask"
        case .sleep: "/sleep"
        case .log: "/workouts/log"
        }
    }

    /// `domestique://activity/a_123`; Today is `domestique://today`.
    public var url: URL {
        let rest = path == "/" ? "today" : String(path.dropFirst())
        // Every id is [A-Za-z0-9_-], so the string is always a valid URL.
        return URL(string: "\(Self.scheme)://\(rest)")!
    }

    /// A `domestique://` link, or an http(s) link to the PWA. Nil for any
    /// other scheme.
    public init?(url: URL) {
        switch url.scheme?.lowercased() {
        case Self.scheme:
            let host = url.host(percentEncoded: false) ?? ""
            if host.isEmpty || host == "today" {
                self = url.path(percentEncoded: false).isEmpty || url.path(percentEncoded: false) == "/"
                    ? .today : Route.parse(url.path(percentEncoded: false))
            } else {
                self = Route.parse("/" + host + url.path(percentEncoded: false))
            }
        case "http", "https":
            self = Route.parse(url.path(percentEncoded: false))
        default:
            return nil
        }
    }

    private static func isID(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "_" || $0 == "-"
        }
    }
}

/// Encoded as its path, so saved navigation survives new cases.
extension Route: Codable {
    public init(from decoder: any Decoder) throws {
        self = Route.parse(try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(path)
    }
}
