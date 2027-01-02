import Foundation

/// What the widgets show, written by the app whenever Today loads. Widgets
/// never call the API: they read this file from the App Group container.
public struct WidgetSnapshot: Codable, Hashable, Sendable {
    public enum PlanKind: String, Codable, Hashable, Sendable {
        case strength, ride, rest
    }

    /// The day it describes, "YYYY-MM-DD".
    public var date: String
    public var readinessLevel: ReadinessLevel
    public var readinessTitle: String
    public var recoveryScore: Int?
    public var hrvMs: Double?
    public var restingHR: Int?
    /// The day's workout ("Lower A"), its ride, or nil on a rest day.
    public var planTitle: String?
    public var planKind: PlanKind
    public var updatedAt: Date

    public init(
        date: String, readinessLevel: ReadinessLevel, readinessTitle: String, recoveryScore: Int? = nil, hrvMs: Double? = nil,
        restingHR: Int? = nil, planTitle: String? = nil, planKind: PlanKind = .rest, updatedAt: Date
    ) {
        self.date = date
        self.readinessLevel = readinessLevel
        self.readinessTitle = readinessTitle
        self.recoveryScore = recoveryScore
        self.hrvMs = hrvMs
        self.restingHR = restingHR
        self.planTitle = planTitle
        self.planKind = planKind
        self.updatedAt = updatedAt
    }

    /// The snapshot of a loaded Today. A lift leads over a ride, as on Today.
    public init(today: Today, updatedAt: Date = Date()) {
        let kind: PlanKind = today.plan != nil ? .strength : today.ride != nil ? .ride : .rest
        self.init(
            date: today.date, readinessLevel: today.readiness.level, readinessTitle: today.readiness.title,
            recoveryScore: today.recovery?.score, hrvMs: today.recovery?.hrvMs, restingHR: today.recovery?.restingHR,
            planTitle: today.plan?.name ?? today.ride?.name, planKind: kind, updatedAt: updatedAt
        )
    }

    enum CodingKeys: String, CodingKey {
        case date
        case readinessLevel = "readiness_level"
        case readinessTitle = "readiness_title"
        case recoveryScore = "recovery_score"
        case hrvMs = "hrv_ms"
        case restingHR = "resting_hr"
        case planTitle = "plan_title"
        case planKind = "plan_kind"
        case updatedAt = "updated_at"
    }

    public static let fileName = "widget.json"

    /// widget.json in the App Group container.
    public static var defaultURL: URL {
        AppGroup.containerURL.appendingPathComponent(fileName)
    }

    /// The last snapshot written, or nil when there is none or it can't be read.
    public static func read(from url: URL = defaultURL) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    /// Replaces the file in one step, so a widget never reads half of it.
    public func write(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(self).write(to: url, options: .atomic)
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        e.outputFormatting = .sortedKeys
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }
}
