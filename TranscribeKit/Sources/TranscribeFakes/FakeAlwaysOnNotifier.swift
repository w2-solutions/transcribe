import Foundation
import TranscribeKit

/// Records what always-on asked of the iPhone's notifications (`swift test`): permission requests, schedules and
/// clears, in order. `granted` is the answer to `requestPermission()`; `denied` is what `permissionDenied()` reads (the
/// system's setting now, not recorded in `calls`).
@MainActor
public final class FakeAlwaysOnNotifier: AlwaysOnNotifying {
    public enum Call: Sendable, Equatable {
        case requestPermission
        case schedule(AlwaysOnNotice.Kind, after: TimeInterval)
        case clear
    }

    public var granted: Bool
    public var denied: Bool?
    public private(set) var calls: [Call] = []

    public init(granted: Bool = true) { self.granted = granted }

    /// The notifications scheduled, in order.
    public var scheduled: [(kind: AlwaysOnNotice.Kind, after: TimeInterval)] {
        calls.compactMap { if case .schedule(let k, let a) = $0 { (k, a) } else { nil } }
    }

    public var clearCount: Int { calls.filter { $0 == .clear }.count }
    public var permissionRequests: Int { calls.filter { $0 == .requestPermission }.count }

    /// What would show now: the last scheduled notification, unless a clear came after it.
    public var pending: AlwaysOnNotice.Kind? {
        for call in calls.reversed() {
            switch call {
            case .clear: return nil
            case .schedule(let kind, _): return kind
            case .requestPermission: continue
            }
        }
        return nil
    }

    public func requestPermission() async -> Bool {
        calls.append(.requestPermission)
        return granted
    }

    public func schedule(_ kind: AlwaysOnNotice.Kind, after: TimeInterval) async {
        calls.append(.schedule(kind, after: after))
    }

    public func clear() { calls.append(.clear) }

    public func permissionDenied() async -> Bool? { denied }

    public func reset() { calls = [] }
}
