import Foundation

// Settings: who is signed in, thresholds, connections, notifications and
// imports (internal/api/api.go, activities.go, connections.go,
// notifications.go; internal/provider, internal/nudge).

/// Outpost's signed-in user.
public struct OutpostUser: Codable, Hashable, Sendable {
    public var username: String
    public var name: String
    public var email: String
    /// Taken from a verified identity token.
    public var verified: Bool?
}

/// GET /v1/me.
public struct Me: Codable, Hashable, Sendable {
    /// Behind Outpost's login gateway.
    public var gateway: Bool
    public var user: OutpostUser?
    /// Outpost's models are available: Ask and the notes show.
    public var ai: Bool?
}

/// GET /v1/athlete: the thresholds in use, and where each could come from.
public struct AthleteSettings: Codable, Hashable, Sendable {
    public var current: Athlete
    public var ftpOverride: Int?
    public var ftpDetected: Int?
    public var maxHROverride: Int?
    public var maxHRDetected: Int?
    public var maxHRWhoop: Int?
    public var restHRDetected: Int?

    enum CodingKeys: String, CodingKey {
        case current
        case ftpOverride = "ftp_override"
        case ftpDetected = "ftp_detected"
        case maxHROverride = "max_hr_override"
        case maxHRDetected = "max_hr_detected"
        case maxHRWhoop = "max_hr_whoop"
        case restHRDetected = "rest_hr_detected"
    }
}

/// PUT /v1/athlete: nil leaves an override as it is; 0 clears it back to detected.
public struct AthleteOverrides: Codable, Hashable, Sendable {
    public var ftpOverride: Int?
    public var maxHROverride: Int?

    public init(ftpOverride: Int?, maxHROverride: Int?) {
        self.ftpOverride = ftpOverride
        self.maxHROverride = maxHROverride
    }

    enum CodingKeys: String, CodingKey {
        case ftpOverride = "ftp_override"
        case maxHROverride = "max_hr_override"
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeNullable(ftpOverride, forKey: .ftpOverride)
        try c.encodeNullable(maxHROverride, forKey: .maxHROverride)
    }
}

// MARK: - Connections

public enum Provider: OpenEnum {
    case whoop, wahoo, unknown(String)
    public static let cases: [(Provider, String)] = [(.whoop, "whoop"), (.wahoo, "wahoo")]
}

/// Where a provider's app credentials came from. `.unset`: nowhere yet.
public enum CredentialsSource: OpenEnum {
    case unset, manifest, settings, unknown(String)
    public static let cases: [(CredentialsSource, String)] = [(.unset, ""), (.manifest, "manifest"), (.settings, "settings")]
}

public struct ProviderStatus: Codable, Hashable, Sendable {
    public var provider: Provider
    public var configured: Bool
    public var connected: Bool
    /// Epoch ms; 0 never.
    public var lastSync: Int64
    /// When the provider last sent a verified webhook (Whoop only).
    public var lastWebhook: Int64?
    public var lastError: String?
    public var syncing: Bool
    /// The secret itself is never sent.
    public var credentialsFrom: CredentialsSource
    public var clientID: String?
    /// Token to give Wahoo for its webhooks.
    public var webhookToken: String?

    enum CodingKeys: String, CodingKey {
        case provider, configured, connected, syncing
        case lastSync = "last_sync"
        case lastWebhook = "last_webhook"
        case lastError = "last_error"
        case credentialsFrom = "credentials_from"
        case clientID = "client_id"
        case webhookToken = "webhook_token"
    }
}

/// GET /v1/connections.
public struct Connections: Codable, Hashable, Sendable {
    @OrEmpty public var providers: [ProviderStatus]
    /// The address OAuth redirects come back to.
    public var redirectBase: String

    enum CodingKeys: String, CodingKey {
        case providers
        case redirectBase = "redirect_base"
    }
}

/// PUT /v1/connections/{provider}/credentials.
public struct CredentialsRequest: Codable, Hashable, Sendable {
    public var clientID: String
    public var clientSecret: String

    public init(clientID: String, clientSecret: String) {
        self.clientID = clientID
        self.clientSecret = clientSecret
    }

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case clientSecret = "client_secret"
    }
}

// MARK: - Notifications

/// GET and PUT /v1/notifications: the server's phone nudges, which reach
/// browsers through Outpost's push service. PUT saves the whole set; the
/// server ignores `available`.
public struct NotificationSettings: Codable, Hashable, Sendable {
    public var call: Bool
    public var bedtime: Bool
    public var checkin: Bool
    public var evening: Bool
    /// "HH:MM", 18:00 to 23:59.
    public var eveningAt: String
    /// False when Outpost can't send: no gateway, or push not set up.
    public var available: Bool

    public init(call: Bool, bedtime: Bool, checkin: Bool, evening: Bool, eveningAt: String, available: Bool = false) {
        self.call = call
        self.bedtime = bedtime
        self.checkin = checkin
        self.evening = evening
        self.eveningAt = eveningAt
        self.available = available
    }

    enum CodingKeys: String, CodingKey {
        case call, bedtime, checkin, evening, available
        case eveningAt = "evening_at"
    }
}

// MARK: - Imports

public enum ImportState: OpenEnum {
    case running, done, failed, unknown(String)
    public static let cases: [(ImportState, String)] = [(.running, "running"), (.done, "done"), (.failed, "failed")]
}

/// A Strava export's progress. Go sends these keys capitalised.
public struct ImportProgress: Codable, Hashable, Sendable {
    public var total: Int
    public var done: Int
    public var imported: Int
    public var merged: Int
    public var duplicates: Int
    public var failed: Int
    /// The file it is on.
    public var last: String?

    enum CodingKeys: String, CodingKey {
        case total = "Total"
        case done = "Done"
        case imported = "Imported"
        case merged = "Merged"
        case duplicates = "Duplicates"
        case failed = "Failed"
        case last = "Last"
    }
}

public struct ImportJob: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var state: ImportState
    public var progress: ImportProgress
    public var error: String?
    /// Epoch ms.
    public var started: Int64?
}

/// GET /v1/imports: the background imports (Strava exports) this run.
public struct ImportJobs: Codable, Hashable, Sendable {
    @OrEmpty public var jobs: [ImportJob]
}

/// One activity file's import.
public struct IngestResult: Codable, Hashable, Sendable {
    public var sourceID: String
    public var activityID: String
    /// The exact file was already imported.
    public var duplicate: Bool
    /// A source already known was updated in place.
    public var refreshed: Bool?
    /// Joined an existing activity.
    public var merged: Bool

    enum CodingKeys: String, CodingKey {
        case duplicate, refreshed, merged
        case sourceID = "source_id"
        case activityID = "activity_id"
    }
}

/// One uploaded file: imported now (`result`), started in the background
/// (`job`, for a zip), or refused (`error`).
public struct UploadResult: Codable, Hashable, Sendable {
    public var file: String
    public var result: IngestResult?
    public var job: String?
    public var error: String?
}

/// POST /v1/imports.
public struct UploadResponse: Codable, Hashable, Sendable {
    @OrEmpty public var results: [UploadResult]
}
