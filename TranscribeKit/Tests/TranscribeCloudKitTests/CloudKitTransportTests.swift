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

    /// The whole decision `catchUp` makes on `zoneNotFound`, as it calls it.
    @Test func theCatchUpsWholeZoneDecision() {
        func decide(hadToken: Bool, pending: [CKSyncEngine.PendingDatabaseChange]?, wantsZone: Bool, reported: Bool = false) -> Bool {
            CloudKitTransport.catchUpReportsDeletion(hadToken: hadToken, pendingDatabaseChanges: pending, wantsZone: wantsZone,
                                                     alreadyReported: reported, zoneID: library)
        }
        // A token that came back expired and was cleared still counts: `hadToken` is what the catch-up began with.
        #expect(decide(hadToken: true, pending: [], wantsZone: true))
        // With an engine, its pending changes decide, never `wantsZone` (true on every run after `ensureZone`).
        #expect(decide(hadToken: true, pending: [.saveZone(CKRecordZone(zoneID: shareZone))], wantsZone: true))
        #expect(!decide(hadToken: true, pending: [.saveZone(CKRecordZone(zoneID: library))], wantsZone: false))
        // With no engine, `wantsZone` stands in for a zone save waiting.
        #expect(!decide(hadToken: true, pending: nil, wantsZone: true))
        #expect(decide(hadToken: true, pending: nil, wantsZone: false))
        #expect(!decide(hadToken: false, pending: nil, wantsZone: false))
        // Already reported (by the engine or an earlier catch-up): no second report.
        #expect(!decide(hadToken: true, pending: [], wantsZone: false, reported: true))
    }

    /// One report per start, shared by the engine's `fetchedDatabaseChanges` and the catch-up, whichever comes first.
    @Test func aZoneDeletionIsReportedOncePerStart() {
        var report = CloudKitTransport.ZoneDeletionReport()
        func engine() -> Bool { report.engineReports() }
        func catchUp(hadToken: Bool) -> Bool {
            report.catchUpReports(hadToken: hadToken, pendingDatabaseChanges: [], wantsZone: false, zoneID: library)
        }
        let first = engine(), again = engine(), thenCatchUp = catchUp(hadToken: true)
        #expect(first && !again && !thenCatchUp)

        report.reset()   // `start`
        let firstSync = catchUp(hadToken: false)
        #expect(!firstSync && !report.reported)   // a first sync's missing zone is no report, so a later real one goes out
        let real = catchUp(hadToken: true), engineAfter = engine(), catchUpAgain = catchUp(hadToken: true)
        #expect(real && !engineAfter && !catchUpAgain)
    }
}
