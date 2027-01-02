import Foundation

// Bikes, their wearing parts and sensor batteries (internal/store/gear.go,
// internal/gear, internal/api/gear.go and gearsuggest.go). Bike, Component
// and Sensor are PUT whole, so they carry every field Go reads.

public enum GearStatus: OpenEnum {
    case ok, soon, due, unknown(String)
    public static let cases: [(GearStatus, String)] = [(.ok, "ok"), (.soon, "soon"), (.due, "due")]
}

public enum ComponentKind: OpenEnum {
    case chain, tyres, cassette, brakePads, other, unknown(String)
    public static let cases: [(ComponentKind, String)] = [
        (.chain, "chain"), (.tyres, "tyres"), (.cassette, "cassette"), (.brakePads, "brake_pads"), (.other, "other"),
    ]
}

public enum SensorKind: OpenEnum {
    case hrStrap, powerMeter, other, unknown(String)
    public static let cases: [(SensorKind, String)] = [(.hrStrap, "hr_strap"), (.powerMeter, "power_meter"), (.other, "other")]
}

public struct Bike: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Names the bike goes by in imports (Strava gear, a head unit's label).
    @OrEmpty public var aliases: [String]
    public var defaultRide: Bool
    public var defaultVirtual: Bool
    public var startDistanceM: Double
    public var retired: Bool
    /// Set by the server.
    public var createdAt: Int64?
    public var updatedAt: Int64?

    public init(
        id: String, name: String, aliases: [String] = [], defaultRide: Bool = false, defaultVirtual: Bool = false,
        startDistanceM: Double = 0, retired: Bool = false, createdAt: Int64? = nil, updatedAt: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.aliases = aliases
        self.defaultRide = defaultRide
        self.defaultVirtual = defaultVirtual
        self.startDistanceM = startDistanceM
        self.retired = retired
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, aliases, retired
        case defaultRide = "default_ride"
        case defaultVirtual = "default_virtual"
        case startDistanceM = "start_distance_m"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public struct Component: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var bikeID: String
    public var kind: ComponentKind
    /// "" to go by the kind's name.
    public var name: String
    public var installedAt: Int64
    public var removedAt: Int64?
    /// 0: no target.
    public var replaceAtM: Double
    public var startDistanceM: Double
    public var replacedBy: String?
    public var createdAt: Int64?
    public var updatedAt: Int64?

    public init(
        id: String, bikeID: String, kind: ComponentKind, name: String = "", installedAt: Int64, removedAt: Int64? = nil,
        replaceAtM: Double = 0, startDistanceM: Double = 0, replacedBy: String? = nil, createdAt: Int64? = nil,
        updatedAt: Int64? = nil
    ) {
        self.id = id
        self.bikeID = bikeID
        self.kind = kind
        self.name = name
        self.installedAt = installedAt
        self.removedAt = removedAt
        self.replaceAtM = replaceAtM
        self.startDistanceM = startDistanceM
        self.replacedBy = replacedBy
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, name
        case bikeID = "bike_id"
        case installedAt = "installed_at"
        case removedAt = "removed_at"
        case replaceAtM = "replace_at_m"
        case startDistanceM = "start_distance_m"
        case replacedBy = "replaced_by"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        bikeID = try c.decode(String.self, forKey: .bikeID)
        kind = try c.decode(ComponentKind.self, forKey: .kind)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        installedAt = try c.decode(Int64.self, forKey: .installedAt)
        removedAt = try c.decodeIfPresent(Int64.self, forKey: .removedAt)
        replaceAtM = try c.decodeIfPresent(Double.self, forKey: .replaceAtM) ?? 0
        startDistanceM = try c.decodeIfPresent(Double.self, forKey: .startDistanceM) ?? 0
        replacedBy = try c.decodeIfPresent(String.self, forKey: .replacedBy)
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(bikeID, forKey: .bikeID)
        try c.encode(kind, forKey: .kind)
        try c.encode(name, forKey: .name)
        try c.encode(installedAt, forKey: .installedAt)
        try c.encodeNullable(removedAt, forKey: .removedAt)
        try c.encode(replaceAtM, forKey: .replaceAtM)
        try c.encode(startDistanceM, forKey: .startDistanceM)
        try c.encodeNullable(replacedBy, forKey: .replacedBy)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }
}

/// PUT /v1/gear/components/{id}: the component, and the one it takes over
/// from ("" for none), which is retired as of this one's installedAt.
public struct ComponentUpdate: Codable, Hashable, Sendable {
    public var component: Component
    public var replaces: String

    public init(component: Component, replaces: String = "") {
        self.component = component
        self.replaces = replaces
    }

    enum CodingKeys: String, CodingKey {
        case replaces
    }

    public init(from decoder: any Decoder) throws {
        component = try Component(from: decoder)
        replaces = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .replaces) ?? ""
    }

    public func encode(to encoder: any Encoder) throws {
        try component.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(replaces, forKey: .replaces)
    }
}

public struct Sensor: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: SensorKind
    /// Matched against recordings' device names; "" for the kind alone.
    public var deviceMatch: String
    /// When the battery was last changed, epoch ms.
    public var batteryAt: Int64
    public var batteryLifeH: Double
    public var retired: Bool
    public var createdAt: Int64?
    public var updatedAt: Int64?

    public init(
        id: String, name: String, kind: SensorKind, deviceMatch: String = "", batteryAt: Int64, batteryLifeH: Double,
        retired: Bool = false, createdAt: Int64? = nil, updatedAt: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.deviceMatch = deviceMatch
        self.batteryAt = batteryAt
        self.batteryLifeH = batteryLifeH
        self.retired = retired
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, retired
        case deviceMatch = "device_match"
        case batteryAt = "battery_at"
        case batteryLifeH = "battery_life_h"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

/// A component with its distance and wear.
@dynamicMemberLookup
public struct ComponentView: Codable, Hashable, Sendable, Identifiable {
    public var component: Component
    /// Its name, or the kind's ("Chain").
    public var label: String
    public var distanceM: Double
    public var movingS: Int
    public var rides: Int
    /// Share of replace-at used; nil with no target.
    public var wear: Double?
    public var status: GearStatus

    public var id: String { component.id }

    public subscript<T>(dynamicMember path: KeyPath<Component, T>) -> T { component[keyPath: path] }

    enum CodingKeys: String, CodingKey {
        case label, rides, wear, status
        case distanceM = "distance_m"
        case movingS = "moving_s"
    }

    public init(from decoder: any Decoder) throws {
        component = try Component(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        distanceM = try c.decode(Double.self, forKey: .distanceM)
        movingS = try c.decode(Int.self, forKey: .movingS)
        rides = try c.decode(Int.self, forKey: .rides)
        wear = try c.decodeIfPresent(Double.self, forKey: .wear)
        status = try c.decode(GearStatus.self, forKey: .status)
    }

    public func encode(to encoder: any Encoder) throws {
        try component.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(label, forKey: .label)
        try c.encode(distanceM, forKey: .distanceM)
        try c.encode(movingS, forKey: .movingS)
        try c.encode(rides, forKey: .rides)
        try c.encodeNullable(wear, forKey: .wear)
        try c.encode(status, forKey: .status)
    }
}

/// A bike with its totals, its fitted parts and the ones it has worn out.
@dynamicMemberLookup
public struct BikeView: Codable, Hashable, Sendable, Identifiable {
    public var bike: Bike
    public var distanceM: Double
    public var movingS: Int
    public var rides: Int
    /// The worst of its components.
    public var status: GearStatus
    public var components: [ComponentView]
    /// Removed or replaced, newest first.
    public var history: [ComponentView]

    public var id: String { bike.id }

    public subscript<T>(dynamicMember path: KeyPath<Bike, T>) -> T { bike[keyPath: path] }

    enum CodingKeys: String, CodingKey {
        case rides, status, components, history
        case distanceM = "distance_m"
        case movingS = "moving_s"
    }

    public init(from decoder: any Decoder) throws {
        bike = try Bike(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        distanceM = try c.decode(Double.self, forKey: .distanceM)
        movingS = try c.decode(Int.self, forKey: .movingS)
        rides = try c.decode(Int.self, forKey: .rides)
        status = try c.decode(GearStatus.self, forKey: .status)
        components = try c.decodeIfPresent([ComponentView].self, forKey: .components) ?? []
        history = try c.decodeIfPresent([ComponentView].self, forKey: .history) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        try bike.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(distanceM, forKey: .distanceM)
        try c.encode(movingS, forKey: .movingS)
        try c.encode(rides, forKey: .rides)
        try c.encode(status, forKey: .status)
        try c.encode(components, forKey: .components)
        try c.encode(history, forKey: .history)
    }
}

/// A sensor with the hours its battery has done.
@dynamicMemberLookup
public struct SensorView: Codable, Hashable, Sendable, Identifiable {
    public var sensor: Sensor
    public var usedS: Int
    public var activities: Int
    public var wear: Double?
    public var status: GearStatus

    public var id: String { sensor.id }

    public subscript<T>(dynamicMember path: KeyPath<Sensor, T>) -> T { sensor[keyPath: path] }

    enum CodingKeys: String, CodingKey {
        case activities, wear, status
        case usedS = "used_s"
    }

    public init(from decoder: any Decoder) throws {
        sensor = try Sensor(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        usedS = try c.decode(Int.self, forKey: .usedS)
        activities = try c.decode(Int.self, forKey: .activities)
        wear = try c.decodeIfPresent(Double.self, forKey: .wear)
        status = try c.decode(GearStatus.self, forKey: .status)
    }

    public func encode(to encoder: any Encoder) throws {
        try sensor.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(usedS, forKey: .usedS)
        try c.encode(activities, forKey: .activities)
        try c.encodeNullable(wear, forKey: .wear)
        try c.encode(status, forKey: .status)
    }
}

public enum ReminderKind: OpenEnum {
    case component, sensor, unknown(String)
    public static let cases: [(ReminderKind, String)] = [(.component, "component"), (.sensor, "sensor")]
}

/// A part or battery that is soon or due.
public struct GearReminder: Codable, Hashable, Sendable {
    public var kind: ReminderKind
    public var id: String
    public var bikeID: String?
    public var status: GearStatus
    public var text: String

    enum CodingKeys: String, CodingKey {
        case kind, id, status, text
        case bikeID = "bike_id"
    }
}

public struct GearTotal: Codable, Hashable, Sendable {
    public var rides: Int
    public var distanceM: Double

    enum CodingKeys: String, CodingKey {
        case rides
        case distanceM = "distance_m"
    }
}

/// A gear name from imports that matches no bike.
public struct UnmatchedGear: Codable, Hashable, Sendable {
    public var name: String
    public var rides: Int
    public var distanceM: Double

    enum CodingKeys: String, CodingKey {
        case name, rides
        case distanceM = "distance_m"
    }
}

/// GET /v1/gear.
public struct GearView: Codable, Hashable, Sendable {
    @OrEmpty public var bikes: [BikeView]
    @OrEmpty public var sensors: [SensorView]
    @OrEmpty public var reminders: [GearReminder]
    /// Rides on no bike.
    public var unassigned: GearTotal
    @OrEmpty public var unmatchedGear: [UnmatchedGear]
    /// Every ride counted.
    public var rides: Int

    enum CodingKeys: String, CodingKey {
        case bikes, sensors, reminders, unassigned, rides
        case unmatchedGear = "unmatched_gear"
    }
}

/// A part the athlete wrote about fitting, read by Outpost's LLM: offered,
/// never applied on its own.
public struct GearSuggestion: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var activityID: String
    public var activityName: String
    public var at: Int64
    public var bikeID: String
    public var bikeName: String
    public var kind: ComponentKind
    /// The part's name for the new component.
    public var name: String
    public var quote: String
    public var replaces: String?
    public var replacesName: String?
    /// "New chain on the Tarmac, 3 Nov".
    public var text: String

    enum CodingKeys: String, CodingKey {
        case id, at, kind, name, quote, replaces, text
        case activityID = "activity_id"
        case activityName = "activity_name"
        case bikeID = "bike_id"
        case bikeName = "bike_name"
        case replacesName = "replaces_name"
    }
}

/// GET /v1/gear/suggestions.
public struct GearSuggestions: Codable, Hashable, Sendable {
    public var ai: Bool
    @OrEmpty public var suggestions: [GearSuggestion]
}
