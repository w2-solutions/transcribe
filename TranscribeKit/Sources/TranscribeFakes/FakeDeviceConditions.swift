import Foundation
import Synchronization
import TranscribeKit

/// Device conditions a test sets by hand. Changing a value does not notify; `change()` does, as a network or power
/// change would, running every handler added (as `LiveDeviceConditions` does).
public final class FakeDeviceConditions: DeviceConditions, @unchecked Sendable {
    private struct State {
        var network: NetworkKind
        var lowPowerMode: Bool
        var free: Int64?
        var freeQueries = 0
        var onChange: [@Sendable () -> Void] = []
    }

    private let state: Mutex<State>

    public init(network: NetworkKind = .unmetered, lowPowerMode: Bool = false, free: Int64? = nil) {
        state = Mutex(State(network: network, lowPowerMode: lowPowerMode, free: free))
    }

    public var network: NetworkKind {
        get { state.withLock { $0.network } }
        set { state.withLock { $0.network = newValue } }
    }

    public var lowPowerMode: Bool {
        get { state.withLock { $0.lowPowerMode } }
        set { state.withLock { $0.lowPowerMode = newValue } }
    }

    /// The free space every volume reports (opportunistic and important alike); nil = unknown.
    public var free: Int64? {
        get { state.withLock { $0.free } }
        set { state.withLock { $0.free = newValue } }
    }

    public func freeBytes(at url: URL, opportunistic: Bool) -> Int64? {
        state.withLock { $0.freeQueries += 1; return $0.free }
    }

    /// How many times the free space was asked for (a live query can be slow: tests check it is not asked per redraw).
    public var freeQueries: Int { state.withLock { $0.freeQueries } }

    public func addOnChange(_ handler: @escaping @Sendable () -> Void) {
        state.withLock { $0.onChange.append(handler) }
    }

    /// Fires every change handler.
    public func change() {
        let handlers = state.withLock { $0.onChange }
        for handler in handlers { handler() }
    }
}
