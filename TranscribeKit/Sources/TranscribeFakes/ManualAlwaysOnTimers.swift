import Foundation
import TranscribeKit

/// Always-on's timers, fired by hand (`swift test`). Nothing fires by itself: `fire(atOrBefore:)` runs every pending
/// timer whose delay is at most that many seconds, in the order they were scheduled. Timers scheduled while firing
/// wait for the next call.
@MainActor
public final class ManualAlwaysOnTimers: AlwaysOnTimers {
    private struct Entry {
        let id: Int
        let seconds: TimeInterval
        let action: @MainActor () -> Void
    }

    private var entries: [Entry] = []
    private var nextID = 0
    /// Every delay ever scheduled, in order (cancelled ones included).
    public private(set) var history: [TimeInterval] = []

    public init() {}

    /// The delays of the timers waiting now, in the order they were scheduled.
    public var pending: [TimeInterval] { entries.map(\.seconds) }

    public func after(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> AlwaysOnTimerToken {
        nextID += 1
        let id = nextID
        entries.append(Entry(id: id, seconds: seconds, action: action))
        history.append(seconds)
        return AlwaysOnTimerToken { [weak self] in self?.entries.removeAll { $0.id == id } }
    }

    /// Fires the pending timers whose delay is at most `seconds`. Returns how many fired.
    @discardableResult public func fire(atOrBefore seconds: TimeInterval) -> Int {
        let due = entries.filter { $0.seconds <= seconds + 1e-9 }
        let ids = Set(due.map(\.id))
        entries.removeAll { ids.contains($0.id) }
        for entry in due { entry.action() }
        return due.count
    }

    /// Fires the pending timers with exactly this delay. Returns how many fired.
    @discardableResult public func fire(delay seconds: TimeInterval) -> Int {
        let due = entries.filter { abs($0.seconds - seconds) < 1e-9 }
        let ids = Set(due.map(\.id))
        entries.removeAll { ids.contains($0.id) }
        for entry in due { entry.action() }
        return due.count
    }

    /// True when a timer with exactly this delay is waiting.
    public func isPending(_ seconds: TimeInterval) -> Bool { entries.contains { abs($0.seconds - seconds) < 1e-9 } }
}
