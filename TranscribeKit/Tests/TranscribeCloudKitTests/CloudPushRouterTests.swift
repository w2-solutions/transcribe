import CloudKit
import Foundation
import Testing
@testable import TranscribeCloudKit
@testable import TranscribeKit

/// Pushes route by database scope, never by subscription id (`sharing.md` "Pushes route by database scope").
///
/// The payloads are what CloudKit's own parser reads (`CKNotification(fromRemoteNotificationDictionary:)`, checked on
/// the build Mac on 2026-12-04): `ck.met` for a database notification, `ck.fet` for a zone notification, `ck.qry` for
/// a query notification, each with `dbs` (1 private, 2 public, 3 shared).
@Suite("CloudKit: push router")
struct CloudPushRouterTests {
    static func database(_ dbs: Int, subscription: String = "changes.ai.w2solutions.transcribe") -> [AnyHashable: Any] {
        ["aps": ["content-available": 1],
         "ck": ["ce": 2, "cid": "iCloud.ai.w2solutions.transcribe", "nid": "n-1", "met": ["dbs": dbs, "sid": subscription]]]
    }

    static func zone(_ dbs: Int) -> [AnyHashable: Any] {
        ["ck": ["ce": 2, "cid": "iCloud.ai.w2solutions.transcribe", "nid": "n-2",
                "fet": ["zid": "Library", "zoid": "_owner", "dbs": dbs, "sid": "zone-changes-3.ai.w2solutions.transcribe.mac"]]]
    }

    @Test func theScopeDecides() {
        #expect(CloudPushRouter.target(scope: .private) == .library)
        #expect(CloudPushRouter.target(scope: .shared) == .shared)
        #expect(CloudPushRouter.target(scope: .public) == .unknown)
        #expect(CloudPushRouter.target(scope: nil) == .unknown)
    }

    @Test func databaseAndZonePushesRouteByScope() {
        #expect(CloudPushRouter.target(userInfo: Self.database(1)) == .library)
        #expect(CloudPushRouter.target(userInfo: Self.database(3)) == .shared)
        #expect(CloudPushRouter.target(userInfo: Self.database(2)) == .unknown)   // public: not ours
        #expect(CloudPushRouter.target(userInfo: Self.zone(1)) == .library)
        #expect(CloudPushRouter.target(userInfo: Self.zone(3)) == .shared)
    }

    @Test func theSubscriptionIDNeverDecides() {
        // The server folds subscriptions: a shared push may carry the private subscription's id, and back.
        #expect(CloudPushRouter.target(userInfo: Self.database(3, subscription: "changes.ai.w2solutions.transcribe")) == .shared)
        #expect(CloudPushRouter.target(userInfo: Self.database(1, subscription: "shared-changes.ai.w2solutions.transcribe")) == .library)
    }

    @Test func otherPushesRunBoth() {
        #expect(CloudPushRouter.target(userInfo: [:]) == .unknown)
        #expect(CloudPushRouter.target(userInfo: ["aps": ["content-available": 1]]) == .unknown)
        #expect(CloudPushRouter.target(userInfo: ["ck": ["cid": "iCloud.ai.w2solutions.transcribe"]]) == .unknown)
        #expect(CloudPushRouter.target(userInfo: Self.database(0)) == .unknown)
        // The Mac hands over `[String: Any]`.
        let mac: [String: Any] = ["ck": ["ce": 2, "cid": "iCloud.x", "nid": "n", "met": ["dbs": 3, "sid": "s"]]]
        #expect(CloudPushRouter.target(userInfo: mac) == .shared)
    }

    @Test func whatEachTargetRuns() {
        #expect(PushTarget.library.includesLibrary && !PushTarget.library.includesShared)
        #expect(!PushTarget.shared.includesLibrary && PushTarget.shared.includesShared)
        #expect(PushTarget.unknown.includesLibrary && PushTarget.unknown.includesShared)
    }
}
