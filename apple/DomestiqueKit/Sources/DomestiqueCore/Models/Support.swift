import Foundation

// The building blocks the /v1 models share. Field names come from the Go json
// tags, spelled out in each type's CodingKeys: `.convertFromSnakeCase` would
// also rewrite dictionary keys such as set IDs, so it is never used.

// MARK: - Any JSON

/// Any JSON value: the body of an error answer, and the few fields Go passes
/// through without a fixed shape (a source's `extra`, an activity's `metrics`).
public enum JSONValue: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? c.decode(Double.self) {
            self = .number(n)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var number: Double? {
        if case .number(let n) = self { return n }
        return nil
    }

    public var bool: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }
}

// MARK: - Open enums

/// A string enum that survives values this build doesn't know: Go adds a
/// sport or a status, and the app shows it as text instead of failing to
/// decode the whole screen. Conformers list their known cases in `cases` and
/// add `case unknown(String)`.
public protocol OpenEnum: Codable, Hashable, Sendable, CustomStringConvertible {
    static var cases: [(Self, String)] { get }
    static func unknown(_ raw: String) -> Self
}

extension OpenEnum {
    public init(rawValue: String) {
        self = Self.cases.first { $0.1 == rawValue }?.0 ?? .unknown(rawValue)
    }

    public var rawValue: String {
        if let known = Self.cases.first(where: { $0.0 == self }) { return known.1 }
        // Only `unknown` is missing from `cases`: its payload is the raw value.
        return Mirror(reflecting: self).children.first?.value as? String ?? ""
    }

    public var description: String { rawValue }

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

// MARK: - Null as empty

/// Collections Go may send as `null` (a nil slice or map) decode as empty, and
/// a missing key does too. They encode as the collection, never `null`.
public protocol EmptyDefault {
    static var emptyValue: Self { get }
}

extension Array: EmptyDefault {
    public static var emptyValue: Self { [] }
}

extension Dictionary: EmptyDefault {
    public static var emptyValue: Self { [:] }
}

@propertyWrapper
public struct OrEmpty<Value: Codable & Hashable & Sendable & EmptyDefault>: Codable, Hashable, Sendable {
    public var wrappedValue: Value

    public init(wrappedValue: Value) {
        self.wrappedValue = wrappedValue
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        wrappedValue = c.decodeNil() ? .emptyValue : try c.decode(Value.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    public func decode<V>(_ type: OrEmpty<V>.Type, forKey key: Key) throws -> OrEmpty<V> {
        try decodeIfPresent(type, forKey: key) ?? OrEmpty(wrappedValue: .emptyValue)
    }
}

// MARK: - Pairs

/// A `[lat, lng]` pair, as Go sends routes and map corners.
public struct LatLng: Codable, Hashable, Sendable {
    public var lat: Double
    public var lng: Double

    public init(lat: Double, lng: Double) {
        self.lat = lat
        self.lng = lng
    }

    public init(from decoder: any Decoder) throws {
        var c = try decoder.unkeyedContainer()
        lat = try c.decode(Double.self)
        lng = try c.decode(Double.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(lat)
        try c.encode(lng)
    }
}

// MARK: - Encoding helpers

extension KeyedEncodingContainer {
    /// Writes `null` for nil: for Go fields without omitempty, so a PUT of a
    /// decoded record sends back every key it came with.
    mutating func encodeNullable<T: Encodable>(_ value: T?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { try encodeNil(forKey: key) }
    }
}
