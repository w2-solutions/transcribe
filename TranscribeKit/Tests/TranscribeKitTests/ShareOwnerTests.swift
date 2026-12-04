import Foundation
import SwiftData
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Two owner devices (A an iPhone, B a Mac) on one account, a recipient account, three ready recordings made on A
/// (r1 and r2 tagged Work), and Sam, a person to share with. Both devices have synced and settled.
@MainActor
struct OwnerFixture {
    static let account = "account-1"
    static let recipient = "sam-account"

    let cloud: FakeCloud
    let clock: TestClock
    let a: FakeDevice
    let b: FakeDevice
    let r1: UUID
    let r2: UUID
    let r3: UUID
    let work: UUID
    let sam: UUID

    /// `bSharing` false: B is an owner device that runs no share owner (an older build, as far as sharing goes).
    static func make(bSharing: Bool = true) async throws -> OwnerFixture {
        let cloud = FakeCloud()
        let clock = TestClock()
        await cloud.setNow { clock.date }
        let a = try FakeDevice("A", cloud: cloud, channel: CaptureChannel.iphone, clock: clock, sharing: true)
        let b = try FakeDevice("B", cloud: cloud, channel: CaptureChannel.mac, clock: clock, sharing: bSharing)
        let r1 = try a.record([SyncVoices.karan(30)])
        clock.advance(60)
        let r2 = try a.record([SyncVoices.liam(31)])
        clock.advance(60)
        let r3 = try a.record([SyncVoices.stranger(32)])
        let work = try a.store.createTag(name: "Work", emoji: nil)
        try a.store.addTag(work, toRecordings: [r1, r2])
        let sam = try a.store.createPerson(label: "Sam", senderName: "Liam")
        await a.sync.enable()
        await b.sync.enable()
        await settle([a, b])
        return OwnerFixture(cloud: cloud, clock: clock, a: a, b: b, r1: r1, r2: r2, r3: r3, work: work, sam: sam)
    }

    var devices: [FakeDevice] { [a, b] }
    var zone: String { ShareZoneName.zoneName(personID: sam) }
    func cleanup() { a.cleanup(); b.cleanup() }

    /// Invites `participant` from `device` through the coordinator (zone and share), as the system UI would, accepting
    /// unless told not to, and reports the save.
    func invite(_ person: UUID? = nil, from device: FakeDevice? = nil, participant: String = recipient,
                accept: Bool = true) async throws {
        let person = person ?? sam
        let device = device ?? a
        let zone = ShareZoneName.zoneName(personID: person)
        _ = try await device.sharing.prepareInvite(personID: person)
        await cloud.invite(owner: Self.account, zoneName: zone, participant: participant)
        if accept { await cloud.acceptShare(participant: participant, owner: Self.account, zoneName: zone) }
        device.sharing.inviteFinished(personID: person, outcome: .saved)
    }

    /// Settles `Library` sync and runs every share owner's passes until no share zone changes.
    func settleSharing(_ devices: [FakeDevice]? = nil) async {
        let devices = devices ?? self.devices
        var last: [Int]?
        for _ in 0..<10 {
            await settle(devices)
            for d in devices where d.sharingOn && d.settings.syncEnabled { await d.sharing.drain() }
            var seqs: [Int] = []
            for zone in await cloud.shareZoneNames(owner: Self.account) {
                seqs.append(await cloud.shareZoneSequence(owner: Self.account, zoneName: zone))
            }
            if seqs == last { return }
            last = seqs
        }
    }

    /// The names of our records in a zone (`cloudkit.zoneshare` left out); nil when the zone does not exist.
    func names(_ zone: String? = nil) async -> Set<String>? {
        guard let records = await cloud.shareRecords(owner: Self.account, zoneName: zone ?? self.zone) else { return nil }
        return Set(records.keys.filter { $0 != FakeCloud.zoneShareName })
    }

    func record(_ name: String, zone: String? = nil) async -> FakeCloud.StoredShareRecord? {
        await cloud.shareRecords(owner: Self.account, zoneName: zone ?? self.zone)?[name]
    }

    func xr(_ id: UUID) -> String { ShareRecordName.recording(id).name }
    func xa(_ id: UUID) -> String { ShareRecordName.audio(id).name }

    func writes(_ d: FakeDevice) async -> Int {
        guard let t = d.shareTransport else { return 0 }
        return await t.recordsWritten + t.recordsDeleted
    }

    func sequence(_ zone: String? = nil) async -> Int {
        await cloud.shareZoneSequence(owner: Self.account, zoneName: zone ?? self.zone)
    }

    /// The contested count `device` keeps for a record of the zone.
    func contested(_ d: FakeDevice, _ name: String) throws -> Int {
        let scope = SharingScope(accountHash: Self.account, environment: nil)
        return try d.sharingStore!.ownedCopies(scope, zoneName: zone).first { $0.recordName == name }?.contested ?? 0
    }
}

/// Runs `work` on the main actor from a share hook (which runs off it) once, the first time `op` reaches the cloud for
/// `zone`; later calls (the work's own requests included) pass through.
func onceOnMain(_ op: FakeCloud.ShareOp, zone: String, _ work: @escaping @MainActor @Sendable () async -> Void)
    -> @Sendable (FakeCloud.ShareOp, String) async -> Void {
    let fired = Mutex(false)
    return { seen, name in
        guard seen == op, name == zone else { return }
        let first = fired.withLock { done in
            defer { done = true }
            return !done
        }
        guard first else { return }
        await Task { @MainActor in await work() }.value
    }
}

extension SyncSuites {
    /// The owner coordinator (`sharing.md` "Decisions: the owner"): copies go only to people who were invited and are
    /// in the share; two owner devices converge on the projection without fighting; a stale device never recreates or
    /// deletes what another wrote; removals nobody here caused wait and are held; quota, a missing zone, a share changed
    /// outside Transcribe and Stop Sharing in the system UI each stop the writes; shared audio is create-only.
    @Suite("Sync: share owner")
    @MainActor
    struct ShareOwnerTests {
        typealias F = OwnerFixture

        func shareWork(_ f: OwnerFixture, level: ShareLevel = .transcript) async throws {
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: level)
            try await f.invite()
            await f.settleSharing()
        }

        // MARK: Writing

        @Test func copiesOnlyAfterInvite() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .transcript)
            await f.settleSharing()
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty, "no zone before an invitation")

            // Invited but nobody in the share yet: the zone and its share exist, and nothing is written.
            _ = try await f.a.sharing.prepareInvite(personID: f.sam)
            f.a.sharing.inviteFinished(personID: f.sam, outcome: .cancelled)
            await f.settleSharing()
            #expect(await f.names() == [])
            #expect(await f.cloud.share(owner: F.account, zoneName: f.zone) != nil)

            // Someone pending is enough.
            await f.cloud.invite(owner: F.account, zoneName: f.zone, participant: F.recipient)
            f.a.sharing.inviteFinished(personID: f.sam, outcome: .saved)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])
            let info = await f.record("info")
            #expect(info?.fields[ShareKey.senderName] == .string("Liam"))
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.level] == .string("transcript"))
        }

        @Test func zeroWritesAfterQuiescence() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try await shareWork(f)
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])
            let seq = await f.sequence()
            let writes = await f.writes(f.a)
            // More rounds, a participant refresh on both, a relaunch of B: nothing is written again.
            f.clock.advance(11 * 60)
            await f.b.relaunch()
            await f.settleSharing()
            #expect(await f.sequence() == seq)
            #expect(await f.writes(f.a) == writes)
            #expect(await f.writes(f.b) == 0, "B found every record equal")
            #expect(f.b.sharing.passCount > 0, "B did run passes")
        }

        @Test func aRenameRewritesOnce() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try await shareWork(f)
            let before = await f.writes(f.a) + f.writes(f.b)
            try f.a.store.rename(id: f.r1, title: "Budget")
            await f.a.sync.syncNow()
            await f.a.sharing.drain()
            await f.b.sync.syncNow()
            await f.b.sharing.drain()
            await f.settleSharing()
            #expect(await f.writes(f.a) + f.writes(f.b) == before + 1)
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] == .string("Budget"))
        }

        @Test func aLevelDropLeavesNoTranscriptOnTheServer() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            #expect(await f.record(f.xr(f.r3))?.fields[ShareKey.transcript] != nil)
            #expect(await f.record(f.xr(f.r3))?.fields[ShareKey.speakers] != nil)
            #expect(await f.names()?.contains(f.xa(f.r3)) == true)

            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .summary)
            await f.settleSharing()
            let copy = await f.record(f.xr(f.r3))
            #expect(copy?.fields[ShareKey.level] == .string("summary"))
            #expect(copy?.fields[ShareKey.transcript] == nil, "the null cleared it")
            #expect(copy?.fields[ShareKey.speakers] == nil)
            #expect(await f.names() == ["info", f.xr(f.r3)], "the audio went with the level")
        }

        // MARK: Removals

        @Test func aRecordingDeleteAnUntagAndAPersonRemoval() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try await shareWork(f)
            try f.a.store.removeTag(f.work, fromRecording: f.r2)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1)], "an untag here removes at once")
            try f.a.store.delete(id: f.r1)
            await f.settleSharing()
            #expect(await f.names() == ["info"], "a delete here removes at once")

            // The person: their zone goes once the person's delete has reached iCloud.
            try await f.a.sharing.stopSharing(personID: f.sam)
            await f.settleSharing()
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty)
            #expect(await f.cloud.record(account: F.account,
                                         recordName: SyncRecordID(type: .sharePerson, entityID: f.sam).recordName) == nil)
            #expect(f.a.sharing.ownedZone(personID: f.sam) == nil)
            #expect(f.b.sharing.ownedZone(personID: f.sam) == nil)
        }

        @Test func aPersonsZoneWaitsForTheirDeleteToBeAcknowledged() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try await shareWork(f)
            // The delete of `shp.` cannot go out (sync sends nothing): the zone stays.
            try f.a.store.deletePerson(id: f.sam)
            let scope = SharingScope(accountHash: F.account, environment: nil)
            await f.a.sharing.deleteZonesOfRemovedPeople(scope, epoch: f.a.sharing.epoch)
            #expect(await f.cloud.shareZoneNames(owner: F.account) == [f.zone], "the delete is not acknowledged yet")
            await f.settleSharing()
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty)
        }

        @Test func remoteCausedRemovalsAreHeld() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            // B, which runs no share owner, untags r2: A did not cause it, so it waits.
            try f.b.store.removeTag(f.work, fromRecording: f.r2)
            await f.settleSharing()
            #expect(await f.names()?.contains(f.xr(f.r2)) == true, "waits 10 minutes")
            #expect(f.a.sharing.heldRemovals.isEmpty)

            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(await f.names()?.contains(f.xr(f.r2)) == true, "held, not removed")
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r2]])

            // Keep: the copy stays.
            f.a.sharing.keepRemovals(personID: f.sam)
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(await f.names()?.contains(f.xr(f.r2)) == true)
            #expect(f.a.sharing.heldRemovals.isEmpty)

            // Another one, confirmed this time.
            try f.b.store.removeTag(f.work, fromRecording: f.r1)
            await f.settleSharing()
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r1]])
            #expect(await f.names()?.contains(f.xr(f.r1)) == true)
            f.a.sharing.confirmRemovals(personID: f.sam)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r2)], "r1 went; r2 was kept")
        }

        @Test func theBrakeHoldsAndConfirms() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            var tagged: [UUID] = []
            for i in 0..<28 {
                f.clock.advance(1)
                tagged.append(try f.a.record([SyncVoices.karan(40 + i)]))
            }
            try f.a.store.addTag(f.work, toRecordings: tagged)
            try await shareWork(f)
            #expect(await f.names()?.count == 31)   // info, r1, r2 and 28 more

            // 27 of 30 copies at once, by this device's user: over 25 and over half, so held.
            try f.a.store.removeTag(f.work, fromRecordings: Array(tagged.prefix(27)))
            await f.settleSharing()
            #expect(await f.names()?.count == 31)
            #expect(f.a.sharing.heldRemovals[f.sam]?.count == 27)

            f.a.sharing.confirmRemovals(personID: f.sam)
            await f.settleSharing()
            #expect(await f.names()?.count == 4)
            #expect(f.a.sharing.heldRemovals.isEmpty)
        }

        @Test func theZoneShareRecordIsNeverDeleted() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try await shareWork(f)
            await f.cloud.injectShareRecord(owner: F.account, zoneName: f.zone, name: "zz.later", type: "Later",
                                            fields: ["x": .string("y")])
            try f.a.store.removeTag(f.work, fromRecordings: [f.r1, f.r2])
            await f.settleSharing()
            let all = Set(await f.cloud.shareRecords(owner: F.account, zoneName: f.zone)?.keys.map { $0 } ?? [])
            #expect(all == [FakeCloud.zoneShareName, "info", "zz.later"])
            #expect(await f.cloud.share(owner: F.account, zoneName: f.zone) != nil)
        }

        // MARK: Two devices, stale and skewed

        @Test func aStaleDeviceNeverRecreatesARemovedCopy() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try await shareWork(f)
            // B's pass refreshes, then (while it reads the participants) A's user untags r1 and A removes its copy.
            // B's projection still has r1, and its fetch shows the copy removed by another device: contested. The
            // recompute after a second refresh no longer wants it.
            f.b.sharing.participantsDue.insert(f.sam)
            await f.cloud.setShareHook(onceOnMain(.shareStatus, zone: f.zone) {
                try? f.a.store.removeTag(f.work, fromRecording: f.r1)
                await f.a.sync.syncNow()
                await f.a.sharing.drain()
            })
            let before = await f.writes(f.b)
            await f.b.sharing.drain()
            await f.cloud.setShareHook(nil)
            #expect(await f.names() == ["info", f.xr(f.r2)])
            #expect(await f.writes(f.b) == before, "B wrote nothing")
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r2)])
        }

        @Test func aStaleDeviceNeverDeletesAnotherDevicesCreate() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try await shareWork(f)
            // While B's pass reads the participants, A's user tags r3 and A writes its copy. B's projection lacks r3.
            f.b.sharing.participantsDue.insert(f.sam)
            await f.cloud.setShareHook(onceOnMain(.shareStatus, zone: f.zone) {
                try? f.a.store.addTag(f.work, toRecording: f.r3)
                await f.a.sync.syncNow()
                await f.a.sharing.drain()
            })
            await f.b.sharing.drain()
            await f.cloud.setShareHook(nil)
            #expect(await f.names()?.contains(f.xr(f.r3)) == true)
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2), f.xr(f.r3)])
            #expect(f.b.sharing.heldRemovals.isEmpty)
        }

        @Test func pvSkewNeverOverwrites() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try await shareWork(f)
            // A newer build (projector 2) rewrote r1's copy.
            await f.cloud.injectShareRecord(owner: F.account, zoneName: f.zone, name: f.xr(f.r1), type: "SharedRecording",
                                            fields: [ShareKey.pv: .int(2), ShareKey.contentHash: .string("newer"),
                                                     ShareKey.writer: .string("0123456789abcdef")])
            try f.a.store.rename(id: f.r1, title: "Changed here")
            await f.settleSharing()
            let copy = await f.record(f.xr(f.r1))
            #expect(copy?.fields[ShareKey.pv] == .int(2))
            #expect(copy?.fields[ShareKey.contentHash] == .string("newer"))
            #expect(try f.contested(f.a, f.xr(f.r1)) == 0)
        }

        @Test func theContestedCapLeavesARecordAloneAfterTwoWrites() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            func overwrite(_ n: Int) async {
                await f.cloud.injectShareRecord(owner: F.account, zoneName: f.zone, name: f.xr(f.r1), type: "SharedRecording",
                                                fields: [ShareKey.contentHash: .string("other-\(n)"),
                                                         ShareKey.writer: .string("fedcba9876543210")])
            }
            for n in 1...2 {
                await overwrite(n)
                await f.a.sharing.drain()
                #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.writer] != .string("fedcba9876543210"), "write \(n)")
                #expect(try f.contested(f.a, f.xr(f.r1)) == n)
            }
            await overwrite(3)
            await f.a.sharing.drain()
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.contentHash] == .string("other-3"), "left alone")
            #expect(try f.contested(f.a, f.xr(f.r1)) == 2)

            // The cap counts per launch.
            await f.a.relaunch()
            await f.a.sync.start()
            await f.a.sharing.drain()
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.writer] != .string("fedcba9876543210"))
            #expect(try f.contested(f.a, f.xr(f.r1)) == 1)
        }

        // MARK: Gates

        @Test func noPassBeforeBothCatchUps() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .transcript)
            await f.a.sharing.drain()
            // A comes through the V9 upgrade, and this run's `"sharing.v9"` catch-up fails: people and rules may be
            // missing, so no pass runs this launch, whatever triggers one.
            f.a.sync.account.catchUpsDone = SyncCoordinator.catchUps.filter { $0 != SyncCoordinator.CatchUp.sharing }
            try f.a.context.save()
            await f.a.relaunch()
            await f.a.transport.failNextRefetch(of: .sharePerson)
            await f.a.sync.start()
            #expect(f.a.sync.account.catchUpsDone?.contains(SyncCoordinator.CatchUp.sharing) == false)
            try await f.invite()
            await f.settleSharing()
            #expect(f.a.sharing.passCount == 0)
            #expect(await f.names() == [])

            // The late-upgrade backfill not done closes the gate too.
            f.a.sync.account.catchUpsDone = SyncCoordinator.catchUps.filter { $0 != SyncCoordinator.CatchUp.recordingFields }
            #expect(!f.a.sharing.gatesOpen)
            f.a.sync.account.catchUpsDone = SyncCoordinator.catchUps
            #expect(f.a.sharing.gatesOpen)

            // The next launch's catch-up goes through: the copies follow.
            f.a.sync.account.catchUpsDone = SyncCoordinator.catchUps.filter { $0 != SyncCoordinator.CatchUp.sharing }
            try f.a.context.save()
            await f.a.relaunch()
            await f.a.sync.start()
            await f.settleSharing()
            #expect(f.a.sync.account.catchUpsDone?.contains(SyncCoordinator.CatchUp.sharing) == true)
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])
        }

        @Test func emptyInstallIDSkipsThePass() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .transcript)
            f.a.sharing.installID = { "" }
            let passes = f.a.sharing.passCount
            try await f.invite()
            await f.settleSharing()
            #expect(f.a.sharing.passCount == passes)
            #expect(await f.names() == [])
            f.a.sharing.installID = { "A" }
            await f.a.sharing.drain()
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])
        }

        // MARK: The share and its participants

        @Test func aPublicShareIsPausedNotRepaired() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            await f.cloud.setPublicPermission(owner: F.account, zoneName: f.zone, .readOnly)
            f.clock.advance(11 * 60)
            try f.a.store.rename(id: f.r1, title: "Not sent")
            await f.settleSharing()
            #expect(f.a.sharing.ownedZone(personID: f.sam)?.problem == .changedOutside)
            #expect(await f.cloud.share(owner: F.account, zoneName: f.zone)?.publicPermission == .readOnly, "not repaired")
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] != .string("Not sent"))

            // Fixed in the system UI (public permission none, one person invited again): writes go again.
            await f.cloud.setPublicPermission(owner: F.account, zoneName: f.zone, .none)
            await f.cloud.invite(owner: F.account, zoneName: f.zone, participant: F.recipient)
            f.a.sharing.inviteFinished(personID: f.sam, outcome: .saved)
            await f.settleSharing()
            #expect(f.a.sharing.ownedZone(personID: f.sam)?.problem == nil)
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] == .string("Not sent"))
        }

        @Test func moreThanOnePersonPausesAndAReadWriteParticipantIsSetReadOnly() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            await f.cloud.addParticipant(owner: F.account, zoneName: f.zone, account: F.recipient,
                                         .init(acceptance: .accepted, permission: .readWrite))
            f.a.sharing.refreshParticipants(personID: f.sam)
            await f.a.sharing.drain()
            #expect(await f.cloud.share(owner: F.account, zoneName: f.zone)?.participants[F.recipient]?.permission == .readOnly)
            #expect(f.a.sharing.ownedZone(personID: f.sam)?.problem == nil)

            await f.cloud.addParticipant(owner: F.account, zoneName: f.zone, account: "priya-account",
                                         .init(acceptance: .pending, permission: .readOnly))
            f.a.sharing.refreshParticipants(personID: f.sam)
            try f.a.store.rename(id: f.r1, title: "Not sent")
            await f.settleSharing()
            #expect(f.a.sharing.ownedZone(personID: f.sam)?.problem == .changedOutside)
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] != .string("Not sent"))
        }

        @Test func systemStopSharingMarksNotInvited() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try await shareWork(f)
            await f.cloud.stopSharing(owner: F.account, zoneName: f.zone)
            f.a.sharing.inviteFinished(personID: f.sam, outcome: .stoppedSharing)
            #expect(f.a.sharing.ownedZone(personID: f.sam)?.shareExists == false)
            try f.a.store.rename(id: f.r1, title: "Not sent")
            f.clock.advance(11 * 60)   // B reads its participants again too
            await f.settleSharing()
            #expect(await f.cloud.share(owner: F.account, zoneName: f.zone) == nil, "never made again by a pass")
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] != .string("Not sent"))
            #expect(f.b.sharing.ownedZone(personID: f.sam)?.shareExists == false)

            // Inviting again makes a new share, and the copies follow.
            try await f.invite()
            await f.settleSharing()
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] == .string("Not sent"))
        }

        // MARK: Failures

        @Test func quotaPausesTheZoneUntilSyncNow() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .transcript)
            await f.cloud.setShareQuota(bytes: 1)
            try await f.invite()
            await f.a.sharing.drain()
            #expect(f.a.sharing.isQuotaPaused)
            #expect(await f.names() == ["info"], "the copies with a transcript did not fit")
            await f.cloud.setShareQuota(bytes: nil)
            await f.a.sharing.drain()
            #expect(await f.names() == ["info"], "paused for a day")

            // Library sync carries on.
            let r4 = try f.a.record([SyncVoices.karan(40)])
            await f.a.sync.syncNow()
            await f.b.sync.syncNow()
            #expect(f.b.recording(r4) != nil)

            await f.a.sync.syncNow()   // clears the pause
            await f.a.sharing.drain()
            #expect(!f.a.sharing.isQuotaPaused)
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])
        }

        @Test func zoneNotFoundRecreatesOnlyAfterARefresh() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            let firstURL = await f.cloud.share(owner: F.account, zoneName: f.zone)?.url
            await f.cloud.deleteShareZone(owner: F.account, zoneName: f.zone)
            try f.a.store.rename(id: f.r1, title: "After")
            await f.settleSharing()
            // Made again with a new share and nobody in it: nothing is written until the owner invites again.
            let share = await f.cloud.share(owner: F.account, zoneName: f.zone)
            #expect(share != nil)
            #expect(share?.url != firstURL)
            #expect(share?.participants.isEmpty == true)
            #expect(await f.names() == [])

            // When the person was removed on another device meanwhile, the refresh before the recreate says so.
            await f.cloud.deleteShareZone(owner: F.account, zoneName: f.zone)
            try f.a.store.rename(id: f.r1, title: "After again")
            await f.a.sync.syncNow()
            await f.cloud.setShareHook(onceOnMain(.fetchOwned, zone: f.zone) {
                try? f.b.store.deletePerson(id: f.sam)
                await f.b.sync.syncNow()
            })
            // A's cache still says someone is in the share, so its pass fetches the zone and finds it missing.
            try f.a.sharingStore!.updateOwnedZone(SharingScope(accountHash: F.account, environment: nil), zoneName: f.zone) {
                $0.shareExists = true
                $0.participantsData = OwnedShareParticipants(url: nil, others: 1, accepted: 1, changedOutside: false).encoded
                $0.participantsCheckedAt = f.clock.date
            }
            f.a.sharing.participantsDue.remove(f.sam)
            await f.a.sharing.drain()
            await f.cloud.setShareHook(nil)
            await f.settleSharing()
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty)
        }

        @Test func sweepDeletesOnlyWhenTheServerHasNoPerson() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            let transport = try #require(f.a.shareTransport)
            let orphan = ShareZoneName.zoneName(personID: UUID())
            try await transport.ensureZone(orphan)
            _ = try await transport.ensureZoneShare(orphan)
            let scope = SharingScope(accountHash: F.account, environment: nil)

            // Young: kept (the sweep ran, so it waits a day).
            await f.settleSharing()
            #expect(Set(await f.cloud.shareZoneNames(owner: F.account)) == [f.zone, orphan])
            #expect(f.a.settings.shareOwnerLastSweep != nil)

            // Old, but the sweep ran less than a day ago.
            f.clock.advance(20 * 3600)
            await f.settleSharing()
            #expect(Set(await f.cloud.shareZoneNames(owner: F.account)) == [f.zone, orphan])

            // A day later: the Library zone missing aborts it.
            f.clock.advance(5 * 3600)
            await f.cloud.failNextShare(.personExists, with: .zoneMissing)
            f.a.settings.shareOwnerLastSweep = nil
            await f.a.sharing.sweepIfDue(scope, people: [f.sam], epoch: f.a.sharing.epoch)
            #expect(Set(await f.cloud.shareZoneNames(owner: F.account)) == [f.zone, orphan])
            #expect(f.a.settings.shareOwnerLastSweep == nil)

            // A person not here but on the server is kept (here: Sam, as if not arrived).
            await f.a.sharing.sweepIfDue(scope, people: [], epoch: f.a.sharing.epoch)
            #expect(Set(await f.cloud.shareZoneNames(owner: F.account)) == [f.zone])
            #expect(f.a.settings.shareOwnerLastSweep != nil)
        }

        @Test func stopSharingWithSyncOffDeletesTheZone() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            try await f.a.sync.disable(removeCloudCopy: false)
            try await f.a.sharing.stopSharing(personID: f.sam)
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty)
            #expect(try f.a.store.people().isEmpty)
            #expect(try f.a.sharingStore?.ownedZones(SharingScope(accountHash: F.account, environment: nil)).isEmpty == true)
        }

        // MARK: Audio

        @Test func audioUploadIsCreateOnlyAndAdopted() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            // Not on Wi-Fi: no upload.
            f.a.conditions.network = .metered
            try await f.invite()
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r3)])
            f.a.conditions.network = .unmetered
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r3), f.xa(f.r3)])
            #expect(await f.a.shareTransport?.uploads == 1)
            let audio = await f.record(f.xa(f.r3))
            #expect(audio?.fields[ShareKey.bytes] == .int(4))
            #expect(audio?.fields[ShareKey.audio] == .asset(Data("RIFF".utf8)))

            // Priya: another device's upload lands between A's write and its upload: adopted, not sent again.
            let priya = try f.a.store.createPerson(label: "Priya", senderName: "Liam")
            try f.a.store.setShare(personID: priya, target: .recording(f.r3), level: .audio)
            let priyaZone = ShareZoneName.zoneName(personID: priya)
            await f.cloud.setShareHook(onceOnMain(.write, zone: priyaZone) {
                await f.cloud.injectShareRecord(owner: F.account, zoneName: priyaZone, name: f.xa(f.r3), type: "SharedAudio",
                                                fields: [ShareKey.audio: .asset(Data("RIFF".utf8)), ShareKey.pv: .int(1),
                                                         ShareKey.contentHash: .string("theirs"),
                                                         ShareKey.writer: .string("0000111122223333")])
            })
            try await f.invite(priya, participant: "priya-account")
            await f.settleSharing()
            await f.cloud.setShareHook(nil)
            #expect(await f.a.shareTransport?.uploads == 1, "adopted")
            let scope = SharingScope(accountHash: F.account, environment: nil)
            let row = try f.a.sharingStore!.ownedCopies(scope, zoneName: priyaZone).first { $0.recordName == f.xa(f.r3) }
            #expect(row?.writer == "0000111122223333")
            #expect(await f.record(f.xa(f.r3), zone: priyaZone)?.fields[ShareKey.contentHash] == .string("theirs"))
        }

        @Test func noOwnerDeviceWithTheAudioUploadsNothing() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            let r = try #require(f.a.recording(f.r3))
            let file = f.a.paths.audioURL(fileName: r.audioFileName)
            let moved = file.appendingPathExtension("away")
            try FileManager.default.moveItem(at: file, to: moved)
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r3)])
            try FileManager.default.moveItem(at: moved, to: file)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r3), f.xa(f.r3)])
        }
    }
}
