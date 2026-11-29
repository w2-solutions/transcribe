import Foundation

/// A scheduled timer; `cancel()` stops it from firing (it does nothing after it fired).
@MainActor public final class AlwaysOnTimerToken {
    private var onCancel: (@MainActor () -> Void)?

    public init(onCancel: @escaping @MainActor () -> Void) { self.onCancel = onCancel }

    public func cancel() {
        let cancel = onCancel
        onCancel = nil
        cancel?()
    }
}

/// Every timer always-on uses: retries, the 1 s background retry, the 2 s settle after a Mac wake and the 60 s
/// heartbeat. Injected, so tests fire them by hand (`ManualAlwaysOnTimers`).
@MainActor public protocol AlwaysOnTimers: AnyObject {
    /// Runs `action` on the main actor once, `seconds` from now, unless the token is cancelled first.
    func after(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> AlwaysOnTimerToken
}

/// Real timers: a main-actor task that sleeps.
@MainActor public final class LiveAlwaysOnTimers: AlwaysOnTimers {
    public init() {}

    public func after(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> AlwaysOnTimerToken {
        let task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int64((Swift.max(0, seconds) * 1000).rounded())))
            guard !Task.isCancelled else { return }
            action()
        }
        return AlwaysOnTimerToken { task.cancel() }
    }
}
