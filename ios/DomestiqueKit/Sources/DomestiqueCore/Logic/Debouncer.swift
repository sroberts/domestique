import Foundation

/// Runs the last of a run of calls once they stop for `delay`: a check-in's
/// taps and typing become one PUT. `cancel()` drops a call still waiting,
/// never the one already running, so the action may itself call `cancel()`
/// (a save that cancels any autosave) without cancelling its own request.
@MainActor
public final class Debouncer {
    private let delay: Duration
    private var pending: Task<Void, Never>?

    public init(delay: Duration) {
        self.delay = delay
    }

    /// Runs `action` after `delay`, unless called again or cancelled first.
    public func schedule(_ action: @escaping @MainActor () async -> Void) {
        pending?.cancel()
        pending = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            // The wait is over: from here this is a request, not a pending call.
            self.pending = nil
            await action()
        }
    }

    /// Drops the call still waiting, if there is one.
    public func cancel() {
        pending?.cancel()
        pending = nil
    }
}
