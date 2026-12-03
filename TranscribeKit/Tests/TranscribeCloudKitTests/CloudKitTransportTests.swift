import CloudKit
import Foundation
import Testing
@testable import TranscribeCloudKit
@testable import TranscribeKit

/// The pure parts of `CloudKitTransport` that V8 added (`summaries.md` "Engine fetch scoped to `Library`"): the engine's
/// fetch options limited to the `Library` zone, and when the catch-up reports a missing zone as deleted. Nothing here
/// talks to CloudKit.
@Suite("CloudKit: transport")
struct CloudKitTransportTests {
    let library = CKRecordCodec.zoneID
    let shareZone = CKRecordZone.ID(zoneName: "Share-2F0C", ownerName: CKCurrentUserDefaultName)
    let otherOwners = CKRecordZone.ID(zoneName: "Library", ownerName: "_someoneElse")

    @Test func libraryScopedOptions() {
        let group = CKOperationGroup()
        group.name = "test"
        for scope: CKSyncEngine.FetchChangesOptions.Scope in [.all, .allExcluding([library]), .zoneIDs([shareZone])] {
            var options = CKSyncEngine.FetchChangesOptions(scope: scope, operationGroup: group)
            options.prioritizedZoneIDs = [library]
            let scoped = CloudKitTransport.libraryScoped(options, zoneID: library)
            #expect(scoped.scope.contains(library))
            #expect(!scoped.scope.contains(shareZone))
            #expect(!scoped.scope.contains(otherOwners))
            #expect(!scoped.scope.contains(CKRecordZone.default().zoneID))
            #expect(scoped.operationGroup.name == group.name)   // kept (the getter hands back a copy)
            #expect(scoped.prioritizedZoneIDs == [library])
        }
        // The default options, as `fetchChanges` passes them.
        let fromDefault = CloudKitTransport.libraryScoped(.init(), zoneID: library)
        #expect(fromDefault.scope.contains(library) && !fromDefault.scope.contains(shareZone))
    }

    /// A zone the catch-up has read before (it held a token) with no save of it waiting was deleted.
    @Test func aMissingZoneInTheCatchUpIsReported() {
        #expect(CloudKitTransport.catchUpMissingZoneIsDeletion(hadToken: true, saveZonePending: false))
        #expect(!CloudKitTransport.savesZone([], zoneID: library))
        #expect(!CloudKitTransport.savesZone([.deleteZone(library), .saveZone(CKRecordZone(zoneID: shareZone))], zoneID: library))
    }

    /// The first sync of a new account, and sync on again after Remove iCloud Copy, fetch before the queued zone save goes
    /// out: no token yet (`start` with no engine state clears it), or a zone save pending. Neither is a deletion.
    @Test func aNewAccountsFirstFetchIsNotAZoneDeletion() {
        #expect(!CloudKitTransport.catchUpMissingZoneIsDeletion(hadToken: false, saveZonePending: false))
        #expect(!CloudKitTransport.catchUpMissingZoneIsDeletion(hadToken: false, saveZonePending: true))
        #expect(!CloudKitTransport.catchUpMissingZoneIsDeletion(hadToken: true, saveZonePending: true))
        let pending: [CKSyncEngine.PendingDatabaseChange] = [.saveZone(CKRecordZone(zoneID: library))]
        #expect(CloudKitTransport.savesZone(pending, zoneID: library))
        #expect(!CloudKitTransport.catchUpMissingZoneIsDeletion(hadToken: true,
                                                                  saveZonePending: CloudKitTransport.savesZone(pending, zoneID: library)))
    }
}
