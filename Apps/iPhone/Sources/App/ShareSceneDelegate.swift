// Only to take the invitation the system hands over (`CKShare.Metadata`) and wrap it at once
// (`CloudKitShareTransport.invitation`); nothing else in the app uses CloudKit.
import CloudKit
import OSLog
import TranscribeCloudKit
import TranscribeKit
import UIKit

/// The window scene's delegate (`sharing-ui.md` "Recipient screens"), set by `PushDelegate`'s
/// `configurationForConnecting`, only to receive share invitations: iOS 26 and later hand them to the scene, not the
/// app delegate (`application(_:userDidAcceptCloudKitShareWith:)` is deprecated). A link opened while the app runs
/// arrives through `windowScene(_:userDidAcceptCloudKitShareWith:)`; a link that launches the app comes in the scene's
/// connection options. Either way the invitation waits in `ShareInviteInbox` for the accept sheet, which asks first.
/// It also takes w2solutions.ai invite links (universal links, `scene(_:continue:)` and a cold launch's user
/// activities), which wait in the inbox to be read (contact-sharing.md "Release 2").
/// SwiftUI still makes and owns the window. Never run on a device yet (`sharing-status.md` "Not yet verified").
final class ShareSceneDelegate: NSObject, UIWindowSceneDelegate {
    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "sharing")

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata { Self.deliver(metadata) }
        // A w2solutions.ai invite link that launched the app (a universal link: `applinks:w2solutions.ai`).
        for activity in connectionOptions.userActivities { Self.deliver(activity) }
    }

    /// A universal link tapped while the app runs (contact-sharing.md "Release 2: the link, the invite page and
    /// accepting"). SwiftUI's `onContinueUserActivity` on the root gets it too; the inbox drops the second.
    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        Self.deliver(userActivity)
    }

    /// An invite link (`https://w2solutions.ai/transcribe/invite?t=…`) waits in the inbox to be read; any other
    /// activity is not this delegate's. Logs no link.
    static func deliver(_ activity: NSUserActivity) {
        guard activity.activityType == NSUserActivityTypeBrowsingWeb, let url = activity.webpageURL else { return }
        if ShareInviteInbox.shared.receive(link: url) { log.notice("Invite link received") }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        Self.deliver(cloudKitShareMetadata)
    }

    /// Wraps the system's invitation for the kit (another app's share reads "That isn't a Transcribe invitation
    /// link."). Logs no name or link.
    static func deliver(_ metadata: CKShare.Metadata) {
        do {
            ShareInviteInbox.shared.receive(try CloudKitShareTransport.invitation(metadata))
            log.notice("Share invitation received")
        } catch {
            log.notice("Share invitation refused: not this app's")
            ShareInviteInbox.shared.refuse((error as? ShareAcceptError) ?? .notAShare)
        }
    }
}
