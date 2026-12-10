import Foundation
import Synchronization
import TranscribeCore

/// The scripted `ServerAppOpening` (`model-providers.md` D23): which server apps are installed and running is set by the
/// test, and `open` only records the call. It opens nothing.
public final class FakeServerAppOpener: ServerAppOpening {
    private struct State {
        var installed: Set<ServerKind>
        var running: Set<ServerKind>
        var opened: [ServerKind] = []
    }
    private let state: Mutex<State>

    public init(installed: Set<ServerKind> = [], running: Set<ServerKind> = []) {
        state = Mutex(State(installed: installed, running: running))
    }

    public func isInstalled(_ kind: ServerKind) -> Bool { state.withLock { $0.installed.contains(kind) } }
    public func isRunning(_ kind: ServerKind) -> Bool { state.withLock { $0.running.contains(kind) } }
    public func open(_ kind: ServerKind) { state.withLock { $0.opened.append(kind) } }

    public func setInstalled(_ kinds: Set<ServerKind>) { state.withLock { $0.installed = kinds } }
    public func setRunning(_ kinds: Set<ServerKind>) { state.withLock { $0.running = kinds } }
    /// Every `open` call, in order.
    public var opened: [ServerKind] { state.withLock { $0.opened } }
}
