import Foundation

// The phone nudges Settings offers, in the order it lists them (nudges.ts).
public enum Nudges {
    /// A NotificationSettings toggle.
    public enum Key: String, Hashable, Sendable, CaseIterable {
        case call, bedtime, checkin, evening

        public var keyPath: WritableKeyPath<NotificationSettings, Bool> {
            switch self {
            case .call: \.call
            case .bedtime: \.bedtime
            case .checkin: \.checkin
            case .evening: \.evening
            }
        }
    }

    public struct Nudge: Hashable, Sendable {
        public var key: Key
        public var label: String
        public var note: String
    }

    public static let all: [Nudge] = [
        Nudge(key: .call, label: "Today's call", note: "Once Whoop has scored your recovery, the call for the day."),
        Nudge(key: .bedtime, label: "Bedtime", note: "Half an hour before the Bed by time on Today."),
        Nudge(key: .checkin, label: "Ride check-in", note: "A few minutes after a ride lands, until you say how it went."),
        Nudge(key: .evening, label: "Evening log", note: "At the time below, if the evening isn't logged yet."),
    ]
}
