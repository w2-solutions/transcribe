import Foundation
import Synchronization
import TranscribeKit

/// Always-on's device conditions with settable values (`swift test`, fake-engine runs and UI tests). Setting a value
/// does not notify: call `changed()`, as the real notifications would. `play(fact:)` plays out a
/// `TRANSCRIBE_ALWAYS_ON_FACT` that belongs to the conditions (`lowPower`, `hot`, `storage`).
public final class FakeAlwaysOnConditions: AlwaysOnConditions, @unchecked Sendable {
    private struct State {
        var lowPower: Bool
        var thermal: ThermalLevel
        var free: Int64?
        var onChange: (@Sendable () -> Void)?
        var freeQueries = 0
    }

    private let state: Mutex<State>

    /// `free` nil reads as unknown (the gate keeps its last answer, so storage never pauses).
    public init(lowPower: Bool = false, thermal: ThermalLevel = .nominal, free: Int64? = nil) {
        state = Mutex(State(lowPower: lowPower, thermal: thermal, free: free))
    }

    public var lowPower: Bool {
        get { state.withLock { $0.lowPower } }
        set { state.withLock { $0.lowPower = newValue } }
    }

    public var thermal: ThermalLevel {
        get { state.withLock { $0.thermal } }
        set { state.withLock { $0.thermal = newValue } }
    }

    /// What every volume reports for important usage; nil = unknown.
    public var free: Int64? {
        get { state.withLock { $0.free } }
        set { state.withLock { $0.free = newValue } }
    }

    /// How often free space was asked for.
    public var freeQueries: Int { state.withLock { $0.freeQueries } }

    public func freeBytes(at url: URL) -> Int64? {
        state.withLock { s in
            s.freeQueries += 1
            return s.free
        }
    }

    public func setOnChange(_ handler: @escaping @Sendable () -> Void) {
        state.withLock { $0.onChange = handler }
    }

    /// Fires the change handler, as a Low Power Mode or thermal notification would.
    public func changed() {
        let handler = state.withLock { $0.onChange }
        handler?()
    }

    /// The value a condition fact sets: Low Power Mode on, `.serious` heat, or 500 MB free. Other facts (and nil)
    /// set nothing and return false.
    @discardableResult public func apply(fact: String?) -> Bool {
        switch FakeAlwaysOnFact(raw: fact) {
        case .lowPower?: lowPower = true
        case .hot?: thermal = .serious
        case .storage?: free = 500_000_000
        default: return false
        }
        return true
    }

    /// Plays a condition fact `after` seconds of real time (`TRANSCRIBE_ALWAYS_ON_FACT`), then calls `changed()`.
    /// Facts that are not the conditions' do nothing.
    public func play(fact: String?, after seconds: TimeInterval = FakeAlwaysOnCapture.factAfter) {
        guard let kind = FakeAlwaysOnFact(raw: fact), [.lowPower, .hot, .storage].contains(kind) else { return }
        Task { [self] in
            try? await Task.sleep(for: .milliseconds(Int64(seconds * 1000)))
            apply(fact: kind.rawValue)
            changed()
        }
    }
}
