import Foundation

/// The App Group the iOS app shares with its widgets. Its identifier comes
/// from the `DomestiqueAppGroup` Info.plist key (set from the build's
/// APP_GROUP), so a fork with its own bundle ID needs no code change. Where
/// there is none (the Mac app, `swift test`) everything falls back to the
/// process's own defaults and Application Support, so callers never branch.
public enum AppGroup {
    public static let infoKey = "DomestiqueAppGroup"

    /// The group's identifier, or nil outside an app that declares one.
    public static var identifier: String? {
        identifier(in: Bundle.main)
    }

    static func identifier(in bundle: Bundle) -> String? {
        guard let id = bundle.object(forInfoDictionaryKey: infoKey) as? String else { return nil }
        let trimmed = id.trimmingCharacters(in: .whitespaces)
        // An unexpanded build setting means the target never set APP_GROUP.
        guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
        return trimmed
    }

    /// The shared container, or this process's Application Support folder
    /// when there's no group (or the entitlement is missing).
    public static var containerURL: URL {
        if let id = identifier, let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) {
            return url
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Domestique", isDirectory: true)
    }

    /// The group's defaults suite, or `.standard` without one.
    public static var defaults: UserDefaults {
        identifier.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }
}
