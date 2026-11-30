import Foundation
import OSLog
import TranscribeKit
import UserNotifications

/// Always-on's local notifications on the iPhone (design §8), through `UNUserNotificationCenter`.
///
/// One request at a time, identifier `alwaysOn`: scheduling replaces the pending one, and `clear()` removes the pending
/// and the delivered one. `AlwaysOnNotice` decides when (never while in front); this type only posts. The wording is
/// `AlwaysOnCopy.notification(_:)`. No categories, actions or delegate: a tap opens the app with the default
/// behaviour, and the controller's `appPhase(.active)` then resumes listening and clears the notification. The
/// interruption level is left as it is (never `.timeSensitive`). Local notifications need no entitlement and no
/// Info.plist key.
///
/// Logs (category `alwaysOn`, public) say only the kind and whether an add or a permission request failed, never
/// anything about recordings.
@MainActor final class LocalNotifier: AlwaysOnNotifying {
    static let identifier = "alwaysOn"
    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "alwaysOn")

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    init() {}

    /// Asked only from the consent sheet's Turn On, with the app in front. Already allowed answers true without a
    /// prompt; already refused answers false without one.
    func requestPermission() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            Self.log.info("notification permission \(granted ? "granted" : "not granted", privacy: .public)")
            return granted
        } catch {
            Self.log.error("notification permission request failed: \(String(describing: type(of: error)), privacy: .public)")
            return false
        }
    }

    /// Replaces any pending always-on notification. Returns once the add has finished (or failed), so the caller's
    /// short background task covers it.
    func schedule(_ kind: AlwaysOnNotice.Kind, after: TimeInterval) async {
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        let copy = AlwaysOnCopy.notification(kind)
        let content = UNMutableNotificationContent()
        content.title = copy.title
        content.body = copy.body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, after), repeats: false)
        let request = UNNotificationRequest(identifier: Self.identifier, content: content, trigger: trigger)
        do {
            try await center.add(request)
        } catch {
            Self.log.error("notification \(kind.rawValue, privacy: .public) not added: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    /// The system's answer now: refused, allowed (including provisional and ephemeral), or nil while never asked.
    func permissionDenied() async -> Bool? {
        switch await center.notificationSettings().authorizationStatus {
        case .denied: return true
        case .authorized, .provisional, .ephemeral: return false
        case .notDetermined: return nil
        @unknown default: return nil
        }
    }

    func clear() {
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
    }
}
