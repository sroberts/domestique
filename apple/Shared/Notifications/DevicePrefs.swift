import DomestiqueCore
import Foundation

/// This device's notification choices, in the App Group's defaults. Each is
/// off until turned on in Settings › Notifications, which is where the
/// system's permission is asked for.
enum DevicePrefs {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case rest, bedtime, call

        var id: String { rawValue }
        var key: String { "notify.\(rawValue)" }

        var label: String {
            switch self {
            case .rest: "Rest over"
            case .bedtime: "Bedtime"
            case .call: "Today's call"
            }
        }

        var note: String {
            switch self {
            case .rest: "When rest runs out with the app in the background, the next set."
            case .bedtime: "Half an hour before the Bed by time on Today."
            case .call: "Once Whoop has scored your recovery, the call for the day. Mornings only."
            }
        }
    }

    static func isOn(_ kind: Kind) -> Bool {
        AppGroup.defaults.bool(forKey: kind.key)
    }

    /// The day the call last went, so it goes once a day.
    static let callSentKey = "notify.callSent"

    static var callSent: String? {
        get { AppGroup.defaults.string(forKey: callSentKey) }
        set { AppGroup.defaults.set(newValue, forKey: callSentKey) }
    }
}
