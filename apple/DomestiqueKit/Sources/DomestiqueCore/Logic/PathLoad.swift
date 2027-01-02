import Foundation

/// What a view loading something by path shows (`AuthedImage`): loading,
/// the value, or failed. It belongs to one path: when the view moves to
/// another, what was shown or failed goes with the old one.
public struct PathLoad<Value> {
    public enum Phase {
        case loading
        case loaded(Value)
        case failed
    }

    public private(set) var path: String
    public private(set) var phase: Phase

    public var isLoading: Bool {
        if case .loading = phase { return true }
        return false
    }

    /// Starts at the cached value for `path`, if there is one.
    public init(_ path: String, cached: Value?) {
        self.path = path
        phase = cached.map(Phase.loaded) ?? .loading
    }

    /// The view now shows `path`: a new one starts over from its cache.
    public mutating func show(_ path: String, cached: Value?) {
        guard path != self.path else { return }
        self = PathLoad(path, cached: cached)
    }

    public mutating func loaded(_ value: Value) { phase = .loaded(value) }
    public mutating func failed() { phase = .failed }
    /// Try again.
    public mutating func retry() { phase = .loading }
}
