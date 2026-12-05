import CloudKit
import Foundation
import TranscribeKit

/// Routes an iCloud push by the database it is about (`sharing.md` "Pushes route by database scope"), never by
/// subscription id: the server folds the database subscriptions of one database into one, so the id a push carries
/// may be another app's or the engine's (`CloudKitTransport.ensureOwnSubscription`).
///
/// - The private database (`Library` sync, and the owner's share zones, which only the owner's passes read) →
///   `.library`; the shared database (shares from other people) → `.shared`.
/// - Not an iCloud push, a public-database push, or a scope this build does not know → `.unknown`: the app runs both
///   fetches, which costs a fetch and never misses one.
/// - Reads only the payload's notification type and scope: never record names, zone owners or anything personal.
public enum CloudPushRouter {
    /// The target of a remote notification's `userInfo` (the iPhone's `[AnyHashable: Any]`, the Mac's `[String: Any]`).
    public static func target(userInfo: [AnyHashable: Any]) -> PushTarget {
        guard userInfo["ck"] != nil, let notification = CKNotification(fromRemoteNotificationDictionary: userInfo) else {
            return .unknown
        }
        return target(scope: scope(of: notification))
    }

    /// The database scope a notification names; nil for a kind that names none.
    static func scope(of notification: CKNotification) -> CKDatabase.Scope? {
        switch notification {
        case let n as CKDatabaseNotification: n.databaseScope
        case let n as CKRecordZoneNotification: n.databaseScope
        case let n as CKQueryNotification: n.databaseScope
        default: nil
        }
    }

    /// `.private` → `.library`, `.shared` → `.shared`, anything else → `.unknown`.
    public static func target(scope: CKDatabase.Scope?) -> PushTarget {
        switch scope {
        case .private?: .library
        case .shared?: .shared
        default: .unknown
        }
    }
}
