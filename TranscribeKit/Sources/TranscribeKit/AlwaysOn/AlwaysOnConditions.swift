import Foundation
import Synchronization

/// The device conditions that pause always-on: Low Power Mode, heat and free space. Its own type and its own handler,
/// apart from audio sync's `DeviceConditions` (which has a single handler). `AlwaysOnConditionsGate` adds the
/// hysteresis.
public protocol AlwaysOnConditions: AnyObject, Sendable {
    var lowPower: Bool { get }
    var thermal: ThermalLevel { get }
    /// Free space for important usage on the volume holding `url`; nil when unknown.
    func freeBytes(at url: URL) -> Int64?
    /// `handler` runs (any thread) when Low Power Mode or the thermal state changes. Free space has no notification:
    /// the controller reads it on its heartbeat.
    func setOnChange(_ handler: @escaping @Sendable () -> Void)
}

/// `ProcessInfo` Low Power Mode and thermal state, with their notifications, and
/// `volumeAvailableCapacityForImportantUsage`.
public final class LiveAlwaysOnConditions: AlwaysOnConditions, @unchecked Sendable {
    private let handler = Mutex<(@Sendable () -> Void)?>(nil)
    private var observers: [any NSObjectProtocol] = []

    public init() {
        let center = NotificationCenter.default
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.fire()
            })
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    public var lowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

    public var thermal: ThermalLevel { Self.level(ProcessInfo.processInfo.thermalState) }

    public func freeBytes(at url: URL) -> Int64? {
        // The folder may not exist yet: ask about the nearest one that does.
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
            probe = probe.deletingLastPathComponent()
        }
        return (try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    public func setOnChange(_ handler: @escaping @Sendable () -> Void) {
        self.handler.withLock { $0 = handler }
    }

    static func level(_ state: ProcessInfo.ThermalState) -> ThermalLevel {
        switch state {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .critical
        }
    }

    private func fire() {
        let handler = self.handler.withLock { $0 }
        handler?()
    }
}
