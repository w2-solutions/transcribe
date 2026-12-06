import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// Sharing beside `Library` sync (`sharing.md`): share zones never reach the `Library` fetch, Remove iCloud Copy
    /// deletes every share zone before the `Library` zone and lists again after it (a failure leaves everything), and
    /// sync off with Keep pauses the owner without touching what was shared.
    @Suite("Sync: sharing beside Library sync")
    @MainActor
    struct SharingCompatTests {
        typealias F = OwnerFixture

        func share(_ f: OwnerFixture) async throws {
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .audio)
            try await f.invite()
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2), f.xa(f.r1), f.xa(f.r2)])
        }

        /// With the fakes this checks only that the owner writes nothing into the `Library` zone: `FakeCloud` keeps share
        /// zones apart and `FakeTransport` reads only `Library`, so it cannot catch a `CKSyncEngine` fetch that is not
        /// scoped to `Library`. That property rests on `CloudKitTransportTests.libraryScopedOptions`.
        @Test func shareZonesAreInvisibleToTheLibraryFetch() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .audio)
            try await f.invite()
            await f.a.audio.drain()   // the one copy of the audio and its marker first
            await f.settleLibrary()
            let librarySequence = await f.cloud.sequence(account: F.account)
            await f.a.sharing.drain()
            #expect(await f.names()?.count == 5, "copies were written")
            // Writing copies changed nothing the Library zone holds or feeds.
            #expect(await f.cloud.sequence(account: F.account) == librarySequence)
            let libraryNames = await f.cloud.records(account: F.account).keys
            #expect(!libraryNames.contains { $0 == "info" || $0.hasPrefix("xr.") || $0.hasPrefix("xa.") })
            // B, which fetches the Library zone, holds the same library and nothing more.
            await f.settleLibrary()
            expectConverged(f.devices)
            #expect(f.b.count(Recording.self) == 3)
        }

        @Test func removeICloudCopyDeletesShareZonesBeforeAndAfter() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try await share(f)
            // Another owner device's pass makes a zone after A's listing (here: while A deletes the first zone).
            let late = ShareZoneName.zoneName(personID: UUID())
            let transport = try #require(f.a.shareTransport)
            await f.cloud.setShareHook(onceOnMain(.deleteZone, zone: f.zone) {
                try? await transport.ensureZone(late)
            })
            try await f.a.sync.disable(removeCloudCopy: true)
            await f.cloud.setShareHook(nil)
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty, "listed again after the Library zone")
            #expect(await !f.cloud.zoneExists(account: F.account))
            #expect(!f.a.settings.syncEnabled)
            // People and rules stay here; nothing is cached for the zones any more.
            #expect(try f.a.store.people().map(\.id) == [f.sam])
            #expect(try f.a.store.shareRules().count == 1)
            #expect(try f.a.sharingStore?.ownedZones(SharingScope(accountHash: F.account, environment: nil)).isEmpty == true)

            // Sync on again: a new share is needed (the person is invited again); nothing is sent before.
            await f.a.sync.enable()
            await f.settleSharing([f.a])
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty)
            try await f.invite()
            await f.settleSharing([f.a])
            #expect(await f.names()?.count == 5)
        }

        @Test func aFailedShareZoneDeleteLeavesEverything() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try await share(f)
            await f.cloud.failNextShare(.deleteZone, with: .networkUnavailable)
            await #expect(throws: ShareTransportError.self) { try await f.a.sync.disable(removeCloudCopy: true) }
            #expect(f.a.settings.syncEnabled)
            #expect(await f.cloud.zoneExists(account: F.account))
            #expect(await f.cloud.shareZoneNames(owner: F.account) == [f.zone])
            // Passes run again.
            try f.a.store.rename(id: f.r1, title: "Still shared")
            await f.settleSharing()
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] == .string("Still shared"))
        }

        @Test func syncOffPausesTheOwner() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try await share(f)
            let seq = await f.sequence()
            try await f.a.sync.disable(removeCloudCopy: false)
            try f.a.store.rename(id: f.r1, title: "While off")
            try f.a.store.removeTag(f.work, fromRecording: f.r2)
            await f.a.sharing.drain()
            #expect(await f.sequence() == seq, "the zone and its copies stay as they are")
            #expect(await f.names()?.count == 5)

            await f.a.sync.enable()
            await f.settleSharing([f.a, f.b])
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] == .string("While off"))
            // The untag was made while sync was off, so no fast-path flush saw it: it waits, then is held.
            #expect(await f.names()?.contains(f.xr(f.r2)) == true)
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r2]])
        }
    }
}

extension OwnerFixture {
    /// `settle` over both devices.
    func settleLibrary() async { await settle(devices) }
}
