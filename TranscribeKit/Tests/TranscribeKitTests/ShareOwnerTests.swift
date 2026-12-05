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
    /// `aEncoder`: A's audio encoder (shared audio), `CopyAudioEncoder` by default.
    static func make(bSharing: Bool = true, aEncoder: any AudioEncoding = CopyAudioEncoder()) async throws -> OwnerFixture {
        let cloud = FakeCloud()
        let clock = TestClock()
        await cloud.setNow { clock.date }
        let a = try FakeDevice("A", cloud: cloud, channel: CaptureChannel.iphone, clock: clock, encoder: aEncoder,
                               sharing: true)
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

/// `CopyAudioEncoder` that first runs `box.work` on the main actor, once (work that lands while audio is encoded).
struct HookedEncoder: AudioEncoding {
    final class Box: @unchecked Sendable {
        @MainActor var work: (@MainActor () -> Void)?
    }
    let box = Box()
    let inner = CopyAudioEncoder()

    func encode(wav: URL, to destination: URL, recordingID: UUID) async throws -> AudioDescriptor {
        await MainActor.run {
            let work = box.work
            box.work = nil
            work?()
        }
        return try await inner.encode(wav: wav, to: destination, recordingID: recordingID)
    }

    func describe(_ file: URL, recordingID: UUID) async throws -> AudioDescriptor {
        try await inner.describe(file, recordingID: recordingID)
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
            // Flushed and pending, not acknowledged (nothing sent yet): still kept.
            await f.a.sync.flushAndEnqueue()
            let name = SyncRecordID(type: .sharePerson, entityID: f.sam).recordName
            #expect(try f.a.sync.detector.stateRow(named: name)?.pending == .delete)
            await f.a.sharing.deleteZonesOfRemovedPeople(scope, epoch: f.a.sharing.epoch)
            #expect(await f.cloud.shareZoneNames(owner: F.account) == [f.zone], "a pending delete keeps the zone")
            await f.settleSharing()
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty)
        }

        @Test func aBreakerHeldPersonDeleteKeepsTheZone() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            var others: [UUID] = []
            for i in 0..<29 { others.append(try f.a.store.createPerson(label: "P\(i)", senderName: "Liam")) }
            try await shareWork(f)
            // 26 of 30 people deleted while sync did not watch (between launches): the full scan holds the deletes.
            await f.a.relaunch()
            try f.a.store.deletePerson(id: f.sam)
            for id in others.prefix(25) { try f.a.store.deletePerson(id: id) }
            await f.a.sync.start()
            #expect(f.a.sync.status == .paused(.massDelete))
            let scope = SharingScope(accountHash: F.account, environment: nil)
            await f.a.sharing.deleteZonesOfRemovedPeople(scope, epoch: f.a.sharing.epoch)
            #expect(await f.cloud.shareZoneNames(owner: F.account) == [f.zone], "held: Restore must still find the zone")
            // Confirmed and acknowledged: the zone goes.
            await f.a.sync.resolveMassDelete(confirm: true)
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

        /// Final review: a removal the owner makes here while another one is held never joins the held set: the
        /// prompt names only the one nobody here caused, Keep Sharing keeps only that one, and the owner's own
        /// removal goes once the owner answered.
        @Test func theOwnersOwnRemovalNeverJoinsTheHeldSet() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try f.a.store.addTag(f.work, toRecordings: [f.r3])
            try await shareWork(f)
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2), f.xr(f.r3)])
            // B, which runs no share owner, untags r2: held after 10 minutes.
            try f.b.store.removeTag(f.work, fromRecording: f.r2)
            await f.settleSharing()
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r2]])
            #expect(f.a.sharing.heldCauses == [f.sam: .notHere], "nobody here made it")

            // The owner untags r1 here: it waits for the answer, apart from the held one.
            try f.a.store.removeTag(f.work, fromRecording: f.r1)
            await f.settleSharing()
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r2]], "the owner's own removal is not blamed on another device")
            #expect(await f.names()?.contains(f.xr(f.r1)) == true, "nothing goes while one is held")
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r2]])

            // Keep Sharing keeps only r2; r1 goes as the owner's.
            f.a.sharing.keepRemovals(personID: f.sam)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r2), f.xr(f.r3)])
            #expect(f.a.sharing.heldRemovals.isEmpty)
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
            // The owner's own removals, held by the brake: the prompt never blames another device (final review).
            #expect(f.a.sharing.heldCauses == [f.sam: .brake])

            f.a.sharing.confirmRemovals(personID: f.sam)
            await f.settleSharing()
            #expect(await f.names()?.count == 4)
            #expect(f.a.sharing.heldRemovals.isEmpty)
            #expect(f.a.sharing.heldCauses.isEmpty)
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

        // MARK: The sharing test (temporary, `sharing-status.md` 2026-12-05)

        /// The sharing test's names: `SharingProbe.zoneName` and `.pointerName` (pinned in `SharingProbeTests`).
        static let probeZone = "Probe-Audio"
        static let probePointer = "probe.pointer"
        static let probePointerFields: [String: ShareValue] = [
            ShareKey.senderName: .string("{\"items\":[{\"added\":true,\"method\":\"uid\",\"root\":\"probe.uid.1\"}],\"v\":1}"),
            ShareKey.contentHash: .string("probe"), ShareKey.writer: .string("probe"), ShareKey.pv: .int(1),
            ShareKey.sv: .int(1),
        ]

        /// The sharing test's `probe.pointer` (a `ShareInfo` in the person's zone) is never taken into either owner
        /// device's cache, rewritten, deleted, counted as contested or held, from a token or from nil; and it makes no
        /// pass write anything.
        @Test func theSharingTestPointerIsNeverTouched() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try await shareWork(f)
            await f.cloud.injectShareRecord(owner: F.account, zoneName: f.zone, name: Self.probePointer,
                                            type: ShareRecordType.info.rawValue, fields: Self.probePointerFields)
            let seq = await f.sequence()
            let writes = await f.writes(f.a) + f.writes(f.b)
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(await f.sequence() == seq, "the pointer made no pass write")
            #expect(await f.writes(f.a) + f.writes(f.b) == writes)

            // The owner's own rename and removal: written and deleted, never the pointer.
            try f.a.store.rename(id: f.r1, title: "Renamed")
            try f.a.store.removeTag(f.work, fromRecordings: [f.r2])
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1), Self.probePointer])
            #expect(await f.record(Self.probePointer)?.fields == Self.probePointerFields)
            #expect(await f.record(Self.probePointer)?.type == ShareRecordType.info.rawValue)

            // B reads the zone again from nil (a complete fetch, the server's truth): still left alone.
            let scope = SharingScope(accountHash: F.account, environment: nil)
            try f.b.sharingStore!.updateOwnedZone(scope, zoneName: f.zone) { $0.token = nil }
            await f.b.relaunch()
            await f.settleSharing()
            #expect(await f.record(Self.probePointer)?.fields == Self.probePointerFields)
            for d in f.devices {
                let cached = try d.sharingStore!.ownedCopies(scope, zoneName: f.zone).map(\.recordName)
                #expect(!cached.contains(Self.probePointer), "\(d.name)")
                #expect(cached.allSatisfy { ShareRecordName($0) != nil }, "\(d.name)")
                #expect(d.sharing.heldRemovals.isEmpty, "\(d.name)")
            }
            #expect(try f.contested(f.a, Self.probePointer) == 0)
            #expect(try f.contested(f.b, Self.probePointer) == 0)

            // Deleted by the test's clean-up: nothing follows on either device.
            await f.cloud.injectShareDelete(owner: F.account, zoneName: f.zone, name: Self.probePointer)
            let afterDelete = await f.sequence()
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1)])
            #expect(await f.sequence() == afterDelete)
        }

        /// The sharing test's own zone is never a share zone: never listed, swept or deleted by Remove iCloud Copy.
        @Test func theSharingTestZoneIsNeverListedSweptOrRemoved() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            let transport = try #require(f.a.shareTransport)
            try await transport.ensureZone(Self.probeZone)
            await f.cloud.injectShareRecord(owner: F.account, zoneName: Self.probeZone, name: "probe.uid.1",
                                            type: ShareRecordType.audio.rawValue, fields: [ShareKey.sv: .int(1)])
            #expect(try await transport.listOwnedShareZones().map(\.zoneName) == [f.zone])

            // The sweep, due, long after, with nobody here: the test zone stays (Sam's stays too: on the server).
            let scope = SharingScope(accountHash: F.account, environment: nil)
            f.clock.advance(25 * 3600)
            f.a.settings.shareOwnerLastSweep = nil
            await f.a.sharing.sweepIfDue(scope, people: [], epoch: f.a.sharing.epoch)
            #expect(Set(await f.cloud.shareZoneNames(owner: F.account)) == [f.zone, Self.probeZone])

            // Remove iCloud Copy deletes every share zone, and leaves the test zone for the test's own clean-up.
            try await f.a.sync.disable(removeCloudCopy: true)
            #expect(await f.cloud.shareZoneNames(owner: F.account) == [Self.probeZone])
            #expect(await f.cloud.shareRecords(owner: F.account, zoneName: Self.probeZone)?["probe.uid.1"] != nil)
        }

        // MARK: Two devices, stale and skewed

        @Test func aStaleDeviceNeverRecreatesARemovedCopy() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try await shareWork(f)
            // B has seen the zone (its cache holds r1's copy). Without this the test raced: B's passes during
            // `shareWork` may read the participants before A's invitation and not look again for an hour, and then
            // B's first fetch of the zone, from nil, reports no deletions, so it could not see A's removal at all.
            f.b.sharing.participantsDue.insert(f.sam)
            await f.b.sharing.drain()
            let scope = SharingScope(accountHash: F.account, environment: nil)
            #expect(try f.b.sharingStore!.ownedCopies(scope, zoneName: f.zone).contains { $0.recordName == f.xr(f.r1) },
                    "B knows r1's copy before it goes stale")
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
            // B's user renames r3, so r3 is in B's local intent and a removal of its copy would go at once.
            try f.b.store.rename(id: f.r3, title: "Renamed on B")
            await f.b.sync.flushAndEnqueue()
            // While B's pass reads the participants, A's user tags r3 and A writes its copy. B's projection lacks r3,
            // so B plans a local, contested removal of A's new copy; the recompute after a second refresh drops it.
            f.b.sharing.participantsDue.insert(f.sam)
            await f.cloud.setShareHook(onceOnMain(.shareStatus, zone: f.zone) {
                try? f.a.store.addTag(f.work, toRecording: f.r3)
                await f.a.sync.syncNow()
                await f.a.sharing.drain()
            })
            await f.b.sharing.drain()
            await f.cloud.setShareHook(nil)
            #expect(await f.names()?.contains(f.xr(f.r3)) == true, "B's local removal was not sent")
            #expect(f.b.sharing.heldRemovals.isEmpty)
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

        /// Final review: the cap counts bounces toward one target, not edits made in turn on two owner devices. Each
        /// time the other device wrote the copy (the injected overwrite) and the owner then edits here, the new target
        /// starts the count again; so after several such turns a level drop made here still goes, and Sam's copy
        /// holds no transcript.
        @Test func editsInTurnOnTwoOwnerDevicesNeverReachTheContestedCap() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            func overwrite(_ n: Int) async {
                await f.cloud.injectShareRecord(owner: F.account, zoneName: f.zone, name: f.xr(f.r1), type: "SharedRecording",
                                                fields: [ShareKey.contentHash: .string("other-\(n)"),
                                                         ShareKey.writer: .string("fedcba9876543210"),
                                                         ShareKey.transcript: .asset(Data("theirs".utf8))])
            }
            for n in 1...3 {
                await overwrite(n)
                try f.a.store.rename(id: f.r1, title: "Edit \(n)")
                await f.a.sharing.drain()
                let copy = await f.record(f.xr(f.r1))
                #expect(copy?.fields[ShareKey.writer] != .string("fedcba9876543210"), "edit \(n) went")
                #expect(copy?.fields[ShareKey.title] == .string("Edit \(n)"))
                #expect(try f.contested(f.a, f.xr(f.r1)) == 1, "a new target starts the count again")
            }
            await overwrite(4)
            try f.a.sharing.setShare(personID: f.sam, target: .tag(f.work), level: .summary)
            await f.a.sharing.drain()
            let copy = await f.record(f.xr(f.r1))
            #expect(copy?.fields[ShareKey.level] == .string("summary"))
            #expect(copy?.fields[ShareKey.transcript] == nil, "the level drop went")
            #expect(copy?.fields[ShareKey.speakers] == nil)

            // A bounce toward one target still reaches the cap.
            for n in 5...6 {
                await overwrite(n)
                await f.a.sharing.drain()
            }
            await overwrite(7)
            await f.a.sharing.drain()
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.contentHash] == .string("other-7"), "left alone")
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

        // MARK: Participants after the system UI (first real use, 2026-12-05)

        final class Count: Sendable {
            let value = Mutex(0)
            var now: Int { value.withLock { $0 } }
        }

        /// Counts the share-status reads of the zone that reach the cloud (with `bSharing: false`, A's only).
        func countStatusReads(_ f: OwnerFixture) async -> Count {
            let reads = Count()
            let zone = f.zone
            await f.cloud.setShareHook { op, name in
                if op == .shareStatus, name == zone { reads.value.withLock { $0 += 1 } }
            }
            return reads
        }

        /// The system UI added the person but reported no save (the iPhone) or an error (the Mac): the next pass reads
        /// the participants and writes the copies, with no clock moved (before: only after 10 minutes).
        @Test(arguments: [InviteOutcome.cancelled, .failed])
        func aPersonAddedInTheSystemUIGetsCopiesWhateverItReported(_ outcome: InviteOutcome) async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .transcript)
            await f.settleSharing()
            _ = try await f.a.sharing.prepareInvite(personID: f.sam)
            await f.cloud.invite(owner: F.account, zoneName: f.zone, participant: F.recipient)
            f.a.sharing.inviteFinished(personID: f.sam, outcome: outcome)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])
            #expect(f.a.sharing.personStatus(personID: f.sam) == .invited)
        }

        /// A person added a little after the UI closed gets the copies within the short interval, and their
        /// acceptance shows as quickly; the interval is short only within an hour of the invitation.
        @Test func aPersonAddedAfterTheUIClosedGetsCopiesWithinTheShortInterval() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .transcript)
            await f.settleSharing()
            _ = try await f.a.sharing.prepareInvite(personID: f.sam)
            f.a.sharing.inviteFinished(personID: f.sam, outcome: .cancelled)
            await f.settleSharing()
            #expect(await f.names() == [], "nobody on the share yet")

            await f.cloud.invite(owner: F.account, zoneName: f.zone, participant: F.recipient)
            f.clock.advance(ShareOwnerCoordinator.participantsIntervalWhileWaiting / 2)
            await f.settleSharing()
            #expect(await f.names() == [], "not read again before the short interval")
            f.clock.advance(ShareOwnerCoordinator.participantsIntervalWhileWaiting / 2 + 1)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])
            #expect(f.a.sharing.personStatus(personID: f.sam) == .invited)

            await f.cloud.acceptShare(participant: F.recipient, owner: F.account, zoneName: f.zone)
            f.clock.advance(ShareOwnerCoordinator.participantsIntervalWhileWaiting + 1)
            await f.settleSharing()
            #expect(f.a.sharing.personStatus(personID: f.sam) == .accepted, "Invited turns Accepted within the interval")
        }

        @Test func theShortIntervalEndsAnHourAfterTheInvitation() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .transcript)
            await f.settleSharing()
            _ = try await f.a.sharing.prepareInvite(personID: f.sam)
            f.a.sharing.inviteFinished(personID: f.sam, outcome: .cancelled)
            await f.settleSharing()
            f.clock.advance(ShareOwnerCoordinator.inviteWatchWindow + 1)
            await f.settleSharing()   // read again (over 10 minutes old)
            let reads = await countStatusReads(f)
            await f.cloud.invite(owner: F.account, zoneName: f.zone, participant: F.recipient)
            f.clock.advance(ShareOwnerCoordinator.participantsIntervalWhileWaiting + 1)
            await f.settleSharing()
            #expect(reads.now == 0)
            #expect(await f.names() == [], "an hour after the invitation, back to every 10 minutes")
            f.clock.advance(ShareOwnerCoordinator.participantsInterval)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])
        }

        /// A person whose share has an accepted participant is read no more often than before: not after the short
        /// interval, not when the engine says the zone changed (this device's own writes change it), and again after
        /// 10 minutes.
        @Test func anAcceptedShareIsNotReadMoreOftenThanBefore() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            #expect(f.a.sharing.personStatus(personID: f.sam) == .accepted)
            let reads = await countStatusReads(f)
            f.clock.advance(ShareOwnerCoordinator.participantsIntervalWhileWaiting + 1)
            await f.a.sync.handle(.shareZonesChanged([f.zone]))
            try f.a.store.rename(id: f.r1, title: "Renamed")
            await f.settleSharing()
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] == .string("Renamed"))
            #expect(reads.now == 0)
            f.clock.advance(ShareOwnerCoordinator.participantsInterval)
            await f.settleSharing()
            #expect(reads.now == 1)
        }

        /// The engine saw the person's zone change (a participant added): the participants are read at the next pass
        /// with no clock moved. Other zones' names are ignored.
        @Test func aShareZoneChangeReadsTheParticipantsAtTheNextPass() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .transcript)
            await f.settleSharing()
            _ = try await f.a.sharing.prepareInvite(personID: f.sam)
            f.a.sharing.inviteFinished(personID: f.sam, outcome: .cancelled)
            await f.settleSharing()
            await f.cloud.invite(owner: F.account, zoneName: f.zone, participant: F.recipient)
            await f.settleSharing()
            #expect(await f.names() == [])
            await f.a.sync.handle(.shareZonesChanged(["Library", "Share-not-a-uuid", f.zone]))
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])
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

            // Library sync carries on (an ordinary round, not Sync Now), and the pause stays.
            let r4 = try f.a.record([SyncVoices.karan(40)])
            await f.a.sync.sync(fullScan: false)
            await f.b.sync.sync(fullScan: false)
            #expect(f.b.recording(r4) != nil)
            await f.a.sharing.drain()
            #expect(f.a.sharing.isQuotaPaused)
            #expect(await f.names() == ["info"])

            await f.a.sync.syncNow()   // clears the pause
            await f.a.sharing.drain()
            #expect(!f.a.sharing.isQuotaPaused)
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])

            // Paused again; a day later the pause has run out and a write that goes through clears it.
            await f.cloud.setShareQuota(bytes: 1)
            try f.a.store.rename(id: f.r1, title: "Later")
            await f.a.sharing.drain()
            let scope = SharingScope(accountHash: F.account, environment: nil)
            #expect(try f.a.sharingStore!.ownedZone(scope, zoneName: f.zone)?.quotaBlockedUntil != nil)
            await f.cloud.setShareQuota(bytes: nil)
            f.clock.advance(AudioPolicy.quotaRetry + 60)
            await f.a.sharing.drain()
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] == .string("Later"))
            #expect(try f.a.sharingStore!.ownedZone(scope, zoneName: f.zone)?.quotaBlockedUntil == nil)
        }

        @Test func zoneNotFoundRecreatesOnlyForAPersonOnTheServer() async throws {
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

            // When the person was removed on another device meanwhile, `personExists` (after the refresh) says so.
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

        @Test func zoneNotFoundOnAWriteRecreatesWithNobodyInIt() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            let firstURL = await f.cloud.share(owner: F.account, zoneName: f.zone)?.url
            // The zone goes after A's fetch of it and before A's write: the write meets the missing zone, and the zone
            // is made again there and then, before any second fetch of it (not one pass later through the fetch).
            let zone = f.zone, cloud = f.cloud, account = F.account
            let fetched = Mutex(0)
            let fetchedAtRecreate = Mutex<Int?>(nil)
            await f.cloud.setShareHook { op, name in
                guard name == zone else { return }
                switch op {
                case .fetchOwned:
                    let n = fetched.withLock { count in
                        count += 1
                        return count
                    }
                    if n == 1 { await cloud.deleteShareZone(owner: account, zoneName: zone) }
                case .ensureShare:
                    let n = fetched.withLock { $0 }
                    fetchedAtRecreate.withLock { if $0 == nil { $0 = n } }
                default:
                    break
                }
            }
            try f.a.store.rename(id: f.r1, title: "After")
            await f.a.sharing.drain()
            await f.cloud.setShareHook(nil)
            #expect(fetchedAtRecreate.withLock { $0 } == 1, "made again by the write's own handling")
            let share = await f.cloud.share(owner: F.account, zoneName: f.zone)
            #expect(share != nil, "made again")
            #expect(share?.url != firstURL)
            #expect(share?.participants.isEmpty == true)
            #expect(await f.names() == [], "nothing written for nobody")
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
            let checks = Mutex(0)
            await f.cloud.setShareHook { op, _ in if op == .personExists { checks.withLock { $0 += 1 } } }

            // Young (under 24 hours), with the sweep due: kept, and the server is not even asked about it.
            f.a.settings.shareOwnerLastSweep = nil
            await f.a.sharing.sweepIfDue(scope, people: [f.sam], epoch: f.a.sharing.epoch)
            #expect(Set(await f.cloud.shareZoneNames(owner: F.account)) == [f.zone, orphan])
            #expect(checks.withLock { $0 } == 0)
            #expect(f.a.settings.shareOwnerLastSweep != nil)

            // Old, but the sweep ran an hour ago: it waits.
            f.clock.advance(25 * 3600)
            f.a.settings.shareOwnerLastSweep = f.clock.date.addingTimeInterval(-3600)
            await f.settleSharing()
            #expect(Set(await f.cloud.shareZoneNames(owner: F.account)) == [f.zone, orphan])
            #expect(checks.withLock { $0 } == 0)
            await f.cloud.setShareHook(nil)

            // Due: the Library zone missing aborts it.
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

        @Test func aFailedZoneDeleteWithSyncOffKeepsThePerson() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            try await f.a.sync.disable(removeCloudCopy: false)
            await f.cloud.failNextShare(.deleteZone, with: .networkUnavailable)
            await #expect(throws: ShareTransportError.networkUnavailable) {
                try await f.a.sharing.stopSharing(personID: f.sam)
            }
            #expect(try f.a.store.people().map(\.id) == [f.sam], "nothing changed, so Stop Sharing can be tried again")
            #expect(try f.a.store.shareRules().count == 1)
            #expect(await f.cloud.shareZoneNames(owner: F.account) == [f.zone])
            try await f.a.sharing.stopSharing(personID: f.sam)
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty)
            #expect(try f.a.store.people().isEmpty)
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

        @Test func aLevelDropDuringTheEncodeUploadsNothing() async throws {
            let encoder = HookedEncoder()
            let f = try await F.make(bSharing: false, aEncoder: encoder)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            // While r3's audio is encoded for Sam, the owner drops Sam to the transcript level.
            encoder.box.work = { try? f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .transcript) }
            try await f.invite()
            await f.settleSharing()
            #expect(await f.a.shareTransport?.uploads == 0, "read again after the encode")
            #expect(await f.names() == ["info", f.xr(f.r3)])
            #expect(await f.record(f.xr(f.r3))?.fields[ShareKey.level] == .string("transcript"))
        }

        /// Final review: an `xa.` removal nobody here caused, whose recording the person still gets at a lower level,
        /// goes at once and is never held: deleting it removes neither a copy nor the person's own summary, and the
        /// copy's level already says the audio went. This is what a level drop made on another owner device while this
        /// one uploaded the audio leaves (that device's pass found no audio to delete), and what an untag leaves when
        /// another rule still shares the recording below the audio level. B runs no share owner here, so the drop is
        /// nobody's local intent on A.
        @Test func anAudioOnlyRemovalNobodyHereCausedGoesAtOnce() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r3), f.xa(f.r3)])

            try f.b.store.setShare(personID: f.sam, target: .recording(f.r3), level: .transcript)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r3)], "the audio went at once")
            #expect(await f.record(f.xr(f.r3))?.fields[ShareKey.level] == .string("transcript"))
            #expect(f.a.sharing.heldRemovals.isEmpty)

            // A whole copy nobody here caused still waits and is held (B removes the share).
            try f.b.store.setShare(personID: f.sam, target: .recording(f.r3), level: nil)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r3)], "waits 10 minutes")
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r3]])
        }

        /// Final review: R shared with Sam at the audio level through 💼 Work and on its own at the transcript level;
        /// another device untags Work. Only R's audio is due, and it goes: no "Stop sharing R" prompt for a change that
        /// only takes the audio away.
        @Test func anUntagThatOnlyTakesTheAudioIsNeverHeld() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r1), level: .transcript)
            try await shareWork(f, level: .audio)
            #expect(await f.names()?.contains(f.xa(f.r1)) == true)
            try f.b.store.removeTag(f.work, fromRecording: f.r1)
            await f.settleSharing()
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(await f.names()?.contains(f.xa(f.r1)) == false, "the audio went")
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.level] == .string("transcript"))
            #expect(f.a.sharing.heldRemovals.isEmpty)
        }

        // MARK: Local intent

        @Test func aFailedRemovalWriteStaysLocal() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            // The user untags r1; the delete request fails (offline). The retry still treats it as the user's own.
            try f.a.store.removeTag(f.work, fromRecording: f.r1)
            await f.a.sync.flushAndEnqueue()
            await f.cloud.failNextShare(.write, with: .networkUnavailable)
            let taken = await f.cloud.shareFailuresTaken
            await f.a.sharing.drain()
            #expect(await f.cloud.shareFailuresTaken == taken + 1)
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])
            await f.a.sharing.drain()   // no clock moved
            #expect(await f.names() == ["info", f.xr(f.r2)], "went at once")
            #expect(f.a.sharing.heldRemovals.isEmpty)

            // The same when only that record fails inside a request that went through.
            try f.a.store.removeTag(f.work, fromRecording: f.r2)
            await f.a.sync.flushAndEnqueue()
            await f.cloud.failNextShareRecord(f.xr(f.r2), with: .retryable(retryAfter: nil))
            await f.a.sharing.drain()
            #expect(await f.names() == ["info", f.xr(f.r2)])
            await f.a.sharing.drain()
            #expect(await f.names() == ["info"])
            #expect(f.a.sharing.heldRemovals.isEmpty)
        }

        @Test func aRemoteTagDeleteIsNotLocalIntent() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            // An older build (one that never rewrites recordings' tags) deletes Work. A applies the delete: the rules go
            // and A rewrites r1's and r2's tags itself. Those saves are not A's user's: the removals wait, then are held.
            await f.cloud.injectDelete(account: F.account, SyncRecordID(type: .folder, entityID: f.work))
            await f.settleSharing()
            #expect(try f.a.store.shareRules().isEmpty)
            #expect(f.a.recording(f.r1)?.tagIDSet.isEmpty == true)
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)], "waits 10 minutes")
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)], "held, not removed")
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r1, f.r2]])
        }

        /// A summary `device` would write now for the recording (its current inputs), ready.
        func summary(on device: FakeDevice, _ id: UUID) throws -> (RecordingSummary, hash: String) {
            let r = try #require(device.recording(id))
            let hash = SummaryInputs.make(r).hash
            let by = RecordingSummary.Provenance(device: try #require(device.store.deviceRecordID),
                                                 channel: device.channel, provider: "apple", model: "apple.core3",
                                                 inputs: hash, promptVersion: 1, madeAt: device.clock.date, how: .auto)
            return (.ready(title: "Plan", overview: "They went through the plan.", keyPoints: ["It works"],
                           method: .structured, by: by), hash)
        }

        @Test func aSummaryWriteIsNotLocalIntent() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            // An older build on B untags r1. Before A's next pass, A's summary job writes r1's summary: an automatic
            // write, not A's user's, so the removal it meets waits and is then held.
            try f.b.store.removeTag(f.work, fromRecording: f.r1)
            await f.b.sync.syncNow()
            let (made, hash) = try summary(on: f.a, f.r1)
            #expect(try f.a.store.writeSummary(made, recordingID: f.r1, expected: f.a.recording(f.r1)?.summaryData,
                                               inputsHash: hash))
            await f.a.sync.flushAndEnqueue()
            #expect(!f.a.sharing.intentRecordings.contains(f.r1))
            await f.settleSharing()
            #expect(f.a.recording(f.r1)?.tagIDSet.isEmpty == true)
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)], "waits 10 minutes")
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)], "held, not removed")
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r1]])

            // The change detector files each save: the user's rename as local; a summary, and a declined retry noted
            // here, as not (flushed directly, so no other flush can run in between).
            let rec3 = SyncRecordID(type: .recording, entityID: f.r3)
            try f.a.store.rename(id: f.r3, title: "Mine")
            try f.a.sync.detector.flush()
            #expect(f.a.sync.detector.lastFlushLocal.ids.contains(rec3))
            let (other, otherHash) = try summary(on: f.a, f.r3)
            #expect(try f.a.store.writeSummary(other, recordingID: f.r3, expected: f.a.recording(f.r3)?.summaryData,
                                               inputsHash: otherHash))
            try f.a.sync.detector.flush()
            #expect(!f.a.sync.detector.lastFlushLocal.ids.contains(rec3), "a summary")
            try f.a.store.markDeclinedHere(recordingID: f.r3, inputsHash: "declined-here")
            try f.a.sync.detector.flush()
            #expect(!f.a.sync.detector.lastFlushLocal.ids.contains(rec3), "a declined retry")
        }

        @Test func aRecordThatAlwaysFailsKeepsNoOtherIntent() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            // Every write of r2's copy fails for good. The user renames r1 (it goes through) and r2 (it never does).
            for _ in 0..<200 { await f.cloud.failNextShareRecord(f.xr(f.r2), with: .permissionFailure) }
            try f.a.store.rename(id: f.r1, title: "Mine")
            try f.a.store.rename(id: f.r2, title: "Never sent")
            await f.settleSharing()
            f.clock.advance(60)
            await f.settleSharing()
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] == .string("Mine"))
            #expect(await f.record(f.xr(f.r2))?.fields[ShareKey.title] != .string("Never sent"))
            #expect(f.a.sharing.intentRecordings.isEmpty, "only a failed local removal is carried")
            // Later an older build on B untags r1: A's user did not cause it, so it waits and is then held.
            try f.b.store.removeTag(f.work, fromRecording: f.r1)
            await f.settleSharing()
            #expect(await f.names()?.contains(f.xr(f.r1)) == true, "waits 10 minutes")
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(await f.names()?.contains(f.xr(f.r1)) == true, "held, not removed")
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r1]])
        }

        @Test func aZoneNotWorkedOnKeepsOnlyItsPendingLocalRemovals() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            // The user untags r1 and renames r3 (not shared); the pass cannot fetch Sam's zone.
            try f.a.store.removeTag(f.work, fromRecording: f.r1)
            try f.a.store.rename(id: f.r3, title: "Mine")
            await f.a.sync.flushAndEnqueue()
            await f.cloud.failNextShare(.fetchOwned, with: .permissionFailure)
            await f.a.sharing.drain()
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)])
            #expect(f.a.sharing.intentRecordings == [f.r1], "only the removal still pending there is carried")
            await f.a.sharing.drain()   // no clock moved
            #expect(await f.names() == ["info", f.xr(f.r2)], "went at once")
            #expect(f.a.sharing.heldRemovals.isEmpty)
            #expect(f.a.sharing.intentRecordings.isEmpty)
        }

        @Test func reSharingAfterTheUsersOwnRemovalIsNeverCapped() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            for round in 1...3 {
                try f.a.store.removeTag(f.work, fromRecording: f.r1)
                await f.settleSharing()
                #expect(await f.names() == ["info", f.xr(f.r2)], "unshared, round \(round)")
                try f.a.store.addTag(f.work, toRecording: f.r1)
                await f.settleSharing()
                #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2)], "shared again, round \(round)")
            }
            #expect(try f.contested(f.a, f.xr(f.r1)) == 0)
        }

        @Test func theBrakeBoundaries() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            let owner = f.a.sharing
            func due(_ n: Int) -> [ShareRemoval] {
                (0..<n).map { _ in ShareRemoval(name: .recording(UUID()), local: true, contested: false) }
            }
            func send(_ n: Int, of live: Int) -> (sent: Int, held: Int) {
                let person = UUID()
                let sent = owner.removalsToSend(due(n), personID: person, zone: ShareZoneName.zoneName(personID: person),
                                                liveCopies: live)
                return (sent.count, owner.held[person]?.count ?? 0)
            }
            #expect(send(25, of: 30) == (25, 0), "not over 25")
            #expect(send(26, of: 60) == (26, 0), "under half")
            #expect(send(26, of: 52) == (26, 0), "exactly half")
            #expect(send(26, of: 50) == (0, 26), "over 25 and over half: held")
        }

        /// The held prompt's words follow why the removals are held (final review): the brake on the owner's own,
        /// nobody here, or both in one pass; the cause follows what is still held.
        @Test func theHeldCauseSaysWhoMadeTheRemovals() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            let owner = f.a.sharing
            let person = UUID()
            let zone = ShareZoneName.zoneName(personID: person)
            let remote = ShareRemoval(name: .recording(UUID()), local: false, contested: true)
            let mine = (0..<26).map { _ in ShareRemoval(name: .recording(UUID()), local: true, contested: false) }
            // The remote removal waits 10 minutes first.
            #expect(owner.removalsToSend([remote], personID: person, zone: zone, liveCopies: 50).isEmpty)
            #expect(owner.heldCauses[person] == nil)
            f.clock.advance(11 * 60)
            // Then it is held with 26 of the owner's own over half the copies: both.
            #expect(owner.removalsToSend([remote] + mine, personID: person, zone: zone, liveCopies: 50).isEmpty)
            #expect(owner.heldCauses[person] == .both)
            #expect(owner.heldRemovals[person]?.count == 27)
            // The remote one is no longer due (re-tagged elsewhere): what is left is the brake's.
            _ = owner.removalsToSend(mine, personID: person, zone: zone, liveCopies: 50)
            #expect(owner.heldCauses[person] == .brake)
            owner.keepRemovals(personID: person)
            #expect(owner.heldCauses[person] == nil)

            // Brake alone, on a fresh person.
            let other = UUID()
            _ = owner.removalsToSend(mine, personID: other, zone: ShareZoneName.zoneName(personID: other), liveCopies: 50)
            #expect(owner.heldCauses[other] == .brake)
        }

        // MARK: Passes and triggers

        @Test func aTriggerDuringThePassRefreshAsksForARerun() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            let before = f.a.sharing.passCount
            // The owner asks for the participants while the pass's own refresh is in flight.
            await f.a.transport.setFetchHook { f.a.sharing.refreshParticipants(personID: f.sam) }
            await f.a.sharing.drain()
            #expect(f.a.sharing.passCount == before + 2, "the pass, then the one asked for")
            #expect(!f.a.sharing.participantsDue.contains(f.sam))
        }

        @Test func aPumpAfterStopStartsAPassOfTheNewEpoch() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            let before = f.a.sharing.passCount
            f.a.sharing.pump()   // a pass starts
            f.a.sharing.stop()   // sync stops and starts again before that pass has ended
            f.a.sharing.pump()   // a trigger while the old pass unwinds
            while let task = f.a.sharing.passTask { await task.value }
            #expect(f.a.sharing.passCount == before + 1, "a pass of the new epoch ran")
        }

        @Test func plansAreMadeAgainAfterTheSecondRefresh() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            // Sam has Work (r1, r2); Tom has r1. Both invited and written.
            let tom = try f.a.store.createPerson(label: "Tom", senderName: "Liam")
            let tomZone = ShareZoneName.zoneName(personID: tom)
            try f.a.store.setShare(personID: tom, target: .recording(f.r1), level: .transcript)
            try await shareWork(f)
            try await f.invite(tom, participant: "tom-account")
            await f.settleSharing()
            #expect(await f.names(tomZone) == ["info", f.xr(f.r1)])
            // Another writer changed Tom's r1 copy: A's next pass has a contested item and refreshes a second time.
            await f.cloud.injectShareRecord(owner: F.account, zoneName: tomZone, name: f.xr(f.r1), type: "SharedRecording",
                                            fields: [ShareKey.contentHash: .string("other"),
                                                     ShareKey.writer: .string("fedcba9876543210")])
            // A's user renames r2 (Sam's first plan rewrites its copy); B deletes r2 before A's second refresh.
            try f.a.store.rename(id: f.r2, title: "Renamed on A")
            await f.cloud.setShareHook(onceOnMain(.fetchOwned, zone: f.zone) {
                try? f.b.store.delete(id: f.r2)
                await f.b.sync.syncNow()
            })
            let transport = try #require(f.a.shareTransport)
            let written = await transport.recordsWritten
            await f.a.sharing.drain()
            await f.cloud.setShareHook(nil)
            #expect(f.a.recording(f.r2) == nil, "the second refresh brought the delete")
            // B runs no share owner, so only A writes or removes: one record written (Tom's contested r1), never
            // Sam's stale r2.
            #expect(await transport.recordsWritten == written + 1, "Sam's stale plan was not sent")
            #expect(await f.record(f.xr(f.r2))?.fields[ShareKey.title] != .string("Renamed on A"))
        }

        // MARK: Requests and failures

        @Test func requestsAreSplitAndHalvedOnTooLarge() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            let transport = try #require(f.a.shareTransport)
            f.a.sharing.requestLimit = 2
            try f.a.store.addTag(f.work, toRecording: f.r3)
            try await shareWork(f)
            #expect(await f.names() == ["info", f.xr(f.r1), f.xr(f.r2), f.xr(f.r3)])
            #expect(await transport.writeRequests == 2, "four records, two per request")

            // A request too large is halved to half the records it held (three here, under the limit of four, so one
            // at a time, not pairs) and every record still arrives.
            f.a.sharing.requestLimit = 4
            for (n, r) in [f.r1, f.r2, f.r3].enumerated() { try f.a.store.rename(id: r, title: "T\(n)") }
            await f.cloud.failNextShare(.write, with: .tooLarge)
            await f.settleSharing()
            #expect(await transport.writeRequests == 2 + 1 + 3, "the failed three, then one at a time")
            for (n, r) in [f.r1, f.r2, f.r3].enumerated() {
                #expect(await f.record(f.xr(r))?.fields[ShareKey.title] == .string("T\(n)"))
            }
        }

        @Test func aRecordTooLargeAloneIsLeftOutUntilItChanges() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            let transport = try #require(f.a.shareTransport)
            try await shareWork(f)
            await f.cloud.setShareRecordTooLarge(f.xr(f.r1), true)
            try f.a.store.rename(id: f.r1, title: "Big")
            let before = await transport.writeRequests
            await f.settleSharing()
            #expect(await transport.writeRequests == before + 1)
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] != .string("Big"))
            // More passes: not sent again while its content is the same.
            f.clock.advance(11 * 60)
            await f.settleSharing()
            await f.a.sharing.drain()
            #expect(await transport.writeRequests == before + 1)
            // Changed: tried again.
            await f.cloud.setShareRecordTooLarge(f.xr(f.r1), false)
            try f.a.store.rename(id: f.r1, title: "Fits")
            await f.settleSharing()
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] == .string("Fits"))
        }

        @Test func aRecordARequestReportsTooLargeIsLeftOutUntilItChanges() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            let transport = try #require(f.a.shareTransport)
            try await shareWork(f)
            // The request goes through, but reports r1's copy too large by itself (CloudKit's per-record limitExceeded).
            await f.cloud.failNextShareRecord(f.xr(f.r1), with: .tooLarge)
            try f.a.store.rename(id: f.r1, title: "Big")
            let before = await transport.writeRequests
            await f.settleSharing()
            #expect(await transport.writeRequests == before + 1)
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] != .string("Big"))
            // More passes: not sent again while its content is the same.
            f.clock.advance(11 * 60)
            await f.settleSharing()
            await f.a.sharing.drain()
            #expect(await transport.writeRequests == before + 1)
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] != .string("Big"))
            // Changed: tried again.
            try f.a.store.rename(id: f.r1, title: "Fits")
            await f.settleSharing()
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] == .string("Fits"))
        }

        @Test func retryDelaysBackOff() {
            let delays: [Duration] = [.seconds(3), .seconds(15), .seconds(60), .seconds(300)]
            let seen = (0..<6).map { ShareOwnerCoordinator.retryDelay(attempt: $0, delays: delays) }
            #expect(seen == [.seconds(3), .seconds(15), .seconds(60), .seconds(300), .seconds(300), .seconds(300)])
            #expect(ShareOwnerCoordinator.retryDelay(attempt: 0, delays: []) == nil)
        }

        @Test func aRetryableWriteFailureRunsAPassAgain() async throws {
            let f = try await F.make(bSharing: false)
            defer { f.cleanup() }
            try await shareWork(f)
            f.a.sharing.retryDelays = [.milliseconds(30)]
            await f.cloud.failNextShare(.write, with: .retryable(retryAfter: nil))
            try f.a.store.rename(id: f.r1, title: "Retried")
            f.a.sharing.pump()
            while let task = f.a.sharing.passTask { await task.value }
            #expect(f.a.sharing.retryAttempt == 1)
            #expect(f.a.sharing.retryTask != nil, "a pass is due")
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] != .string("Retried"))
            // Nothing else runs a pass: the retry does (it ends once it has started the pass).
            let retry = try #require(f.a.sharing.retryTask)
            await retry.value
            while let task = f.a.sharing.passTask { await task.value }
            #expect(await f.record(f.xr(f.r1))?.fields[ShareKey.title] == .string("Retried"))
            #expect(f.a.sharing.retryAttempt == 0, "a write that went through resets the backoff")
        }
    }
}
