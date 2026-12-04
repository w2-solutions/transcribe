import CryptoKit
import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The fake cloud's sharing side and `FakeShareTransport` behave as `sharing.md` "Testing" says (`.changedKeys`
/// semantics, change feeds with tombstones and `cloudkit.zoneshare`, shared-database feeds, accepting, probes, audio),
/// so the owner and recipient coordinator tests (M20, M21) can rely on them.
@Suite("Fake share transport")
struct FakeShareTransportTests {
    static let owner = "owner-account", sam = "sam-account", priya = "priya-account"
    static let person = UUID(uuidString: "A0000000-0000-4000-8000-00000000000A")!
    static let recording = UUID(uuidString: "B0000000-0000-4000-8000-00000000000B")!
    static let asked = AudioTransferOptions(userInitiated: true, allowsMetered: true, expectedBytes: 0)

    let zone = ShareZoneName.zoneName(personID: Self.person)
    let cloud = FakeCloud()
    let ownerDevice: FakeShareTransport
    let samDevice: FakeShareTransport
    let samSecondDevice: FakeShareTransport
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fake-share-\(UUID().uuidString)", isDirectory: true)

    init() throws {
        ownerDevice = FakeShareTransport(cloud: cloud, account: Self.owner, installID: "owner-A")
        samDevice = FakeShareTransport(cloud: cloud, account: Self.sam, installID: "sam-A")
        samSecondDevice = FakeShareTransport(cloud: cloud, account: Self.sam, installID: "sam-B")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    var samZone: SharedZoneID { SharedZoneID(zoneName: zone, ownerName: Self.owner) }

    /// A `SharedRecording` at `level`, with a transcript from the transcript level up.
    static func copy(_ level: ShareLevel, writer: String = "w-owner-A", title: String = "Budget") -> ShareCopyRecord {
        var content: [String: ShareValue] = [
            ShareKey.level: .string(level.rawValue), ShareKey.title: .string(title), ShareKey.createdAt: .int(1_700_000_000_000),
            ShareKey.duration: .double(61.5), ShareKey.summary: .bytes(Data("{}".utf8)),
        ]
        if level.includesTranscript {
            content[ShareKey.speakers] = .string("[]")
            content[ShareKey.transcript] = .asset(Data("transcript".utf8))
        }
        return ShareCopyRecord.make(.recording(recording), content: content, writer: writer)
    }

    /// A zone with a share that Sam accepted.
    func sharedWithSam() async throws {
        try await ownerDevice.ensureZone(zone)
        _ = try await ownerDevice.ensureZoneShare(zone)
        await cloud.invite(owner: Self.owner, zoneName: zone, participant: Self.sam)
        await cloud.acceptShare(participant: Self.sam, owner: Self.owner, zoneName: zone)
    }

    func ownedChanges(since token: ShareChangeToken? = nil) async throws -> OwnedZoneChanges {
        guard case .changes(let c) = try await ownerDevice.fetchOwned(zone, since: token) else {
            Issue.record("zone missing"); throw ShareTransportError.zoneMissing
        }
        return c
    }

    func page(_ device: FakeShareTransport, since token: ShareChangeToken? = nil) async throws -> SharedZonePage {
        guard case .page(let p) = try await device.fetchSharedZone(samZone, since: token) else {
            Issue.record("no page"); throw ShareTransportError.zoneMissing
        }
        return p
    }

    func databaseChanges(_ device: FakeShareTransport, since token: ShareChangeToken? = nil) async throws -> SharedDatabaseChanges {
        guard case .changes(let c) = try await device.fetchSharedDatabase(since: token) else {
            Issue.record("token expired"); throw ShareTransportError.other(code: 0)
        }
        return c
    }

    // MARK: Owner

    @Test func changedKeysKeepWhatASaveLeavesOutAndClearNulls() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try await sharedWithSam()
        let results = try await ownerDevice.write(zone, saves: [Self.copy(.transcript)], deletes: [])
        #expect(results == [.recording(Self.recording): .saved])
        let name = ShareRecordName.recording(Self.recording).name
        // Another device's save that sends only the title keeps every other key; a null clears its key.
        await cloud.injectShareRecord(owner: Self.owner, zoneName: zone, name: name, type: "SharedRecording",
                                      fields: [ShareKey.title: .string("Renamed"), ShareKey.language: .null])
        let stored = try #require(await cloud.shareRecords(owner: Self.owner, zoneName: zone)?[name])
        #expect(stored.fields[ShareKey.title] == .string("Renamed"))
        #expect(stored.fields[ShareKey.transcript] == .asset(Data("transcript".utf8)))
        #expect(stored.fields[ShareKey.speakers] == .string("[]"))
        #expect(stored.fields[ShareKey.language] == nil)
        // A level drop through the transport sets every key, nulls included: no transcript or speakers stay behind.
        _ = try await ownerDevice.write(zone, saves: [Self.copy(.summary)], deletes: [])
        let dropped = try #require(await cloud.shareRecords(owner: Self.owner, zoneName: zone)?[name])
        #expect(dropped.fields[ShareKey.transcript] == nil)
        #expect(dropped.fields[ShareKey.speakers] == nil)
        #expect(dropped.fields[ShareKey.level] == .string("summary"))
        #expect(dropped.fields[ShareKey.title] == .string("Budget"))
        #expect(await ownerDevice.recordsWritten == 2)
    }

    @Test func theOwnersFeedHasTheZoneShareTombstonesAndOnlyMetadataKeys() async throws {
        try await sharedWithSam()
        let info = ShareCopyRecord.make(.info, content: [ShareKey.senderName: .string("Liam")], writer: "w-owner-A")
        _ = try await ownerDevice.write(zone, saves: [info, Self.copy(.transcript)], deletes: [])
        let first = try await ownedChanges()
        #expect(first.complete)
        #expect(first.deletions.isEmpty)
        let names = Set(first.records.map(\.recordName))
        #expect(names == ["cloudkit.zoneshare", "info", "xr.\(Self.recording.uuidString)"])
        let zoneShare = try #require(first.records.first { $0.recordName == "cloudkit.zoneshare" })
        #expect(zoneShare.recordType == "cloudkit.share")
        #expect(zoneShare.fields.isEmpty)
        #expect(zoneShare.name == nil)   // never one of ours
        let xr = try #require(first.records.first { $0.name == .recording(Self.recording) })
        #expect(Set(xr.fields.keys) == Set(ShareFetchKeys.owner))   // never the transcript, never an asset
        #expect(xr.contentHash == Self.copy(.transcript).contentHash)
        #expect(xr.writer == "w-owner-A")
        #expect(xr.pv == 1 && xr.sv == 1)
        // Incremental: nothing new, then a delete arrives as a tombstone, not complete.
        let quiet = try await ownedChanges(since: first.token)
        #expect(quiet.records.isEmpty && quiet.deletions.isEmpty && !quiet.complete)
        let deleted = try await ownerDevice.write(zone, saves: [], deletes: [.recording(Self.recording)])
        #expect(deleted == [.recording(Self.recording): .deleted])
        let after = try await ownedChanges(since: first.token)
        #expect(after.deletions == [ShareFetchedDeletion(recordName: "xr.\(Self.recording.uuidString)", recordType: "SharedRecording")])
        // Deleting a record that is already gone still counts as deleted.
        #expect(try await ownerDevice.write(zone, saves: [], deletes: [.recording(Self.recording)]) == [.recording(Self.recording): .deleted])
        // Stopping the share deletes cloudkit.zoneshare: a deletion in the feed.
        await cloud.stopSharing(owner: Self.owner, zoneName: zone)
        let stopped = try await ownedChanges(since: after.token)
        #expect(stopped.deletions.map(\.recordName) == ["cloudkit.zoneshare"])
        #expect(try await ownerDevice.shareStatus(zone) == nil)
        #expect(await ownerDevice.allFetchedKeys.isSubset(of: Set(ShareFetchKeys.owner)))
    }

    @Test func anExpiredTokenRestartsTheOwnersFetchFromNil() async throws {
        try await sharedWithSam()
        _ = try await ownerDevice.write(zone, saves: [Self.copy(.summary)], deletes: [])
        let first = try await ownedChanges()
        await cloud.expireSharedTokens(account: Self.owner)
        let again = try await ownedChanges(since: first.token)
        #expect(again.complete)
        #expect(again.records.contains { $0.name == .recording(Self.recording) })
        // A zone deleted and made again: the old token is expired too, and the new zone starts empty.
        await cloud.deleteShareZone(owner: Self.owner, zoneName: zone)
        #expect(try await ownerDevice.fetchOwned(zone, since: again.token) == .zoneMissing)
        try await ownerDevice.ensureZone(zone)
        let fresh = try await ownedChanges(since: again.token)
        #expect(fresh.complete && fresh.records.isEmpty)
    }

    @Test func writesNeedTheZoneStayUnderTheLimitAndTakeInjectedFailures() async throws {
        // No zone: the whole request fails.
        await #expect(throws: ShareTransportError.zoneMissing) {
            try await ownerDevice.write(zone, saves: [Self.copy(.summary)], deletes: [])
        }
        try await sharedWithSam()
        let many = (0..<201).map { _ in ShareRecordName.recording(UUID()) }
        await #expect(throws: ShareTransportError.tooLarge) { try await ownerDevice.write(zone, saves: [], deletes: many) }
        await cloud.failNextShare(.write, with: .retryable(retryAfter: 3))
        await #expect(throws: ShareTransportError.retryable(retryAfter: 3)) {
            try await ownerDevice.write(zone, saves: [Self.copy(.summary)], deletes: [])
        }
        await cloud.setNetworkDown(true)
        await #expect(throws: ShareTransportError.networkUnavailable) { try await ownerDevice.ensureZone(zone) }
        await cloud.setNetworkDown(false)
        // A full quota refuses the save per record; the request itself goes through.
        await cloud.setShareQuota(bytes: 4)
        let refused = try await ownerDevice.write(zone, saves: [Self.copy(.transcript)], deletes: [])
        #expect(refused == [.recording(Self.recording): .failed(.quotaExceeded)])
        #expect(await cloud.shareFailuresTaken == 1)
        // Signed out: nothing reaches the cloud.
        await ownerDevice.signOut()
        await #expect(throws: ShareTransportError.noAccount) { try await ownerDevice.listOwnedShareZones() }
    }

    @Test func theShareIsCreatedOnceAndChangesOutsideAreVisible() async throws {
        try await ownerDevice.ensureZone(zone)
        await #expect(throws: ShareTransportError.zoneMissing) {
            try await ownerDevice.ensureZoneShare(ShareZoneName.zoneName(personID: UUID()))
        }
        let created = try await ownerDevice.ensureZoneShare(zone)
        #expect(created.publicPermission == SharePermission.none)
        #expect(!created.hasOthers && !created.isChangedOutside)
        let url = try #require(created.url)
        #expect(url.absoluteString.hasPrefix("https://www.icloud.com/share/0fake"))
        // Create-only: a second device reads the same share.
        let second = FakeShareTransport(cloud: cloud, account: Self.owner, installID: "owner-B")
        #expect(try await second.ensureZoneShare(zone).url == url)
        #expect(try await second.systemShareHandle(zone)?.zoneName == zone)
        // Invited: pending, read-only; a read-write participant is set read-only.
        await cloud.invite(owner: Self.owner, zoneName: zone, participant: Self.sam)
        await cloud.addParticipant(owner: Self.owner, zoneName: zone, account: Self.priya,
                                   .init(acceptance: .pending, permission: .readWrite))
        let two = try #require(try await ownerDevice.shareStatus(zone))
        #expect(two.others.count == 2 && two.needsReadOnly && two.isChangedOutside && !two.anyAccepted)
        let readOnly = try await ownerDevice.setParticipantsReadOnly(zone)
        #expect(!readOnly.needsReadOnly)
        // A public permission removes pending participants (and is never repaired: it reads as changed outside).
        await cloud.setPublicPermission(owner: Self.owner, zoneName: zone, .readOnly)
        let public_ = try #require(try await ownerDevice.shareStatus(zone))
        #expect(public_.isChangedOutside && public_.others.isEmpty)
    }

    @Test func listingAndThePersonCheckReadTheRightZones() async throws {
        try await ownerDevice.ensureZone(zone)
        _ = try await ownerDevice.ensureZoneShare(zone)
        let zones = try await ownerDevice.listOwnedShareZones()
        #expect(zones.map(\.zoneName) == [zone])
        #expect(zones.first?.personID == Self.person)
        #expect(zones.first?.created != nil)
        // The person check reads `shp.<id>` in the `Library` zone; a missing `Library` zone throws.
        await #expect(throws: ShareTransportError.zoneMissing) { try await ownerDevice.personExists(Self.person) }
        await cloud.inject(account: Self.owner, SyncRecord(id: SyncRecordID(type: .sharePerson, entityID: Self.person),
                                                           fields: ["label": .string("Sam")]))
        #expect(try await ownerDevice.personExists(Self.person))
        #expect(try await !ownerDevice.personExists(UUID()))
        try await ownerDevice.deleteShareZone(zone)
        try await ownerDevice.deleteShareZone(zone)   // already gone: done
        #expect(try await ownerDevice.listOwnedShareZones().isEmpty)
    }

    // MARK: Audio

    @Test func audioUploadIsCreateOnlyAndADownloadIsChecked() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        try await sharedWithSam()
        let data = Data((0..<1_000).map { UInt8(truncatingIfNeeded: $0) })
        let file = dir.appendingPathComponent("up.m4a")
        try data.write(to: file)
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let audio = SharedAudioFile(url: file, bytes: 1_000, sha256: sha, format: "aac16kMono", duration: 61.5)
        let record = ShareProjector.audioRecord(recordingID: Self.recording, audio: audio, writer: "w-owner-A")
        #expect(try await ownerDevice.uploadAudio(zone, record: record, options: Self.asked) { _ in } == .uploaded)
        // A second upload (another owner device) is adopted, never overwritten; its answer has no audio.
        let other = ShareProjector.audioRecord(recordingID: Self.recording, audio: audio, writer: "w-owner-B")
        guard case .alreadyThere(let existing) = try await ownerDevice.uploadAudio(zone, record: other, options: Self.asked, progress: { _ in }) else {
            Issue.record("expected alreadyThere"); return
        }
        #expect(existing.writer == "w-owner-A")
        #expect(existing.fields[ShareKey.audio] == nil)
        #expect(await ownerDevice.uploads == 1)
        // The recipient downloads it, checked against sha256 and bytes.
        let destination = dir.appendingPathComponent("down.m4a")
        let download = try await samDevice.downloadSharedAudio(samZone, recordingID: Self.recording, to: destination,
                                                               options: Self.asked) { _ in }
        #expect(download.sha256 == sha && download.bytes == 1_000)
        #expect(try Data(contentsOf: destination) == data)
        // A corrupted delivery leaves nothing at the destination.
        let second = dir.appendingPathComponent("down2.m4a")
        await cloud.corruptNextShareDownload(Self.recording)
        await #expect(throws: ShareTransportError.corrupt) {
            try await samDevice.downloadSharedAudio(samZone, recordingID: Self.recording, to: second, options: Self.asked) { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: second.path))
        // Audio only ever travels in a download: the zone fetch never asks for it.
        _ = try await page(samDevice)
        let fetches = await samDevice.fetches
        #expect(fetches.filter { $0.op != .downloadAudio }.allSatisfy { !$0.keys.contains(ShareKey.audio) })
        #expect(fetches.filter { $0.op == .downloadAudio }.allSatisfy { $0.keys.contains(ShareKey.audio) })
    }

    // MARK: Recipient

    @Test func acceptingByLinkRefusesTheOwnerAndStrangers() async throws {
        try await ownerDevice.ensureZone(zone)
        let url = try #require(try await ownerDevice.ensureZoneShare(zone).url)
        await cloud.invite(owner: Self.owner, zoneName: zone, participant: Self.sam)
        // The owner's own link.
        await #expect(throws: ShareAcceptError.ownShare) { try await ownerDevice.acceptLink(url.absoluteString) }
        // Not invited (specified recipients only).
        let priyaDevice = FakeShareTransport(cloud: cloud, account: Self.priya)
        await #expect(throws: ShareAcceptError.unavailable) { try await priyaDevice.acceptLink(url.absoluteString) }
        // Not a link at all; signed out; offline.
        await #expect(throws: ShareAcceptError.notAShare) { try await samDevice.acceptLink("hello") }
        let signedOut = FakeShareTransport(cloud: cloud, account: nil)
        await #expect(throws: ShareAcceptError.notSignedIn) { try await signedOut.acceptLink(url.absoluteString) }
        await cloud.setNetworkDown(true)
        await #expect(throws: ShareAcceptError.offline) { try await samDevice.acceptLink(url.absoluteString) }
        await cloud.setNetworkDown(false)
        // Sam, with the link inside other text; accepting again changes nothing.
        let accepted = try await samDevice.acceptLink("Join me: \(url.absoluteString) \n")
        #expect(accepted.zone == samZone)
        #expect(try await samDevice.accept(.fake(ownerAccount: Self.owner, zoneName: zone)) == accepted)
        #expect(await cloud.sharedZones(account: Self.sam) == [samZone])
        #expect(try await ownerDevice.shareStatus(zone)?.anyAccepted == true)
        // A share that has ended.
        await cloud.stopSharing(owner: Self.owner, zoneName: zone)
        await #expect(throws: ShareAcceptError.unavailable) { try await samDevice.acceptLink(url.absoluteString) }
    }

    @Test func linksAreFoundInPastedText() {
        #expect(ShareInvitation.link(in: " https://www.icloud.com/share/0abcDEF#Transcribe_recordings ")?.absoluteString
            == "https://www.icloud.com/share/0abcDEF#Transcribe_recordings")
        #expect(ShareInvitation.link(in: "Open <https://www.icloud.com/share/0x1> please")?.absoluteString
            == "https://www.icloud.com/share/0x1")
        #expect(ShareInvitation.link(in: "https://www.icloud.com/share/") == nil)
        #expect(ShareInvitation.link(in: "https://www.icloud.com/photos/0abc") == nil)
        #expect(ShareInvitation.link(in: "http://www.icloud.com/share/0abc") == nil)
        #expect(ShareInvitation.link(in: "") == nil)
    }

    @Test func theSharedFeedFollowsAcceptChangesLeaveRevokeAndZoneDeletes() async throws {
        try await sharedWithSam()
        let a1 = try await databaseChanges(samDevice)
        #expect(a1.changed == [samZone] && a1.deleted.isEmpty)
        // An owner write marks the zone changed on every device of Sam's account.
        _ = try await ownerDevice.write(zone, saves: [Self.copy(.summary)], deletes: [])
        let a2 = try await databaseChanges(samDevice, since: a1.token)
        #expect(a2.changed == [samZone])
        let b1 = try await databaseChanges(samSecondDevice)
        #expect(b1.changed == [samZone])
        // Leaving on one device: every device of the account sees the zone deleted, and can no longer read it.
        try await samDevice.leaveShare(samZone)
        try await samDevice.leaveShare(samZone)   // already gone: done
        let b2 = try await databaseChanges(samSecondDevice, since: b1.token)
        #expect(b2.deleted == [SharedZoneDeletion(zone: samZone, reason: .deleted)] && b2.changed.isEmpty)
        #expect(try await samSecondDevice.fetchSharedZone(samZone, since: nil) == .zoneMissing)
        #expect(await samSecondDevice.probeSharedZone(samZone) == .gone)
        // Invited and accepted again, then revoked by the owner; then again, and the zone deleted.
        await cloud.invite(owner: Self.owner, zoneName: zone, participant: Self.sam)
        await cloud.acceptShare(participant: Self.sam, owner: Self.owner, zoneName: zone)
        #expect(await samDevice.probeSharedZone(samZone) == .present)
        await cloud.revoke(owner: Self.owner, zoneName: zone, participant: Self.sam)
        let b3 = try await databaseChanges(samSecondDevice, since: b2.token)
        #expect(b3.deleted.map(\.zone) == [samZone])
        await cloud.invite(owner: Self.owner, zoneName: zone, participant: Self.sam)
        await cloud.acceptShare(participant: Self.sam, owner: Self.owner, zoneName: zone)
        await cloud.deleteShareZone(owner: Self.owner, zoneName: zone)
        let b4 = try await databaseChanges(samSecondDevice, since: b3.token)
        #expect(b4.deleted.map(\.zone) == [samZone])
        // A pending participant's feed never lists the zone.
        let priyaDevice = FakeShareTransport(cloud: cloud, account: Self.priya)
        #expect(try await databaseChanges(priyaDevice).changed.isEmpty)
        // Expired tokens say so.
        await cloud.expireSharedTokens(account: Self.sam)
        #expect(try await samSecondDevice.fetchSharedDatabase(since: b4.token) == .tokenExpired)
        // A probe that cannot reach the server is unknown, never gone.
        await cloud.setNetworkDown(true)
        #expect(await samDevice.probeSharedZone(samZone) == .unknown)
    }

    @Test func sharedZonePagesCarryTheTranscriptNeverAudioAndExpire() async throws {
        try await sharedWithSam()
        let ids = (0..<5).map { _ in UUID() }
        let saves = ids.map { id in
            ShareCopyRecord.make(.recording(id), content: [ShareKey.level: .string("transcript"),
                                                           ShareKey.transcript: .asset(Data("t".utf8))], writer: "w")
        }
        _ = try await ownerDevice.write(zone, saves: saves, deletes: [])
        await cloud.setSharedPageSize(2)
        var token: ShareChangeToken?
        var seen: [String] = [], pages = 0
        while true {
            let p = try await page(samDevice, since: token)
            pages += 1
            seen += p.records.map(\.recordName)
            for r in p.records where r.name != nil {
                #expect(Set(r.fields.keys) == Set(r.name!.type.allKeys).subtracting([ShareKey.audio]))
                #expect(r.fields[ShareKey.transcript] == .asset(Data("t".utf8)))
            }
            token = p.token
            if !p.moreComing { break }
        }
        #expect(pages == 3)
        #expect(Set(seen) == Set(ids.map { "xr.\($0.uuidString)" } + ["cloudkit.zoneshare"]))
        #expect(seen.count == 6)
        // Nothing new; then a delete arrives as a deletion.
        #expect(try await page(samDevice, since: token).records.isEmpty)
        _ = try await ownerDevice.write(zone, saves: [], deletes: [.recording(ids[0])])
        let p = try await page(samDevice, since: token)
        #expect(p.deletions.map(\.recordName) == ["xr.\(ids[0].uuidString)"])
        #expect(await !samDevice.allFetchedKeys.contains(ShareKey.audio))
        await cloud.expireSharedTokens(account: Self.sam)
        #expect(try await samDevice.fetchSharedZone(samZone, since: p.token) == .tokenExpired)
    }

    @Test func theHookRunsAfterTheCloudHandledARequestAndSubscriptionsAreCounted() async throws {
        let seen = Seen()
        await cloud.setShareHook { op, zoneName in await seen.add("\(op.rawValue) \(zoneName)") }
        try await ownerDevice.ensureZone(zone)
        await samDevice.ensureSharedSubscription()
        #expect(await seen.items == ["ensureZone \(zone)", "subscribe "])
        #expect(await cloud.sharedSubscriptions(account: Self.sam) == 1)
    }

    actor Seen {
        var items: [String] = []
        func add(_ s: String) { items.append(s) }
    }
}
