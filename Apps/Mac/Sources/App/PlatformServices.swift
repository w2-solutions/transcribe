import AppKit
// Only to take the invitation the system hands over (`CKShare.Metadata`) and wrap it at once
// (`CloudKitShareTransport.invitation`); nothing else in the app uses CloudKit.
import CloudKit
import Foundation
import OSLog
import TranscribeCloudKit
import TranscribeCore
import TranscribeKit

/// The Mac app's platform-specific services, used by the shared `Composition`.
/// Same API as the iPhone app's `PlatformServices`.
@MainActor enum PlatformServices {
    static func backgroundBridge(uiTesting: Bool) -> any BackgroundTaskBridge {
        uiTesting ? NoopBackgroundTaskBridge() : MacActivityBridge()
    }

    /// The install id lives in a file in the app's container (no Keychain prompts on a Developer ID build).
    static func deviceIdentity(uiTesting: Bool) -> any DeviceIdentity {
        if uiTesting { return FixedDeviceIdentity("test-device") }
        return FileDeviceIdentity(root: AppPaths(config: LaunchConfig.current).root)
    }

    static let platform: DevicePlatform = .mac

    /// None: the Mac app always ships its speech models inside the app (its updates are Sparkle deltas).
    static func modelsFetcher() -> (any SpeechModelsFetcher)? { nil }

    /// None: the Mac never posts always-on notices (it re-arms at every launch, and its pauses show in the menu bar).
    static func alwaysOnNotifier(uiTesting: Bool) -> (any AlwaysOnNotifying)? { nil }

    /// None: a Mac app is never suspended, so `AppActivity` always reads as in front (SwiftUI reports `.background`
    /// when the windows close, and the app keeps running).
    static var activityPhase: (@MainActor () -> AppPhase)? { nil }

    /// While sync is on, iCloud pushes tell `CKSyncEngine` to fetch (§8.4 item 9), and the app syncs on each one
    /// (`PushDelegate.onPush`). Called by `AppEnvironment.followSyncSwitchForPushes`, from `App.init`'s task, not from a
    /// window: at launch when sync is on and whenever it is turned on.
    static func registerForRemoteNotifications() {
        pushLog.notice("Registering for remote notifications")
        NSApplication.shared.registerForRemoteNotifications()
    }

    /// The Mac syncs each time the app becomes active, and checks every 60 s whenever Transcribe runs, behind other
    /// apps and with no window too (Liam, 2026-12-03; `SyncCoordinator.pollsWhileRunning`, set by `AppEnvironment`),
    /// so a missed push only delays a change. Resigning active changes audio's foreground state and makes the check's
    /// rounds records-only. Followed from `App.init`, not from a window (`AppEnvironment.followAppActivation`), so
    /// closing the main window while another stays open does not leave sync thinking Transcribe is in front. A
    /// launch's own sync start is never doubled: the coordinator skips a refresh while it starts.
    static func followAppActivation(_ env: AppEnvironment) {
        env.followAppActivation(becameActive: NSApplication.didBecomeActiveNotification,
                                resignedActive: NSApplication.didResignActiveNotification)
        // The model report's `away` (`model-providers.md` D8): written and sent at sleep, cleared at wake; quitting is
        // `PushDelegate.applicationShouldTerminate`.
        env.followSystemSleep(center: NSWorkspace.shared.notificationCenter, willSleep: NSWorkspace.willSleepNotification,
                              didWake: NSWorkspace.didWakeNotification)
        PushDelegate.onQuit = { [weak env] in env?.prepareToQuit() }
    }
}

let pushLog = Logger(subsystem: "ai.w2solutions.transcribe", category: "push")

/// Logs whether push registration worked and every push that arrives, and syncs on a push. Without it a failed
/// registration is silent. Never logs the token or a push's contents.
@MainActor final class PushDelegate: NSObject, NSApplicationDelegate {
    /// Set by the app once its environment exists. Gets the database the push is about (`CloudPushRouter`):
    /// `.library`, `.shared`, or `.unknown` (run both).
    static var onPush: (@MainActor (PushTarget) async -> Void)?
    /// Set by the app once its environment exists (`AppEnvironment.prepareToQuit`): the model report's `away` write and
    /// its send, which quitting waits for, at most 3 s. nil, or a nil task: quit at once.
    static var onQuit: (@MainActor () -> Task<Void, Never>?)?

    /// Quitting waits for the `away` send (`model-providers.md` D8, best effort) and then replies.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let wait = Self.onQuit?() else { return .terminateNow }
        Task { @MainActor in
            await wait.value
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        pushLog.notice("Registered for remote notifications (token of \(deviceToken.count, privacy: .public) bytes)")
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        let e = error as NSError
        pushLog.error("Registering for remote notifications failed: \(e.domain, privacy: .public) \(e.code, privacy: .public)")
    }

    /// The user opened a share link that macOS routed to Transcribe (`sharing-ui.md` "Recipient screens"): the
    /// invitation waits in `ShareInviteInbox` for the accept sheet, which asks first; the inbox's hook brings the main
    /// window forward. Another app's share reads "That isn't a Transcribe invitation link.". Never run on a device
    /// yet: whether a link reaches a Developer ID build at all is open, hence Paste Invite Link….
    func application(_ application: NSApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        do {
            ShareInviteInbox.shared.receive(try CloudKitShareTransport.invitation(metadata))
            pushLog.notice("Share invitation received")
        } catch {
            pushLog.notice("Share invitation refused: not this app's")
            ShareInviteInbox.shared.refuse((error as? ShareAcceptError) ?? .notAShare)
        }
    }

    /// A w2solutions.ai invite link (a universal link, `applinks:w2solutions.ai`; contact-sharing.md "Release 2: the
    /// link, the invite page and accepting"): it waits in `ShareInviteInbox` to be read, the inbox's hook brings the
    /// main window forward, and its `.sharingPrompts()` then asks. Any other activity is left to the system. Never run
    /// yet: whether macOS hands a universal link to a Developer ID build is open, hence Paste Invite Link….
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb, let url = userActivity.webpageURL,
              ShareInviteInbox.shared.receive(link: url) else { return false }
        pushLog.notice("Invite link received")
        return true
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        let target = CloudPushRouter.target(userInfo: userInfo)
        pushLog.notice("Remote notification received (iCloud: \(userInfo["ck"] != nil, privacy: .public), for: \(target.rawValue, privacy: .public))")
        Task { await Self.onPush?(target) }
    }
}
