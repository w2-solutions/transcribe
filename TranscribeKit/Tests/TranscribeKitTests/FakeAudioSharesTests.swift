import CryptoKit
import Foundation
import Testing
@testable import TranscribeFakes
@testable import TranscribeKit

/// The fake cloud's record-level audio shares (`one-copy` design, section 5) behave as the real ones are expected to,
/// so the owner and recipient milestones (M3, M4) can rely on them: one share per recording on `af.<id>` in the owner's
/// `Audio` zone, people added by the identity their zone share reports, a silent accept, a download through the
/// owner's `Audio` zone, and every way access ends.
@Suite("Fake audio shares")
struct FakeAudioSharesTests {
    static let owner = "owner-account", sam = "sam-account", priya = "priya-account"
    static let samPerson = UUID(uuidString: "A0000000-0000-4000-8000-00000000000A")!
    static let priyaPerson = UUID(uuidString: "A0000000-0000-4000-8000-00000000000B")!
    static let asked = AudioTransferOptions(userInitiated: true, allowsMetered: true, expectedBytes: 0)

    let cloud = FakeCloud()
    let ownerShares: FakeShareTransport
    let ownerAudio: FakeAudioTransfer
    let samDevice: FakeShareTransport
    let samSecondDevice: FakeShareTransport
    let priyaDevice: FakeShareTransport
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fake-audio-shares-\(UUID().uuidString)",
                                                                               isDirectory: true)

    init() throws {
        ownerShares = FakeShareTransport(cloud: cloud, account: Self.owner, installID: "owner-A")
        ownerAudio = FakeAudioTransfer(cloud: cloud, transport: FakeTransport(cloud: cloud, account: Self.owner))
        samDevice = FakeShareTransport(cloud: cloud, account: Self.sam, installID: "sam-A")
        samSecondDevice = FakeShareTransport(cloud: cloud, account: Self.sam, installID: "sam-B")
        priyaDevice = FakeShareTransport(cloud: cloud, account: Self.priya, installID: "priya-A")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func cleanup() { try? FileManager.default.removeItem(at: dir) }

    func zone(_ person: UUID) -> String { ShareZoneName.zoneName(personID: person) }
    func sharedZone(_ person: UUID) -> SharedZoneID { SharedZoneID(zoneName: zone(person), ownerName: Self.owner) }

    /// `account`'s zone share, accepted; returns the identity the owner reads from it.
    func acceptedZoneShare(_ person: UUID, _ account: String) async throws -> ShareParticipantIdentity {
        try await ownerShares.ensureZone(zone(person))
        _ = try await ownerShares.ensureZoneShare(zone(person))
        await cloud.invite(owner: Self.owner, zoneName: zone(person), participant: account)
        await cloud.acceptShare(participant: account, owner: Self.owner, zoneName: zone(person))
        let status = try #require(try await ownerShares.shareStatus(zone(person)))
        return try #require(status.others.first?.identity)
    }

    /// A recording's audio uploaded to the owner's `Audio` zone; its descriptor.
    func uploadToAudioZone(_ id: UUID = UUID(), seed: UInt8 = 1) async throws -> AudioDescriptor {
        let data = Data((0 ..< 2_000).map { UInt8(truncatingIfNeeded: $0) &+ seed })
        let file = dir.appendingPathComponent("\(id.uuidString).wav")
        try data.write(to: file)
        let d = AudioDescriptor(recordingID: id, format: .pcm16kMono, bytes: Int64(data.count),
                                sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), duration: 1)
        try await ownerAudio.ensureAudioZone()
        #expect(try await ownerAudio.upload(file, descriptor: d, to: .audio, options: Self.asked) { _ in } == .uploaded)
        return d
    }

    func download(_ device: FakeShareTransport, _ id: UUID) async throws -> SharedAudioDownload {
        try await device.downloadAudioFromOwner(sharedZone(Self.samPerson), recordingID: id,
                                                to: dir.appendingPathComponent("in/\(UUID().uuidString).wav"),
                                                options: Self.asked) { _ in }
    }

    @Test func addThenAcceptThenRead() async throws {
        defer { cleanup() }
        let samID = try await acceptedZoneShare(Self.samPerson, Self.sam)
        let d = try await uploadToAudioZone()
        // A share on the blob in `Audio`, with nobody on it yet.
        let created = try await ownerShares.ensureAudioShare(d.recordingID)
        let url = try #require(created.url)
        #expect(url.absoluteString.hasPrefix(FakeCloud.audioShareLinkPrefix))
        #expect(created.others.isEmpty)
        #expect(try await ownerShares.ensureAudioShare(d.recordingID) == created)   // an existing share as it is
        // Sam is added by the identity their zone share reports: pending, read-only.
        let added = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [samID], remove: [])
        #expect(added.others.count == 1 && added.others[0].acceptance == .pending && added.others[0].permission == .readOnly)
        #expect(added.identities == [samID] && !added.hasUnreadableIdentity)
        // Adding again changes nothing.
        #expect(try await ownerShares.setAudioShareParticipants(d.recordingID, add: [samID], remove: []) == added)
        // Before accepting, Sam cannot read the owner's `Audio` zone.
        await #expect(throws: ShareTransportError.zoneMissing) { try await download(samDevice, d.recordingID) }
        // A silent accept, then the download, checked against the blob.
        try await samDevice.acceptAudioShare(url: url, owner: sharedZone(Self.samPerson))
        let got = try await download(samDevice, d.recordingID)
        #expect(got == SharedAudioDownload(bytes: d.bytes, sha256: d.sha256, format: d.format.rawValue, duration: d.duration))
        // Sam's second device: already accepted, so accepting again changes nothing, and it reads at once.
        try await samSecondDevice.acceptAudioShare(url: url, owner: sharedZone(Self.samPerson))
        #expect(await cloud.audioShareAccepts == 1)
        _ = try await download(samSecondDevice, d.recordingID)
        #expect(await samDevice.downloads == 1)
        #expect(await samSecondDevice.downloads == 1)
        // The owner's feed: from nil, every share with Sam accepted; then only what changed.
        let all = try await ownerShares.fetchAudioShares(since: nil)
        #expect(all.complete && all.deleted.isEmpty)
        #expect(all.shares[d.recordingID]?.others.map(\.acceptance) == [.accepted])
        let quiet = try await ownerShares.fetchAudioShares(since: all.token)
        #expect(!quiet.complete && quiet.shares.isEmpty && quiet.deleted.isEmpty)
        try await ownerShares.deleteAudioShare(d.recordingID)
        let after = try await ownerShares.fetchAudioShares(since: all.token)
        #expect(after.deleted == [d.recordingID] && after.shares.isEmpty)
        // The root stays when its share goes.
        #expect(await cloud.audio(account: Self.owner, place: .audio)[d.recordingID] != nil)
    }

    /// As `CKShare.URL` ("stable and persists across shares and reshares of the same root record"): a share deleted
    /// and made again on the same root has the same link, empty; another root's link differs.
    @Test func aRootKeepsItsLinkAcrossShares() async throws {
        defer { cleanup() }
        let samID = try await acceptedZoneShare(Self.samPerson, Self.sam)
        let d = try await uploadToAudioZone()
        let first = try #require(try await ownerShares.ensureAudioShare(d.recordingID).url)
        _ = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [samID], remove: [])
        try await samDevice.acceptAudioShare(url: first, owner: sharedZone(Self.samPerson))
        try await ownerShares.deleteAudioShare(d.recordingID)
        let again = try await ownerShares.ensureAudioShare(d.recordingID)
        #expect(again.url == first && again.others.isEmpty)
        let other = try await uploadToAudioZone(seed: 2)
        #expect(try await ownerShares.ensureAudioShare(other.recordingID).url != first)
        // Sam added again is pending under the same link: not readable until accepted again.
        _ = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [samID], remove: [])
        await #expect(throws: ShareTransportError.zoneMissing) { try await download(samDevice, d.recordingID) }
    }

    @Test func removedParticipantGetsZoneMissing() async throws {
        defer { cleanup() }
        let samID = try await acceptedZoneShare(Self.samPerson, Self.sam)
        let d = try await uploadToAudioZone()
        let url = try #require(try await ownerShares.ensureAudioShare(d.recordingID).url)
        _ = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [samID], remove: [])
        try await samDevice.acceptAudioShare(url: url, owner: sharedZone(Self.samPerson))
        await cloud.corruptNextShareDownload(d.recordingID)
        await #expect(throws: ShareTransportError.corrupt) { try await download(samDevice, d.recordingID) }
        _ = try await download(samDevice, d.recordingID)
        // Removed on the server: the next read fails as the real one did, and the blob stays.
        let removed = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [], remove: [samID])
        #expect(removed.others.isEmpty)
        await #expect(throws: ShareTransportError.zoneMissing) { try await download(samDevice, d.recordingID) }
        await #expect(throws: ShareAcceptError.unavailable) {
            try await samDevice.acceptAudioShare(url: url, owner: sharedZone(Self.samPerson))
        }
        #expect(await cloud.audio(account: Self.owner, place: .audio)[d.recordingID] != nil)
        // Removing someone not there counts as done.
        #expect(try await ownerShares.setAudioShareParticipants(d.recordingID, add: [], remove: [samID]) == removed)
    }

    @Test func sharesOfOneOwnerAreOneSharedZone() async throws {
        defer { cleanup() }
        let samID = try await acceptedZoneShare(Self.samPerson, Self.sam)
        let first = try await uploadToAudioZone(seed: 1), second = try await uploadToAudioZone(seed: 2)
        for d in [first, second] {
            let url = try #require(try await ownerShares.ensureAudioShare(d.recordingID).url)
            _ = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [samID], remove: [])
            try await samDevice.acceptAudioShare(url: url, owner: sharedZone(Self.samPerson))
        }
        #expect(await cloud.audioShares(owner: Self.owner).count == 2)
        let audioZone = SharedZoneID(zoneName: AudioZoneName.zoneName, ownerName: Self.owner)
        #expect(await cloud.sharedAudioZones(account: Self.sam) == [audioZone])
        // The shared database's listing of share zones never takes it.
        guard case .changes(let listed) = try await samDevice.fetchSharedDatabase(since: nil) else {
            Issue.record("token expired"); return
        }
        #expect(listed.changed == [sharedZone(Self.samPerson)])
        // Off one share, still the one zone; a recording not shared with Sam is not readable through it.
        _ = try await ownerShares.setAudioShareParticipants(first.recordingID, add: [], remove: [samID])
        #expect(await cloud.sharedAudioZones(account: Self.sam) == [audioZone])
        await #expect(throws: ShareTransportError.notFound) { try await download(samDevice, first.recordingID) }
        _ = try await download(samDevice, second.recordingID)
        _ = try await ownerShares.setAudioShareParticipants(second.recordingID, add: [], remove: [samID])
        #expect(await cloud.sharedAudioZones(account: Self.sam).isEmpty)
    }

    @Test func deletingTheAudioZoneDeletesItsShares() async throws {
        defer { cleanup() }
        let samID = try await acceptedZoneShare(Self.samPerson, Self.sam)
        let kept = try await uploadToAudioZone(seed: 1), deleted = try await uploadToAudioZone(seed: 2)
        for d in [kept, deleted] {
            let url = try #require(try await ownerShares.ensureAudioShare(d.recordingID).url)
            _ = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [samID], remove: [])
            try await samDevice.acceptAudioShare(url: url, owner: sharedZone(Self.samPerson))
        }
        let token = try await ownerShares.fetchAudioShares(since: nil).token
        // Deleting a recording's audio deletes its share with its blob.
        try await ownerAudio.delete([deleted.recordingID])
        #expect(await cloud.audioShare(owner: Self.owner, recordingID: deleted.recordingID) == nil)
        #expect(try await ownerShares.fetchAudioShares(since: token).deleted == [deleted.recordingID])
        _ = try await download(samDevice, kept.recordingID)
        // Deleting the zone deletes every blob and share in it: Sam loses everything.
        try await ownerAudio.deleteAudioZone()
        #expect(await cloud.audioShares(owner: Self.owner).isEmpty)
        #expect(await cloud.audio(account: Self.owner, place: .audio).isEmpty)
        #expect(await !cloud.audioZoneExists(account: Self.owner))
        await #expect(throws: ShareTransportError.zoneMissing) { try await download(samDevice, kept.recordingID) }
        await #expect(throws: ShareTransportError.zoneMissing) { try await ownerShares.fetchAudioShares(since: token) }
        await #expect(throws: ShareTransportError.notFound) { try await ownerShares.ensureAudioShare(kept.recordingID) }
        // Gone counts as done; a token from before the delete reads from nil once the zone is back.
        try await ownerAudio.deleteAudioZone()
        try await ownerAudio.ensureAudioZone()
        let fresh = try await ownerShares.fetchAudioShares(since: token)
        #expect(fresh.complete && fresh.shares.isEmpty)
    }

    @Test func unknownURLIsUnavailable() async throws {
        defer { cleanup() }
        let samID = try await acceptedZoneShare(Self.samPerson, Self.sam)
        _ = try await acceptedZoneShare(Self.priyaPerson, Self.priya)
        await #expect(throws: ShareAcceptError.unavailable) {
            try await samDevice.acceptAudioShare(url: URL(string: FakeCloud.audioShareLinkPrefix + "999")!,
                                                 owner: sharedZone(Self.samPerson))
        }
        let d = try await uploadToAudioZone()
        let url = try #require(try await ownerShares.ensureAudioShare(d.recordingID).url)
        // A share that does not list Priya.
        await #expect(throws: ShareAcceptError.unavailable) {
            try await priyaDevice.acceptAudioShare(url: url, owner: sharedZone(Self.priyaPerson))
        }
        // A link whose share is not that owner's.
        _ = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [samID], remove: [])
        await #expect(throws: ShareAcceptError.unavailable) {
            try await samDevice.acceptAudioShare(url: url, owner: SharedZoneID(zoneName: zone(Self.samPerson), ownerName: "someone"))
        }
        // An injected failure maps as accepting does.
        await cloud.failNextShare(.acceptAudioShare, with: .networkUnavailable)
        await #expect(throws: ShareAcceptError.offline) {
            try await samDevice.acceptAudioShare(url: url, owner: sharedZone(Self.samPerson))
        }
        try await samDevice.acceptAudioShare(url: url, owner: sharedZone(Self.samPerson))
    }

    @Test func ownShareIsRefused() async throws {
        defer { cleanup() }
        let d = try await uploadToAudioZone()
        let url = try #require(try await ownerShares.ensureAudioShare(d.recordingID).url)
        let own = SharedZoneID(zoneName: zone(Self.samPerson), ownerName: Self.owner)
        await #expect(throws: ShareAcceptError.ownShare) { try await ownerShares.acceptAudioShare(url: url, owner: own) }
        // No share without the blob in `Audio`: one only in the default zone is not shared.
        let legacy = AudioDescriptor(recordingID: UUID(), format: .pcm16kMono, bytes: 1, sha256: "00", duration: 1)
        await cloud.injectAudio(account: Self.owner, legacy, data: Data([0]), created: Date(), place: .legacy)
        await #expect(throws: ShareTransportError.notFound) { try await ownerShares.ensureAudioShare(legacy.recordingID) }
    }

    @Test func leaveRemovesFromEveryShareOfThatOwner() async throws {
        defer { cleanup() }
        let samID = try await acceptedZoneShare(Self.samPerson, Self.sam)
        let priyaID = try await acceptedZoneShare(Self.priyaPerson, Self.priya)
        let first = try await uploadToAudioZone(seed: 1), second = try await uploadToAudioZone(seed: 2)
        for d in [first, second] {
            let url = try #require(try await ownerShares.ensureAudioShare(d.recordingID).url)
            _ = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [samID, priyaID], remove: [])
            try await samDevice.acceptAudioShare(url: url, owner: sharedZone(Self.samPerson))
            try await priyaDevice.acceptAudioShare(url: url, owner: sharedZone(Self.priyaPerson))
        }
        try await samDevice.leaveAudioShares(owner: sharedZone(Self.samPerson))
        for d in [first, second] {
            let share = try #require(await cloud.audioShare(owner: Self.owner, recordingID: d.recordingID))
            #expect(Set(share.participants.keys) == [Self.priya])
        }
        await #expect(throws: ShareTransportError.zoneMissing) { try await download(samDevice, first.recordingID) }
        _ = try await priyaDevice.downloadAudioFromOwner(sharedZone(Self.priyaPerson), recordingID: first.recordingID,
                                                         to: dir.appendingPathComponent("in/p.wav"), options: Self.asked) { _ in }
        // Leaving again, or with no share at all, is done.
        try await samDevice.leaveAudioShares(owner: sharedZone(Self.samPerson))
        // The owner sees Sam gone from both.
        let all = try await ownerShares.fetchAudioShares(since: nil)
        #expect(all.shares.values.allSatisfy { $0.identities == [priyaID] })
    }

    @Test func participantLimit() async throws {
        defer { cleanup() }
        let samID = try await acceptedZoneShare(Self.samPerson, Self.sam)
        let priyaID = try await acceptedZoneShare(Self.priyaPerson, Self.priya)
        let d = try await uploadToAudioZone()
        _ = try await ownerShares.ensureAudioShare(d.recordingID)
        await cloud.setAudioShareParticipantLimit(1)
        _ = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [samID], remove: [])
        await #expect(throws: ShareTransportError.tooManyParticipants) {
            try await ownerShares.setAudioShareParticipants(d.recordingID, add: [priyaID], remove: [])
        }
        #expect(await cloud.audioShare(owner: Self.owner, recordingID: d.recordingID)?.participants.keys.sorted() == [Self.sam])
        // Swapping one for the other fits.
        let swapped = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [priyaID], remove: [samID])
        #expect(swapped.identities == [priyaID])
        // An account nobody knows cannot be looked up: nothing is saved.
        await #expect(throws: ShareTransportError.notFound) {
            try await ownerShares.setAudioShareParticipants(d.recordingID, add: [ShareParticipantIdentity(userRecordName: "nobody")],
                                                            remove: [priyaID])
        }
        #expect(await cloud.audioShare(owner: Self.owner, recordingID: d.recordingID)?.participants.keys.sorted() == [Self.priya])
        // A share whose identities cannot be read reports none, and a removal by identity finds nobody.
        await cloud.setAudioShareIdentityUnreadable(owner: Self.owner, recordingID: d.recordingID)
        let unreadable = try await ownerShares.setAudioShareParticipants(d.recordingID, add: [], remove: [priyaID])
        #expect(unreadable.hasUnreadableIdentity && unreadable.identities.isEmpty && unreadable.others.count == 1)
        // Injected failures and a full iCloud reach the caller.
        await cloud.failNextShare(.setAudioParticipants, with: .retryable(retryAfter: 2))
        await #expect(throws: ShareTransportError.retryable(retryAfter: 2)) {
            try await ownerShares.setAudioShareParticipants(d.recordingID, add: [samID], remove: [])
        }
        let other = try await uploadToAudioZone(seed: 9)
        await cloud.setQuotaFull(true)
        await #expect(throws: ShareTransportError.quotaExceeded) { try await ownerShares.ensureAudioShare(other.recordingID) }
    }
}
