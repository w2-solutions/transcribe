import Foundation

/// The iPhone's local notifications for always-on (one identifier, `alwaysOn`; `AlwaysOnNotice` decides when). The
/// iPhone app gives a UserNotifications implementation; the Mac and UI tests give none.
@MainActor public protocol AlwaysOnNotifying: AnyObject {
    /// Asks for permission to notify (only in front, from the consent sheet's Turn On). True when allowed.
    func requestPermission() async -> Bool
    /// Replaces any pending always-on notification with `kind`, delivered after `after` seconds. Returns once the
    /// request has been added, so a short background task around it covers the add.
    func schedule(_ kind: AlwaysOnNotice.Kind, after: TimeInterval) async
    /// Removes the pending and the delivered always-on notification.
    func clear()
    /// Whether notifications are refused now, read without asking (the user can turn them off or on in Settings at any
    /// time, and a relaunch would otherwise forget `requestPermission()`'s answer). Nil when not known yet (never
    /// asked), which leaves the controller's last answer as it is.
    func permissionDenied() async -> Bool?
}

public extension AlwaysOnNotifying {
    func permissionDenied() async -> Bool? { nil }
}
