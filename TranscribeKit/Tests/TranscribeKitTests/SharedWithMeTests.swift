import Foundation
import SwiftData
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The owner fixture (A an iPhone and B a Mac on account-1, Sam invited) plus Sam's two devices on `sam-account`: R an
/// iPhone and S a Mac, each with the recipient coordinator on its own `Sharing.store`. The owner shares Work (r1, r2)
/// at `level`, invites Sam (pending) and settles; with `accept`, R accepts through its coordinator (a fetch follows)
/// and S accepts too (accepting again changes nothing), so both have Sam's sender.
@MainActor
struct RecipientFixture {
    static let recipient = OwnerFixture.recipient

    let o: OwnerFixture
    let r: FakeDevice
    let s: FakeDevice

    static func make(level: ShareLevel = .transcript, accept: Bool = true, recipientSync: Bool = false,
                     share: ((OwnerFixture) throws -> Void)? = nil) async throws -> RecipientFixture {
        let o = try await OwnerFixture.make(audio: true)
        if let share { try share(o) } else { try o.a.store.setShare(personID: o.sam, target: .tag(o.work), level: level) }
        try await o.invite(accept: false)
        await o.settleSharing()
        let r = try FakeDevice("R", cloud: o.cloud, channel: CaptureChannel.iphone, account: recipient, clock: o.clock,
                               platform: .iPhone)
        let s = try FakeDevice("S", cloud: o.cloud, channel: CaptureChannel.mac, account: recipient, clock: o.clock,
                               platform: .mac)
        if recipientSync {
            await r.sync.enable()
            await s.sync.enable()
            await settle([r, s], account: recipient)
        }
        // Each launch's fetch runs to its end before anything else happens.
        try await r.startSharedWithMe().drain()
        try await s.startSharedWithMe().drain()
        let f = RecipientFixture(o: o, r: r, s: s)
        if accept {
            try await f.accept(on: r)
            try await f.accept(on: s)
        }
        return f
    }

    var devices: [FakeDevice] { [r, s] }
    var ownerKey: String { SharedZoneID.ownerKey(ownerName: OwnerFixture.account) }
    var scope: SharingScope { SharingScope(accountHash: Self.recipient, environment: nil) }
    func zoneID(_ zone: String? = nil) -> SharedZoneID { SharedZoneID(zoneName: zone ?? o.zone, ownerName: OwnerFixture.account) }
    func invitation(_ zone: String? = nil) -> ShareInvitation { .fake(ownerAccount: OwnerFixture.account, zoneName: zone ?? o.zone) }

    /// Accepts on `d`; the owner devices then hear of it as from iCloud (`SyncEvent.shareZonesChanged`: an acceptance
    /// changes the zone), so their next pass reads the participants: who accepted is what puts a person on audio shares.
    func accept(on d: FakeDevice, zone: String? = nil) async throws {
        try await d.shared.accept(invitation(zone))
        await d.shared.drain()
        for owner in o.devices where owner.sharingOn && owner.settings.syncEnabled {
            await owner.sync.handle(.shareZonesChanged([zone ?? o.zone]))
        }
    }

    /// Each recipient device fetches and downloads until nothing is left.
    func fetch(_ devices: [FakeDevice]? = nil) async {
        for d in devices ?? self.devices {
            await d.shared.fetchNow()
            await d.shared.drain()
        }
    }

    /// After an accept: the owner's passes read who accepted and write the audio pointers (`one-copy` design: a person
    /// gets audio only once they accepted), then `devices` fetch.
    func pointersAfterAccept(_ devices: [FakeDevice]) async {
        await o.settleSharing()
        await fetch(devices)
    }

    /// The owner settles its passes, then the recipients fetch.
    func settleAll() async {
        await o.settleSharing()
        await fetch()
    }

    func ids(_ d: FakeDevice) -> Set<UUID> { Set(d.shared.copies().map(\.recordingID)) }
    func copy(_ d: FakeDevice, _ id: UUID) -> SharedCopy? { d.shared.copies().first { $0.recordingID == id } }

    /// Every copy row of `d`'s `Sharing.store`, any pair.
    func allCopies(_ d: FakeDevice) -> [SharedCopy] { (try? d.recipientStore!.context.fetch(FetchDescriptor<SharedCopy>())) ?? [] }

    /// The recipient's own summary of an owner recording, written on `d` as the jobs would.
    @discardableResult
    func ownSummary(on d: FakeDevice, _ id: UUID, title: String = "Mine") throws -> RecordingSummary {
        let by = RecordingSummary.Provenance(device: try #require(d.store.deviceRecordID), channel: d.store.localChannel,
                                             provider: "fake", model: "fake", inputs: "h", promptVersion: 1,
                                             madeAt: d.clock.date, how: .asked)
        let summary = RecordingSummary.ready(title: title, overview: "Their own notes.", method: .structured, by: by)
        let expected = try d.store.receivedSummary(ownerKey: ownerKey, recordingID: id)?.summaryData
        #expect(try d.store.writeReceivedSummary(summary, ownerKey: ownerKey, recordingID: id, expected: expected))
        return summary
    }

    func hasOwnSummary(_ d: FakeDevice, _ id: UUID) -> Bool {
        (try? d.store.receivedSummary(ownerKey: ownerKey, recordingID: id)) != nil
    }

    /// New audio for a recording, as the owner's devices would make it (no owner pass runs): the blob in the owner's
    /// `Audio` zone replaced and its `xa.` pointer rewritten with the new size and sha256, the same link.
    func replaceAudio(_ id: UUID, with data: Data) async throws {
        let account = OwnerFixture.account
        let old = try #require(await o.cloud.audio(account: account, place: .audio)[id])
        var descriptor = old.descriptor
        descriptor.bytes = Int64(data.count)
        descriptor.sha256 = FakeShareTransport.sha256(data)
        await o.cloud.injectAudio(account: account, descriptor, data: data, created: old.created)
        let name = o.xa(id)
        let record = try #require(await o.cloud.shareRecords(owner: account, zoneName: o.zone)?[name])
        var fields = record.fields
        fields[ShareKey.sha256] = .string(descriptor.sha256)
        fields[ShareKey.bytes] = .int(descriptor.bytes)
        fields[ShareKey.contentHash] = .string(SharedWithMeCoordinator.computedHash(
            ShareFetchedRecord(recordName: name, recordType: record.type, fields: fields)))
        await o.cloud.injectShareRecord(owner: account, zoneName: o.zone, name: name, type: record.type, fields: fields)
    }

    /// Counts the share requests of `op` that reach the cloud from now on (one hook at a time).
    func counting(_ op: FakeCloud.ShareOp) async -> OpCounter {
        let count = OpCounter()
        await o.cloud.setShareHook { seen, _ in if seen == op { count.bump() } }
        return count
    }

    func cleanup() { o.cleanup(); r.cleanup(); s.cleanup() }
}

/// A count shared with a share hook.
final class OpCounter: Sendable {
    private let n = Mutex(0)
    func bump() { n.withLock { $0 += 1 } }
    var value: Int { n.withLock { $0 } }
}

extension SyncSuites {
    /// The recipient coordinator (`sharing.md` "Decisions: the recipient"): accepting, fetching at each level, removing
    /// only on a server signal, probing what a from-nil listing left out, complete and partial from-nil zone fetches,
    /// audio downloads by platform and network, leaving, and what a sign-out, an account or an environment change does
    /// (hide, never delete).
    @Suite("Sync: shared with me")
    @MainActor
    struct SharedWithMeTests {
        typealias F = RecipientFixture

        // MARK: Accepting

        @Test func acceptByLinkAndByInvitation() async throws {
            let f = try await F.make(accept: false)
            defer { f.cleanup() }
            #expect(f.r.shared.copies().isEmpty && f.r.shared.senders().isEmpty)
            // R pastes the link (inside a sentence): reading its invitation (Paste Invite Link…, before the accept
            // sheet asks) accepts nothing.
            let url = try #require(await f.o.cloud.share(owner: OwnerFixture.account, zoneName: f.o.zone)?.url)
            let read = try await f.r.shared.invitation(forLink: "Here you go: \(url.absoluteString).")
            #expect(read.zone == f.zoneID() && !read.isOwnShare)
            #expect(await f.o.cloud.sharedSubscriptions(account: F.recipient) == 0)
            #expect(f.r.shared.copies().isEmpty && f.r.shared.senders().isEmpty, "nothing accepted before Accept")
            // Accepted, and a fetch follows at once.
            let accepted = try await f.r.shared.acceptLink("Here you go: \(url.absoluteString).")
            #expect(accepted.zone == f.zoneID())
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2])
            #expect(f.r.shared.senders().map(\.senderName) == ["Liam"])
            #expect(f.r.shared.hasSenders)
            #expect(await f.r.recipientTransport!.signedInAccount == F.recipient)
            #expect(await f.o.cloud.sharedSubscriptions(account: F.recipient) == 1)

            // S takes the invitation the system handed over: accepting again changes nothing on the server.
            let sequence = await f.o.sequence()
            try await f.accept(on: f.s)
            #expect(f.ids(f.s) == [f.o.r1, f.o.r2])
            #expect(await f.o.sequence() == sequence)
            // And R accepting a second time changes nothing either.
            let before = f.r.shared.copies().map(\.updatedAt)
            try await f.accept(on: f.r)
            #expect(f.r.shared.copies().map(\.updatedAt) == before)
        }

        @Test func ownShareIsRefused() async throws {
            let f = try await F.make(accept: false)
            defer { f.cleanup() }
            // The owner's own device pastes its own link.
            let owner = try f.o.a.startSharedWithMe()
            let url = try #require(await f.o.cloud.share(owner: OwnerFixture.account, zoneName: f.o.zone)?.url)
            await #expect(throws: ShareAcceptError.ownShare) { try await owner.acceptLink(url.absoluteString) }
            // Paste Invite Link… refuses it before the accept sheet would ask.
            await #expect(throws: ShareAcceptError.ownShare) { try await owner.invitation(forLink: url.absoluteString) }
            // An invitation the system marks as the user's own is refused before iCloud is asked.
            let own = ShareInvitation(ownerName: nil, url: url, zone: f.zoneID(), isOwnShare: true, platformHandle: nil,
                                      fakeOwnerAccount: OwnerFixture.account)
            await #expect(throws: ShareAcceptError.ownShare) { try await f.r.shared.accept(own) }
            // One the system marks as ended (this participant removed) is refused before iCloud is asked too, and the
            // accept sheet reads why from `refusal` before offering Accept (iPhone check, 2026-12-05).
            let ended = ShareInvitation(ownerName: "Sam", url: url, zone: f.zoneID(), isOwnShare: false, isEnded: true,
                                        platformHandle: nil, fakeOwnerAccount: OwnerFixture.account)
            #expect(own.refusal == .ownShare && ended.refusal == .unavailable)
            await #expect(throws: ShareAcceptError.unavailable) { try await f.r.shared.accept(ended) }
            // Not a link at all; a stranger's link.
            await #expect(throws: ShareAcceptError.notAShare) { try await f.r.shared.acceptLink("see you at 5") }
            await #expect(throws: ShareAcceptError.notAShare) { try await f.r.shared.invitation(forLink: "see you at 5") }
            await #expect(throws: ShareAcceptError.unavailable) {
                try await f.r.shared.acceptLink("https://www.icloud.com/share/0nobody")
            }
            #expect(f.r.shared.copies().isEmpty && owner.copies().isEmpty)
        }

        // MARK: Levels

        @Test func eachLevel() async throws {
            let f = try await F.make { o in
                try o.a.store.setShare(personID: o.sam, target: .recording(o.r1), level: .summary)
                try o.a.store.setShare(personID: o.sam, target: .recording(o.r2), level: .transcript)
                try o.a.store.setShare(personID: o.sam, target: .recording(o.r3), level: .audio)
            }
            defer { f.cleanup() }
            await f.settleAll()
            let summary = try #require(f.copy(f.r, f.o.r1))
            #expect(summary.level == .summary && summary.transcriptData == nil && summary.speakers == nil)
            #expect(!summary.audioInCloud)
            let transcript = try #require(f.copy(f.r, f.o.r2))
            #expect(transcript.level == .transcript && transcript.transcriptData != nil)
            #expect(transcript.speakers?.count == 1)
            #expect(try transcript.transcriptData.map(TranscriptDocument.decode) != nil)
            let audio = try #require(f.copy(f.s, f.o.r3))
            #expect(audio.level == .audio && audio.audioInCloud && audio.audioSHA256 != nil && audio.audioBytes == 4)
            #expect(audio.audioFileName != nil, "the Mac downloads it")
            let ownerRecording = try #require(f.o.a.recording(f.o.r2))
            #expect(transcript.createdAt == SyncMillis.date(millis: SyncMillis.millis(ownerRecording.createdAt)))
            #expect(transcript.duration == ownerRecording.duration)

            // A level drop clears the transcript and the speakers and, below audio, the audio and its file.
            let file = try #require(audio.audioFileName)
            #expect(FileManager.default.fileExists(atPath: f.s.paths.sharedAudioURL(fileName: file).path))
            try f.o.a.store.setShare(personID: f.o.sam, target: .recording(f.o.r2), level: .summary)
            try f.o.a.store.setShare(personID: f.o.sam, target: .recording(f.o.r3), level: .transcript)
            await f.o.a.sync.syncNow()
            await f.settleAll()
            let dropped = try #require(f.copy(f.s, f.o.r2))
            #expect(dropped.level == .summary && dropped.transcriptData == nil && dropped.speakersJSON == nil)
            let noAudio = try #require(f.copy(f.s, f.o.r3))
            #expect(noAudio.level == .transcript && !noAudio.audioInCloud && noAudio.audioFileName == nil)
            #expect(!FileManager.default.fileExists(atPath: f.s.paths.sharedAudioURL(fileName: file).path))
        }

        @Test func desiredKeysNeverIncludeAudioOutsideADownload() async throws {
            let f = try await F.make(level: .audio)
            defer { f.cleanup() }
            await f.settleAll()
            for d in f.devices {
                let fetches = await d.recipientTransport!.fetches
                #expect(!fetches.isEmpty)
                for fetch in fetches where fetch.op != .downloadAudio {
                    #expect(!fetch.keys.contains(ShareKey.audio), "\(d.name) \(fetch.op)")
                    #expect(fetch.keys.contains(ShareKey.transcript))
                }
                for fetch in fetches where fetch.op == .downloadAudio { #expect(fetch.keys.contains(ShareKey.audio)) }
            }
            #expect(await f.s.recipientTransport!.downloads == 2)
        }

        // MARK: Audio

        @Test func macDownloadsEverythingIPhoneThirtyDaysWifiAndDownloadNow() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            // The recordings are 31 days old by the time the recipients accept.
            f.o.clock.advance(31 * 86_400)
            f.s.conditions.network = .metered
            try await f.accept(on: f.r)
            try await f.accept(on: f.s)
            await f.settleAll()
            #expect(f.r.shared.copies().allSatisfy { $0.audioInCloud && $0.audioFileName == nil }, "iPhone: older than 30 days")
            #expect(f.s.shared.copies().allSatisfy { $0.audioFileName == nil }, "Mac: not on Wi-Fi")
            #expect(await f.s.recipientTransport!.downloads == 0)

            f.s.conditions.network = .unmetered
            f.s.shared.pumpDownloads()
            await f.s.shared.drain()
            #expect(f.s.shared.copies().allSatisfy { $0.audioFileName != nil }, "Mac: everything, on Wi-Fi")

            // The iPhone on mobile data: Download Now still downloads, just that one.
            f.r.conditions.network = .metered
            f.r.shared.downloadNow(copyKey: try #require(f.copy(f.r, f.o.r1)).key)
            await f.r.shared.drain()
            #expect(f.copy(f.r, f.o.r1)?.audioFileName != nil)
            #expect(f.copy(f.r, f.o.r2)?.audioFileName == nil)
            #expect(await f.r.recipientTransport!.downloads == 1)
            // A new recording within 30 days, on Wi-Fi: the iPhone downloads it by itself.
            f.r.conditions.network = .unmetered
            let r4 = try f.o.a.record([SyncVoices.karan(40)])
            try f.o.a.store.addTag(f.o.work, toRecordings: [r4])
            await f.o.a.sync.syncNow()
            await f.settleAll()
            #expect(f.copy(f.r, r4)?.audioFileName != nil)
            #expect(f.copy(f.r, f.o.r2)?.audioFileName == nil)
        }

        /// A page orders records by change, not type: an `xa.` that comes before its `xr.` (the copy was renamed after
        /// its audio went up) is kept for it, across pages, and the page's token waits until the copy has it.
        @Test func anAudioRecordBeforeItsCopyIsKeptForIt() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            // Sam accepted on another device already: the owner wrote the audio pointers before the rename.
            await f.o.cloud.acceptShare(participant: F.recipient, owner: OwnerFixture.account, zoneName: f.o.zone)
            f.o.a.sharing.refreshParticipants(personID: f.o.sam)
            await f.o.settleSharing()
            try f.o.a.store.rename(id: f.o.r1, title: "Renamed after its audio")
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            let records = try #require(await f.o.cloud.shareRecords(owner: OwnerFixture.account, zoneName: f.o.zone))
            #expect(records[f.o.xa(f.o.r1)] != nil)
            await f.o.cloud.setSharedPageSize(1)
            f.r.conditions.network = .metered   // no download: only the metadata is checked
            try await f.accept(on: f.r)
            let copy = try #require(f.copy(f.r, f.o.r1))
            #expect(copy.title == "Renamed after its audio")
            #expect(copy.audioInCloud && copy.audioBytes == 4 && copy.audioSHA256 != nil)
            #expect(f.copy(f.r, f.o.r2)?.audioInCloud == true)
        }

        @Test func aCorruptDownloadIsNotKeptAndBacksOff() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.s.conditions.network = .metered
            try await f.accept(on: f.s)
            await f.settleAll()
            #expect(f.s.shared.copies().count == 2 && f.s.shared.copies().allSatisfy { $0.audioFileName == nil })
            await f.o.cloud.corruptNextShareDownload(f.o.r1)
            f.s.conditions.network = .unmetered
            f.s.shared.pumpDownloads()
            await f.s.shared.drain()
            #expect(f.copy(f.s, f.o.r1)?.audioFileName == nil)
            #expect(f.copy(f.s, f.o.r2)?.audioFileName != nil)
            let incoming = try FileManager.default.contentsOfDirectory(atPath: f.s.paths.sharedIncomingDirectory.path)
            #expect(incoming.isEmpty, "nothing left in SharedIncoming")
            // Backed off: not tried again at once; Download Now tries again.
            f.s.shared.pumpDownloads()
            await f.s.shared.drain()
            #expect(f.copy(f.s, f.o.r1)?.audioFileName == nil)
            f.s.shared.downloadNow(copyKey: try #require(f.copy(f.s, f.o.r1)).key)
            await f.s.shared.drain()
            #expect(f.copy(f.s, f.o.r1)?.audioFileName != nil)
        }

        // MARK: Removals on server signals

        enum Withdrawal: CaseIterable { case zoneDeleted, revoked, recordDeleted }

        @Test(arguments: Withdrawal.allCases)
        func withdrawalsRemoveTheCopyAndTheReceivedSummaryOnBothDevices(_ how: Withdrawal) async throws {
            let f = try await F.make(level: .audio, recipientSync: true)
            defer { f.cleanup() }
            await f.settleAll()
            try f.ownSummary(on: f.r, f.o.r1)
            await settle(f.devices, account: F.recipient)
            #expect(f.devices.allSatisfy { f.hasOwnSummary($0, f.o.r1) })
            let file = try #require(f.copy(f.s, f.o.r1)?.audioFileName)

            switch how {
            case .zoneDeleted: await f.o.cloud.deleteShareZone(owner: OwnerFixture.account, zoneName: f.o.zone)
            case .revoked: await f.o.cloud.revoke(owner: OwnerFixture.account, zoneName: f.o.zone, participant: F.recipient)
            case .recordDeleted:
                // The owner untags r1 here: its copy and audio go at once (the owner's own intent).
                try f.o.a.store.removeTag(f.o.work, fromRecordings: [f.o.r1])
                await f.o.a.sync.syncNow()
                await f.o.settleSharing()
            }
            await f.fetch()
            for d in f.devices {
                #expect(f.copy(d, f.o.r1) == nil, "\(d.name)")
                #expect(!f.hasOwnSummary(d, f.o.r1), "\(d.name)")
                if how == .recordDeleted {
                    #expect(f.ids(d) == [f.o.r2], "\(d.name)")
                    #expect(!d.shared.senders().isEmpty)
                } else {
                    #expect(f.ids(d).isEmpty && d.shared.senders().isEmpty, "\(d.name)")
                    #expect(!d.shared.hasSenders)
                }
                #expect(d.shared.recentRemoval?.keys.isEmpty == false)
                #expect(d.shared.recentRemoval?.wholeSender == (how != .recordDeleted))
            }
            #expect(!FileManager.default.fileExists(atPath: f.s.paths.sharedAudioURL(fileName: file).path))
            await settle(f.devices, account: F.recipient)
            expectConverged(f.devices)
        }

        @Test func leaveOnARemovesOnB() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            let sender = try #require(f.r.shared.senders().first)
            // A failed leave changes nothing.
            await f.o.cloud.failNextShare(.leave, with: .networkUnavailable)
            await #expect(throws: ShareTransportError.networkUnavailable) {
                try await f.r.shared.leave(ownerKey: sender.ownerKey, zoneName: sender.zoneName)
            }
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2] && f.hasOwnSummary(f.r, f.o.r1))

            #expect(try await f.r.shared.leave(ownerKey: sender.ownerKey, zoneName: sender.zoneName),
                    "a leave was sent")
            await f.r.shared.drain()
            #expect(f.r.shared.copies().isEmpty && f.r.shared.senders().isEmpty && !f.hasOwnSummary(f.r, f.o.r1))
            #expect(f.r.shared.recentRemoval == nil, "the user's own leave is no server signal: no withdrawal notice")
            // Leaving a sender that has already gone sends nothing and reports so: the views then say nothing.
            let leaves = await f.counting(.leave)
            #expect(try await !f.r.shared.leave(ownerKey: sender.ownerKey, zoneName: sender.zoneName))
            #expect(leaves.value == 0)
            await f.o.cloud.setShareHook(nil)
            // S sees the zone deleted in its own feed. CloudKit gives the user's other devices no way to tell their
            // own leave from the owner's revoke (both are a zone deleted in the shared database), so S reports it as a
            // withdrawal of the whole sender (`sharing-recipient.md` "Leaving"): pinned, so a change is seen.
            #expect(f.ids(f.s) == [f.o.r1, f.o.r2])
            await f.fetch([f.s])
            #expect(f.s.shared.copies().isEmpty && f.s.shared.senders().isEmpty)
            #expect(f.s.shared.recentRemoval?.wholeSender == true)
        }

        /// Stop Receiving with no visible pair yet (nothing fetched on this install) throws rather than reporting a
        /// leave that was never sent.
        @Test func leaveWithNoVisiblePairThrows() async throws {
            let f = try await F.make(accept: false)
            defer { f.cleanup() }
            f.r.shared.scope = nil
            await #expect(throws: ShareTransportError.noAccount) {
                try await f.r.shared.leave(ownerKey: f.ownerKey, zoneName: f.o.zone)
            }
        }

        /// An accept whose fetch fails, with sync off and no sender yet, is fetched again by the backoff (M24 review):
        /// the retry is not gated as a fetch with nothing to fetch for, and a fetch that went through closes the gate.
        @Test func aFailedFetchAfterAnAcceptIsTriedAgainWithSyncOff() async throws {
            let f = try await F.make(accept: false)
            defer { f.cleanup() }
            #expect(!f.r.settings.syncEnabled)
            f.r.shared.retryDelays = [.milliseconds(30)]
            await f.o.cloud.failNextShare(.fetchSharedDatabase, with: .networkUnavailable)
            try await f.r.shared.accept(f.invitation())
            #expect(f.r.shared.senders().isEmpty && !f.r.shared.hasSenders, "the fetch after the accept failed")
            await waitUntil("the backoff's fetch brings Sam") { f.r.shared.hasSenders }
            await f.r.shared.drain()
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2])
            #expect(!f.r.shared.acceptedUnfetched, "a fetch went through")
        }

        /// Stop Receiving while a fetch runs that carries the owner's revoke (M24 review): the leave waits for it, sees
        /// the sender gone, sends nothing and reports so; the withdrawal keeps its own notice.
        @Test func aLeaveWaitingForAFetchThatWithdrawsTheSenderSendsNothing() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            let sender = try #require(f.r.shared.senders().first)
            await f.o.cloud.revoke(owner: OwnerFixture.account, zoneName: f.o.zone, participant: F.recipient)
            let gate = DownloadGate()
            let leaves = OpCounter()
            await f.o.cloud.setShareHook { op, _ in
                if op == .fetchSharedDatabase { await gate.arriveAndWait() }
                if op == .leave { leaves.bump() }
            }
            f.r.shared.requestFetch()
            await waitUntil("the fetch in flight") { await gate.arrived > 0 }
            let leave = Task { try await f.r.shared.leave(ownerKey: sender.ownerKey, zoneName: sender.zoneName) }
            await waitUntil("the leave waits for the fetch") { f.r.shared.leaving }
            #expect(f.r.shared.senders().count == 1, "the sender was still here when Stop Receiving was chosen")
            await gate.open()
            #expect(try await !leave.value, "no leave was sent, so the views say nothing")
            await f.r.shared.drain()
            await f.o.cloud.setShareHook(nil)
            #expect(leaves.value == 0)
            #expect(f.r.shared.senders().isEmpty && f.r.shared.copies().isEmpty)
            #expect(f.r.shared.recentRemoval?.wholeSender == true, "the owner's withdrawal keeps its notice")
        }

        /// Stop Receiving while a fetch runs that finds another account signed in (M24 review): the leave sends
        /// nothing and throws, and the old pair's copies and own summaries stay, with the share still accepted (a leave
        /// sent as the new account would count a missing zone as gone, and the old pair's copies would go with no
        /// server signal).
        @Test func aLeaveWaitingForAFetchThatSwitchesAccountLeavesNothing() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            let sender = try #require(f.r.shared.senders().first)
            let transport = try #require(f.r.recipientTransport)
            let gate = DownloadGate()
            await transport.setAccountReadHook { await gate.arriveAndWait() }
            let leaves = await f.counting(.leave)
            f.r.shared.requestFetch()
            await waitUntil("the fetch reads the account") { await gate.arrived > 0 }
            let leave = Task { try await f.r.shared.leave(ownerKey: sender.ownerKey, zoneName: sender.zoneName) }
            await waitUntil("the leave waits for the fetch") { f.r.shared.leaving }
            await transport.signIn("other-account")
            await gate.open()
            await #expect(throws: ShareTransportError.noAccount) { try await leave.value }
            await f.r.shared.drain()
            await transport.setAccountReadHook(nil)
            await f.o.cloud.setShareHook(nil)
            #expect(leaves.value == 0, "no leave went to either account")
            await transport.signIn(F.recipient)
            #expect(f.allCopies(f.r).count == 2 && f.hasOwnSummary(f.r, f.o.r1), "the old pair's copies are kept")
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2] && !f.r.shared.senders().isEmpty, "the share is still accepted")
        }

        /// The lists are built once per change (M24 review): a redraw that changes no copy reads the kept lists, and
        /// any change (a seen mark, a fetch) builds them again.
        @Test func theListsAreBuiltOncePerChange() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            let first = f.r.shared.sections()
            let builds = f.r.shared.listBuilds
            #expect(first.flatMap(\.items).count == 2)
            _ = f.r.shared.sections()
            _ = f.r.shared.hasUnseen
            #expect(f.r.shared.listBuilds == builds, "no change, no rebuild")
            // Final review: a fetch that brings nothing (the 60 s check, a push, Sync Now) bumps `revision`, which the
            // views follow, but builds nothing, so no shared transcript is decoded.
            let revision = f.r.shared.revision
            for _ in 0..<3 {
                await f.r.shared.fetchNow()
                await f.r.shared.drain()
            }
            #expect(f.r.shared.revision > revision)
            _ = f.r.shared.sections()
            _ = f.r.shared.hasUnseen
            #expect(f.r.shared.listBuilds == builds, "a quiet fetch rebuilds nothing")
            let key = try #require(first.first?.items.first?.key)
            f.r.shared.markSeen(key: key)
            let after = f.r.shared.sections()
            #expect(f.r.shared.listBuilds == builds + 1)
            #expect(after.flatMap(\.items).first { $0.key == key }?.isUnseen == false)
            #expect(f.r.shared.hasUnseen, "the other item is still unseen")
            try f.o.a.store.rename(id: f.o.r2, title: "Renamed for the list")
            await f.o.a.sync.syncNow()
            await f.settleAll()
            #expect(f.r.shared.sections().flatMap(\.items).contains { $0.title == "Renamed for the list" })
        }

        /// Opening an item (M24) marks its copies seen once; a second open changes nothing and redraws nothing.
        @Test func openingAnItemMarksItSeen() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            let copies = f.r.shared.copies()
            #expect(copies.count == 2 && copies.allSatisfy(\.isUnseen))
            let first = try #require(copies.first)
            // The same owner recording through a second zone of Sam's (a second person of Sam's naming this account),
            // and in another account's pair: the list folds the first two into one item.
            let store = try #require(f.r.recipientStore)
            let visible = try #require(f.r.shared.scope)
            let hiddenPair = SharingScope(accountHash: "another-account", environment: visible.environment)
            func addCopy(_ scope: SharingScope, zone: String) throws -> String {
                try store.updateCopy(scope, ownerKey: first.ownerKey, zoneName: zone, recordingID: first.recordingID,
                                     level: .summary, createdAt: first.createdAt, duration: first.duration,
                                     contentHash: "second") { _ in }
            }
            let secondZone = try addCopy(visible, zone: "Share-22222222-2222-4222-8222-222222222222")
            let hidden = try addCopy(hiddenPair, zone: first.zoneName)
            let before = f.r.shared.revision
            f.r.shared.markSeen(key: first.key)
            #expect(f.r.shared.copy(key: first.key)?.isUnseen == false && f.r.shared.revision > before)
            #expect(f.r.shared.copy(key: secondZone)?.isUnseen == false, "every copy of that owner recording")
            #expect(try store.copy(key: hidden)?.isUnseen == true, "another pair's copy stays unseen")
            #expect(f.r.shared.copies().filter(\.isUnseen).count == 1, "only that recording's copies")
            let again = f.r.shared.revision
            f.r.shared.markSeen(key: first.key)
            #expect(f.r.shared.revision == again, "nothing changed, so nothing redraws")
            // The owner changes that recording (a rename re-applies its copy): it stays seen, with the new title.
            try f.o.a.store.rename(id: first.recordingID, title: "Renamed after it was opened")
            await f.o.a.sync.syncNow()
            await f.settleAll()
            let renamed = try #require(f.r.shared.copy(key: first.key))
            #expect(renamed.title == "Renamed after it was opened")
            #expect(!renamed.isUnseen, "an update of a copy already opened is not new again")
        }

        // MARK: Accounts and environments

        @Test func signOutKeepsCopies() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            await f.r.recipientTransport!.signOut()
            await f.o.cloud.deleteShareZone(owner: OwnerFixture.account, zoneName: f.o.zone)
            await f.fetch([f.r])
            #expect(f.r.shared.signedOut)
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2], "the last account's copies stay visible")
            // After a relaunch, still signed out: the same copies show. The new transport is signed out before the
            // launch's fetch can read the account.
            await f.r.relaunch()
            try f.r.startSharedWithMe(launch: false)
            await f.r.recipientTransport!.signOut()
            f.r.shared.launched()
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2])
            // Signed in again: the deletion is applied.
            await f.r.recipientTransport!.signIn(F.recipient)
            await f.fetch([f.r])
            #expect(!f.r.shared.signedOut && f.r.shared.copies().isEmpty)
        }

        @Test func anAccountSwitchHidesAndBackShows() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            await f.r.recipientTransport!.signIn("other-account")
            await f.fetch([f.r])
            #expect(f.r.shared.copies().isEmpty && f.r.shared.senders().isEmpty && !f.r.shared.hasSenders)
            #expect(f.allCopies(f.r).count == 2, "hidden, never deleted")
            await f.r.recipientTransport!.signIn(F.recipient)
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2])
        }

        @Test func anEnvironmentChangeHidesAndNeverDeletes() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            let fetches = await f.counting(.fetchSharedDatabase)
            f.r.environment = "Production"
            await f.fetch([f.r])
            #expect(f.r.shared.scope == SharingScope(accountHash: F.recipient, environment: "Production"))
            #expect(f.r.shared.copies().isEmpty)
            #expect(fetches.value == 0, "sync off and no sender in this environment: iCloud is not asked")
            #expect(f.allCopies(f.r).count == 2)
            f.r.environment = nil
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2])
            await f.o.cloud.setShareHook(nil)
        }

        // MARK: Probes and from-nil fetches

        @Test func anExpiredTokenWithAnAbsentZoneIsProbed() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            let cursor = try #require(try f.r.recipientStore!.sharedDatabaseToken(f.scope))
            await f.o.cloud.expireSharedTokens(account: F.recipient)
            await f.o.cloud.revoke(owner: OwnerFixture.account, zoneName: f.o.zone, participant: F.recipient)
            let probes = await f.counting(.probe)
            await f.fetch([f.r])
            #expect(probes.value == 1, "the sender the from-nil listing left out is probed once")
            #expect(f.r.shared.copies().isEmpty && !f.hasOwnSummary(f.r, f.o.r1))
            #expect(try f.r.recipientStore!.sharedDatabaseToken(f.scope).map { $0 != cursor } == true,
                    "every probe settled: a new cursor is saved")
            await f.o.cloud.setShareHook(nil)
        }

        @Test func aShareWithdrawnWhileTheTokenWasStaleIsRemovedAfterTheProbe() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            let cursor = try #require(try f.r.recipientStore!.sharedDatabaseToken(f.scope))
            await f.o.cloud.expireSharedTokens(account: F.recipient)
            await f.o.cloud.stopSharing(owner: OwnerFixture.account, zoneName: f.o.zone)
            // The probe cannot tell: nothing goes, and the cursor is not saved.
            await f.o.cloud.failNextShare(.probe, with: .networkUnavailable)
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2] && f.hasOwnSummary(f.r, f.o.r1))
            #expect(try f.r.recipientStore!.sharedDatabaseToken(f.scope) == cursor, "the cursor is not saved")
            // The network down: nothing goes either.
            await f.o.cloud.setNetworkDown(true)
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2] && f.hasOwnSummary(f.r, f.o.r1))
            #expect(try f.r.recipientStore!.sharedDatabaseToken(f.scope) == cursor, "the cursor is not saved")
            // Next time the probe says gone: the copies and the received summary go, and the cursor is saved.
            await f.o.cloud.setNetworkDown(false)
            await f.fetch([f.r])
            #expect(f.r.shared.copies().isEmpty && !f.hasOwnSummary(f.r, f.o.r1))
            #expect(try f.r.recipientStore!.sharedDatabaseToken(f.scope).map { $0 != cursor } == true)
        }

        @Test func aCompleteFromNilFetchRemovesWithdrawnRecords() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            // r1 leaves the share while R's tokens are stale: the zone fetch from nil lists only r2.
            await f.o.cloud.expireSharedTokens(account: F.recipient)
            try f.o.a.store.removeTag(f.o.work, fromRecordings: [f.o.r1])
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r2])
            #expect(!f.hasOwnSummary(f.r, f.o.r1))
            #expect(f.r.shared.recentRemoval?.wholeSender == false)
        }

        @Test func aPartialFromNilFetchRemovesNothing() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            await f.o.cloud.setSharedPageSize(1)
            await f.o.cloud.expireSharedTokens(account: F.recipient)
            try f.o.a.store.removeTag(f.o.work, fromRecordings: [f.o.r1])
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            // The second page of the zone fetch fails.
            await failSecondZonePage(f)
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2], "a partial from-nil fetch is not the server's truth")
            #expect(f.hasOwnSummary(f.r, f.o.r1))
            await f.o.cloud.setShareHook(nil)
        }

        @Test func anInterruptedFromNilZoneFetchStartsFromNilAgain() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            await f.o.cloud.setSharedPageSize(1)
            await f.o.cloud.expireSharedTokens(account: F.recipient)
            try f.o.a.store.removeTag(f.o.work, fromRecordings: [f.o.r1])
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            await failSecondZonePage(f)
            let pages = await f.r.recipientTransport!.fetches.filter { $0.op == .fetchSharedZone }.count
            await f.fetch([f.r])
            #expect(await f.r.recipientTransport!.fetches.filter { $0.op == .fetchSharedZone }.count == pages + 3,
                    "expired, a first page from nil, then the failed one")
            let sender = try #require(f.r.shared.senders().first)
            #expect(sender.token == nil, "no token is saved before the last page of a fetch from nil")
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2])
            // A relaunch, then a fetch that goes through: from nil again, complete, so r1 goes.
            await f.o.cloud.setShareHook(nil)
            await f.r.relaunch()
            try f.r.startSharedWithMe()
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r2])
            #expect(f.r.shared.senders().first?.token != nil)
        }

        /// The third `fetchSharedZone` request from now on fails: the first meets the expired token, the second is
        /// the first page from nil (applied), the third (the second page) fails, mid-fetch.
        func failSecondZonePage(_ f: F) async {
            let calls = Mutex(0)
            let cloud = f.o.cloud
            await cloud.setShareHook { op, _ in
                guard op == .fetchSharedZone else { return }
                let n = calls.withLock { c -> Int in c += 1; return c }
                if n == 2 { await cloud.failNextShare(.fetchSharedZone, with: .networkUnavailable) }
            }
        }

        /// `.zoneMissing` thrown here is a defensive case only: the real transport returns a missing zone as a result
        /// (`SharedZoneFetchResult.zoneMissing`), covered by `aMissingZoneIsRemovedOnlyWhenTheProbeSaysGone`.
        @Test(arguments: [ShareTransportError.networkUnavailable, .permissionFailure, .noAccount,
                          .retryable(retryAfter: 30), .zoneMissing])
        func transientErrorsNeverRemove(_ error: ShareTransportError) async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            for op in [FakeCloud.ShareOp.fetchSharedDatabase, .fetchSharedZone] {
                // A zone fetch only runs when the zone changed.
                try f.o.a.store.rename(id: f.o.r1, title: "Renamed \(op)")
                await f.o.a.sync.syncNow()
                await f.o.settleSharing()
                await f.o.cloud.failNextShare(op, with: error)
                await f.fetch([f.r])
                #expect(f.ids(f.r) == [f.o.r1, f.o.r2], "\(op) \(error)")
                #expect(f.hasOwnSummary(f.r, f.o.r1))
                #expect(!f.r.shared.senders().isEmpty)
            }
            // With the next fetch the rename arrives.
            await f.fetch([f.r])
            #expect(f.copy(f.r, f.o.r1)?.title == "Renamed fetchSharedZone")
        }

        @Test func aNewerSvKeepsTheOldCopyAndABadHashIsNotApplied() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            let old = try #require(f.copy(f.r, f.o.r1))
            let oldHash = old.contentHash, oldTitle = old.title
            // A later build's copy: sv 2.
            await f.o.cloud.injectShareRecord(owner: OwnerFixture.account, zoneName: f.o.zone, name: f.o.xr(f.o.r1),
                                              type: ShareRecordType.recording.rawValue,
                                              fields: [ShareKey.sv: .int(2), ShareKey.title: .string("From a later build")])
            await f.fetch([f.r])
            let newer = try #require(f.copy(f.r, f.o.r1))
            #expect(newer.newerFormat && newer.title == oldTitle && newer.contentHash == oldHash)
            #expect(newer.transcriptData != nil)
            let tokenBefore = try #require(f.r.shared.senders().first?.token)
            // Back to sv 1 with a hash that does not match: kept as it was, and read again at the next fetch.
            await f.o.cloud.injectShareRecord(owner: OwnerFixture.account, zoneName: f.o.zone, name: f.o.xr(f.o.r1),
                                              type: ShareRecordType.recording.rawValue,
                                              fields: [ShareKey.sv: .int(1), ShareKey.contentHash: .string("nonsense")])
            let zonePages = await f.counting(.fetchSharedZone)
            await f.fetch([f.r])
            #expect(f.copy(f.r, f.o.r1)?.title == oldTitle)
            #expect(f.r.shared.senders().first?.token == tokenBefore, "a mismatched page's token is never saved")
            #expect(zonePages.value == 1)
            await f.fetch([f.r])
            #expect(f.r.shared.senders().first?.token == tokenBefore, "the page is read again, its token never saved")
            #expect(zonePages.value == 2, "the zone is fetched again from the token before the mismatched page")
            await f.o.cloud.setShareHook(nil)
            // The owner writes it again properly: applied.
            try f.o.a.store.rename(id: f.o.r1, title: "Fixed")
            await f.o.a.sync.syncNow()
            await f.settleAll()
            let fixed = try #require(f.copy(f.r, f.o.r1))
            #expect(fixed.title == "Fixed" && !fixed.newerFormat)
        }

        // MARK: The sharing test (temporary, `sharing-status.md` 2026-12-05)

        /// The sharing test's `probe.pointer`, a `ShareInfo` whose hash never matches, in the sender's zone: it never
        /// changes the sender's name, never counts as a mismatch (the page's token is saved), and neither it nor its
        /// deletion removes or changes a copy, from a token or from nil.
        @Test func theSharingTestPointerIsIgnored() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            let before = f.r.shared.copies().map(\.contentHash).sorted()
            let tokenBefore = try #require(f.r.shared.senders().first?.token)
            await f.o.cloud.injectShareRecord(owner: OwnerFixture.account, zoneName: f.o.zone, name: "probe.pointer",
                                              type: ShareRecordType.info.rawValue,
                                              fields: [ShareKey.senderName: .string("{\"items\":[],\"v\":1}"),
                                                       ShareKey.contentHash: .string("probe"),
                                                       ShareKey.writer: .string("probe"), ShareKey.pv: .int(1),
                                                       ShareKey.sv: .int(1)])
            let zonePages = await f.counting(.fetchSharedZone)
            await f.fetch([f.r])
            #expect(f.r.shared.senders().map(\.senderName) == ["Liam"])
            let tokenAfter = try #require(f.r.shared.senders().first?.token)
            #expect(tokenAfter != tokenBefore, "the page with the pointer was applied and its token saved")
            #expect(f.r.shared.copies().map(\.contentHash).sorted() == before)
            await f.fetch([f.r])
            #expect(zonePages.value == 1, "read once, never again for a mismatch")
            #expect(f.r.shared.senders().first?.token == tokenAfter)
            await f.o.cloud.setShareHook(nil)

            // From nil (tokens expired): the complete listing keeps every copy and the name.
            await f.o.cloud.expireSharedTokens(account: F.recipient)
            await f.fetch([f.r])
            #expect(f.r.shared.senders().map(\.senderName) == ["Liam"])
            #expect(f.r.shared.copies().map(\.contentHash).sorted() == before)

            // The test's clean-up deletes it: nothing is removed.
            await f.o.cloud.injectShareDelete(owner: OwnerFixture.account, zoneName: f.o.zone, name: "probe.pointer")
            await f.fetch()
            for d in f.devices {
                #expect(d.shared.copies().map(\.contentHash).sorted() == before, "\(d.name)")
                #expect(d.shared.senders().map(\.senderName) == ["Liam"], "\(d.name)")
                #expect(d.shared.takeRemovals().isEmpty, "\(d.name)")
            }
        }

        /// A zone that is not a `Share-` zone in the shared database (the sharing test's `Probe-Audio`, whose
        /// record-level shares the test accepts) is never fetched, probed, made a sender or removed.
        @Test func aZoneThatIsNotAShareZoneIsNeverFetched() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            let probeZone = "Probe-Audio"
            let transport = try #require(f.o.a.shareTransport)
            try await transport.ensureZone(probeZone)
            _ = try await transport.ensureZoneShare(probeZone)
            await f.o.cloud.injectShareRecord(owner: OwnerFixture.account, zoneName: probeZone, name: "probe.uid.1",
                                              type: ShareRecordType.audio.rawValue, fields: [ShareKey.sv: .int(1)])
            await f.o.cloud.invite(owner: OwnerFixture.account, zoneName: probeZone, participant: F.recipient)
            await f.o.cloud.acceptShare(participant: F.recipient, owner: OwnerFixture.account, zoneName: probeZone)
            #expect(await f.o.cloud.sharedZones(account: F.recipient).map(\.zoneName).contains(probeZone),
                    "the fake's shared database lists it, as CloudKit's would")
            let touched = Mutex(0)
            await f.o.cloud.setShareHook { _, zone in if zone == probeZone { touched.withLock { $0 += 1 } } }
            let copies = f.r.shared.copies().map(\.contentHash).sorted()
            await f.fetch([f.r])
            // From nil too: the from-nil listing names it, and it is still left out.
            await f.o.cloud.expireSharedTokens(account: F.recipient)
            await f.fetch([f.r])
            await f.o.cloud.deleteShareZone(owner: OwnerFixture.account, zoneName: probeZone)
            await f.fetch([f.r])
            await f.o.cloud.setShareHook(nil)
            #expect(touched.withLock { $0 } == 0, "no request ever named the zone")
            #expect(f.r.shared.senders().map(\.zoneName) == [f.o.zone])
            #expect(f.r.shared.copies().map(\.contentHash).sorted() == copies)
            #expect(f.r.shared.takeRemovals().isEmpty)
        }

        // MARK: Gates

        @Test func noSharedFetchWithSyncOffAndNoSenders() async throws {
            let f = try await F.make(accept: false)
            defer { f.cleanup() }
            let fetches = await f.counting(.fetchSharedDatabase)
            let subscribes = await f.counting(.subscribe)
            await f.fetch()
            f.r.shared.setForeground(true)
            await f.r.shared.drain()
            f.r.shared.setForeground(false)
            #expect(fetches.value == 0 && subscribes.value == 0)
            #expect(f.r.shared.databaseFetches == 0 && f.r.shared.gatedFetches > 0)
            for d in f.devices {
                #expect(await d.recipientTransport!.accountReads == 0, "\(d.name): not even the account is read")
                #expect(d.shared.scope == nil)
            }
            // Sync on: fetches run (and find the shares this account accepted elsewhere, none here).
            await f.r.sync.enable()
            await f.fetch([f.r])
            #expect(f.r.shared.databaseFetches == 1)
            await f.o.cloud.setShareHook(nil)
        }

        @Test func syncOffLeavesTheRecipient() async throws {
            let f = try await F.make(recipientSync: true)
            defer { f.cleanup() }
            try await f.r.sync.disable(removeCloudCopy: false)
            try f.o.a.store.rename(id: f.o.r1, title: "After sync off")
            await f.o.a.sync.syncNow()
            await f.settleAll()
            #expect(f.copy(f.r, f.o.r1)?.title == "After sync off", "a sender keeps the fetches going with sync off")
            #expect(f.r.shared.hasSenders)
        }

        // MARK: Review fixes (M21)

        /// Audio sync and the recipient share one `DeviceConditions`: the recipient's handler is added beside audio
        /// sync's, never in its place, so a network change still starts a waiting audio upload.
        @Test func audioSyncStillHearsNetworkChangesBesideTheRecipient() async throws {
            let cloud = FakeCloud()
            let clock = TestClock()
            await cloud.setNow { clock.date }
            let a = try FakeDevice("A", cloud: cloud, channel: CaptureChannel.iphone, clock: clock, audio: true,
                                   platform: .iPhone)
            defer { a.cleanup() }
            a.conditions.network = .metered
            let id = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            try await a.startSharedWithMe().drain()
            #expect(await a.transfer?.uploads == 0)
            a.conditions.network = .unmetered
            a.conditions.change()
            await waitUntil("the upload") { Set(await cloud.audio(account: "account-1").keys) == [id] }
        }

        /// An `xa.` paged before the `xr.` that raises its copy to the audio level waits for it, as one before its copy
        /// does, so the copy's audio shows.
        @Test func anAudioRecordBeforeTheRecordThatRaisesItsLevelIsKeptForIt() async throws {
            let f = try await F.make(level: .transcript)
            defer { f.cleanup() }
            f.r.conditions.network = .metered   // no download: only the metadata is checked
            #expect(f.copy(f.r, f.o.r1)?.level == .transcript)
            // The owner raises the level (`xr.` rewritten, then `xa.` uploaded), then renames r1, so r1's `xr.`
            // changes after its `xa.`.
            try f.o.a.store.setShare(personID: f.o.sam, target: .tag(f.o.work), level: .audio)
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            try f.o.a.store.rename(id: f.o.r1, title: "Renamed after its audio")
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            await f.o.cloud.setSharedPageSize(1)
            await f.fetch([f.r])
            let copy = try #require(f.copy(f.r, f.o.r1))
            #expect(copy.level == .audio && copy.title == "Renamed after its audio")
            #expect(copy.audioInCloud && copy.audioSHA256 != nil, "the early xa. was kept for the raising xr.")
            #expect(f.copy(f.r, f.o.r2)?.audioInCloud == true)
            #expect(f.r.shared.senders().first?.token != nil)
        }

        /// A failed save of the shared-database subscription is tried again at the next fetch.
        @Test func aFailedSubscriptionIsTriedAgain() async throws {
            let f = try await F.make(accept: false)
            defer { f.cleanup() }
            await f.o.cloud.failNextShare(.subscribe, with: .networkUnavailable)
            try await f.accept(on: f.r)
            #expect(await f.o.cloud.sharedSubscriptions(account: F.recipient) == 0)
            await f.fetch([f.r])
            #expect(await f.o.cloud.sharedSubscriptions(account: F.recipient) == 1)
            await f.fetch([f.r])
            #expect(await f.o.cloud.sharedSubscriptions(account: F.recipient) == 1, "once saved, once per launch")
        }

        /// The account changes mid-fetch, between the shared database's fetch and the probe: nothing of the previous
        /// account is removed, and the next fetch reads the new account.
        @Test func anAccountSwitchMidFetchRemovesNothing() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            await f.o.cloud.expireSharedTokens(account: F.recipient)
            let transport = try #require(f.r.recipientTransport)
            let switched = Mutex(false)
            await f.o.cloud.setShareHook { op, _ in
                guard op == .fetchSharedDatabase, !switched.withLock({ s in defer { s = true }; return s }) else { return }
                await transport.signIn("other-account")
            }
            await f.fetch([f.r])
            await f.o.cloud.setShareHook(nil)
            #expect(f.allCopies(f.r).count == 2, "the previous account's copies are kept")
            #expect(f.hasOwnSummary(f.r, f.o.r1))
            #expect(f.r.shared.scope?.accountHash == "other-account", "the fetch after it read the new account")
            await transport.signIn(F.recipient)
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2] && f.hasOwnSummary(f.r, f.o.r1))
        }

        /// The account switches after the first page of a multi-page zone fetch: the next page, as the new account,
        /// gets `zoneMissing` and its probe says `.gone`, but the account read before that removal stops it.
        @Test func anAccountSwitchDuringAZoneFetchRemovesNothing() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            try f.o.a.store.rename(id: f.o.r1, title: "Renamed one")
            try f.o.a.store.rename(id: f.o.r2, title: "Renamed two")
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            await f.o.cloud.setSharedPageSize(1)
            let cursor = try f.r.recipientStore!.sharedDatabaseToken(f.scope)
            let transport = try #require(f.r.recipientTransport)
            let switched = Mutex(false)
            await f.o.cloud.setShareHook { op, _ in
                guard op == .fetchSharedZone, !switched.withLock({ s in defer { s = true }; return s }) else { return }
                await transport.signIn("other-account")
            }
            await f.r.shared.fetchNow()
            await f.o.cloud.setShareHook(nil)
            await transport.signIn(F.recipient)
            #expect(f.allCopies(f.r).count == 2, "the previous account's copies are kept")
            #expect(f.hasOwnSummary(f.r, f.o.r1))
            #expect(!(try f.r.recipientStore!.senders(f.scope)).isEmpty && f.r.shared.recentRemoval == nil)
            #expect(try f.r.recipientStore!.sharedDatabaseToken(f.scope) == cursor, "the cursor is not saved")
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2] && f.hasOwnSummary(f.r, f.o.r1))
            #expect(f.copy(f.r, f.o.r1)?.title == "Renamed one" && f.copy(f.r, f.o.r2)?.title == "Renamed two")
        }

        /// A page fetched just before an account switch carries a deletion: it is not applied (the page's own account
        /// read), and the next fetch as that account applies it.
        @Test func aRemovingPageAfterAnAccountSwitchIsNotApplied() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r2)
            try f.o.a.store.removeTag(f.o.work, fromRecordings: [f.o.r2])
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            let cursor = try f.r.recipientStore!.sharedDatabaseToken(f.scope)
            let transport = try #require(f.r.recipientTransport)
            let switched = Mutex(false)
            await f.o.cloud.setShareHook { op, _ in
                guard op == .fetchSharedZone, !switched.withLock({ s in defer { s = true }; return s }) else { return }
                await transport.signIn("other-account")
            }
            await f.r.shared.fetchNow()
            await f.o.cloud.setShareHook(nil)
            await transport.signIn(F.recipient)
            #expect(f.allCopies(f.r).count == 2, "the deletion is not applied")
            #expect(f.hasOwnSummary(f.r, f.o.r2) && f.r.shared.recentRemoval == nil)
            #expect(try f.r.recipientStore!.sharedDatabaseToken(f.scope) == cursor)
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r1] && !f.hasOwnSummary(f.r, f.o.r2), "applied as the right account")
        }

        /// A from-nil listing leaves out a revoked zone and its probe says `.gone`, but the account switched after
        /// the probe: nothing is removed until a fetch as that account probes again.
        @Test func anAccountSwitchAfterTheDatabaseProbeRemovesNothing() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            await f.o.cloud.revoke(owner: OwnerFixture.account, zoneName: f.o.zone, participant: F.recipient)
            await f.o.cloud.expireSharedTokens(account: F.recipient)
            let transport = try #require(f.r.recipientTransport)
            let switched = Mutex(false)
            await f.o.cloud.setShareHook { op, _ in
                guard op == .probe, !switched.withLock({ s in defer { s = true }; return s }) else { return }
                await transport.signIn("other-account")
            }
            await f.r.shared.fetchNow()
            await f.o.cloud.setShareHook(nil)
            #expect(switched.withLock { $0 }, "the probe ran")
            await transport.signIn(F.recipient)
            #expect(f.allCopies(f.r).count == 2 && f.hasOwnSummary(f.r, f.o.r1), "nothing removed")
            #expect(!(try f.r.recipientStore!.senders(f.scope)).isEmpty)
            await f.fetch([f.r])
            #expect(f.ids(f.r).isEmpty && !f.hasOwnSummary(f.r, f.o.r1), "removed as the right account")
        }

        enum MissingProbe: CaseIterable { case present, unknown }

        /// A zone fetch that answers `.zoneMissing` (as a result, as the real transport does) removes nothing unless a
        /// probe says `.gone`; the cursors stay where they were.
        @Test(arguments: MissingProbe.allCases)
        func aMissingZoneIsKeptUnlessTheProbeSaysGone(_ probe: MissingProbe) async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            try f.o.a.store.rename(id: f.o.r1, title: "Renamed")
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            let cursor = try f.r.recipientStore!.sharedDatabaseToken(f.scope)
            let token = f.r.shared.senders().first?.token
            await f.o.cloud.reportNextSharedZoneMissing(owner: OwnerFixture.account, zoneName: f.o.zone)
            if probe == .unknown { await f.o.cloud.failNextShare(.probe, with: .networkUnavailable) }
            await f.fetch([f.r])
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2] && f.hasOwnSummary(f.r, f.o.r1))
            #expect(!f.r.shared.senders().isEmpty && f.r.shared.recentRemoval == nil)
            #expect(try f.r.recipientStore!.sharedDatabaseToken(f.scope) == cursor, "the cursor is not saved")
            #expect(f.r.shared.senders().first?.token == token)
            #expect(f.copy(f.r, f.o.r1)?.title != "Renamed")
            // The next fetch goes through.
            await f.fetch([f.r])
            #expect(f.copy(f.r, f.o.r1)?.title == "Renamed")
        }

        @Test func aMissingZoneIsRemovedOnlyWhenTheProbeSaysGone() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            try f.o.a.store.rename(id: f.o.r1, title: "Renamed")
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            // Sam is removed after R's shared-database fetch listed the zone as changed, so the zone fetch meets it
            // missing, and the probe confirms it.
            let cloud = f.o.cloud, zone = f.o.zone
            let done = Mutex(false)
            await cloud.setShareHook { op, _ in
                guard op == .fetchSharedDatabase, !done.withLock({ d in defer { d = true }; return d }) else { return }
                await cloud.revoke(owner: OwnerFixture.account, zoneName: zone, participant: F.recipient)
            }
            await f.fetch([f.r])
            await cloud.setShareHook(nil)
            #expect(f.r.shared.copies().isEmpty && f.r.shared.senders().isEmpty)
            #expect(!f.hasOwnSummary(f.r, f.o.r1))
            #expect(f.r.shared.recentRemoval?.wholeSender == true)
        }

        /// What the shared database's deletion reasons do: `deleted` and `purged` remove; an encrypted data reset and a
        /// reason this build does not know remove nothing, and the zone is fetched again from nil.
        @Test(arguments: [SharedZoneDeletionReason.deleted, .purged, .encryptedDataReset, .unknown])
        func deletionReasons(_ reason: SharedZoneDeletionReason) async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.ownSummary(on: f.r, f.o.r1)
            let store = try #require(f.r.recipientStore)
            let scope = f.scope
            let tokenAtZoneFetch = Mutex<[Bool]>([])
            await f.o.cloud.setShareHook { op, _ in
                guard op == .fetchSharedZone else { return }
                let isNil = await MainActor.run { ((try? store.senders(scope))?.first?.token) == nil }
                tokenAtZoneFetch.withLock { $0.append(isNil) }
            }
            await f.o.cloud.reportSharedZoneDeleted(account: F.recipient, owner: OwnerFixture.account,
                                                    zoneName: f.o.zone, reason: reason)
            await f.fetch([f.r])
            await f.o.cloud.setShareHook(nil)
            if reason == .deleted || reason == .purged {   // spelt out: never read from `removes` itself
                #expect(f.r.shared.copies().isEmpty && f.r.shared.senders().isEmpty)
                #expect(!f.hasOwnSummary(f.r, f.o.r1))
            } else {
                #expect(f.ids(f.r) == [f.o.r1, f.o.r2] && f.hasOwnSummary(f.r, f.o.r1))
                #expect(tokenAtZoneFetch.withLock { $0 } == [true], "the zone is fetched again, from nil")
                #expect(f.r.shared.senders().first?.token != nil, "and complete")
                #expect(f.r.shared.recentRemoval == nil)
            }
        }

        /// Automatic downloads wait while busy, in Low Power Mode and with too little room; Download Now does not wait
        /// for the first two.
        @Test func automaticDownloadsWaitDownloadNowDoesNot() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.s.conditions.network = .metered
            try await f.accept(on: f.s)
            await f.pointersAfterAccept([f.s])
            #expect(f.s.shared.copies().count == 2 && f.s.shared.copies().allSatisfy { $0.audioFileName == nil })
            f.s.conditions.network = .unmetered
            func pump() async {
                f.s.shared.pumpDownloads()
                await f.s.shared.drain()
            }
            var busy = true
            f.s.shared.isBusy = { busy }
            await pump()
            #expect(await f.s.recipientTransport!.downloads == 0, "not while recording or processing")
            f.s.shared.downloadNow(copyKey: try #require(f.copy(f.s, f.o.r1)).key)
            await f.s.shared.drain()
            #expect(f.copy(f.s, f.o.r1)?.audioFileName != nil, "Download Now does not wait while busy")
            busy = false
            f.s.conditions.lowPowerMode = true
            await pump()
            #expect(f.copy(f.s, f.o.r2)?.audioFileName == nil, "not in Low Power Mode")
            f.s.conditions.lowPowerMode = false
            f.s.conditions.free = 1_000
            await pump()
            #expect(f.copy(f.s, f.o.r2)?.audioFileName == nil, "not without room")
            f.s.conditions.free = nil
            await pump()
            #expect(f.copy(f.s, f.o.r2)?.audioFileName != nil)
            #expect(await f.s.recipientTransport!.downloads == 2)
        }

        @Test func theIPhoneDownloadsByItselfOnlyInFront() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            var front = false
            f.r.conditions.network = .metered
            try await f.accept(on: f.r)
            await f.pointersAfterAccept([f.r])
            f.r.shared.isInFront = { front }
            f.r.conditions.network = .unmetered
            f.r.shared.pumpDownloads()
            await f.r.shared.drain()
            #expect(await f.r.recipientTransport!.downloads == 0, "not out of the front")
            // Download Now out of the front waits too (nothing would hold background time for it), still asked.
            let key = try #require(f.copy(f.r, f.o.r1)).key
            f.r.shared.downloadNow(copyKey: key)
            await f.r.shared.drain()
            await f.r.shared.fetchNow()
            await f.r.shared.drain()
            #expect(await f.r.recipientTransport!.downloads == 0, "Download Now waits for the front")
            #expect(f.r.shared.askedDownloads == [key])
            front = true
            f.r.shared.pumpDownloads()
            await f.r.shared.drain()
            #expect(f.r.shared.copies().allSatisfy { $0.audioFileName != nil })
            #expect(f.r.shared.askedDownloads.isEmpty)
        }

        /// The copy's audio changed while its file came: the file is not kept.
        @Test func aCopyChangedWhileDownloadingKeepsNoFile() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.s.conditions.network = .metered
            try await f.accept(on: f.s)
            await f.pointersAfterAccept([f.s])
            let key = try #require(f.copy(f.s, f.o.r1)).key
            let store = try #require(f.s.recipientStore)
            await f.o.cloud.setShareHook { op, _ in
                guard op == .downloadAudio else { return }
                await MainActor.run {
                    if let c = try? store.copy(key: key) { c.audioSHA256 = "changed meanwhile" }
                }
            }
            f.s.shared.downloadNow(copyKey: key)
            await f.s.shared.drain()
            await f.o.cloud.setShareHook(nil)
            #expect(f.copy(f.s, f.o.r1)?.audioFileName == nil, "not kept")
            #expect(try FileManager.default.contentsOfDirectory(atPath: f.s.paths.sharedIncomingDirectory.path).isEmpty)
            let audio = (try? FileManager.default.contentsOfDirectory(atPath: f.s.paths.sharedAudioDirectory.path)) ?? []
            #expect(audio.isEmpty)
        }

        /// New audio for a copy (an `xa.` with another sha256): the old file is released and the new one downloads.
        @Test func newAudioReleasesTheFileAndDownloadsAgain() async throws {
            let f = try await F.make(level: .audio)
            defer { f.cleanup() }
            await f.settleAll()
            let old = try #require(f.copy(f.s, f.o.r1)?.audioFileName)
            let oldURL = f.s.paths.sharedAudioURL(fileName: old)
            let oldData = try Data(contentsOf: oldURL)
            let data = Data("new audio bytes".utf8)
            try await f.replaceAudio(f.o.r1, with: data)
            await f.fetch([f.s])
            let copy = try #require(f.copy(f.s, f.o.r1))
            #expect(copy.audioSHA256 == FakeShareTransport.sha256(data))
            let new = try #require(copy.audioFileName)
            #expect(try Data(contentsOf: f.s.paths.sharedAudioURL(fileName: new)) == data)
            #expect(data != oldData)
            #expect(await f.s.recipientTransport!.downloads == 3)
        }

        /// An `xa.` that stayed in the zone while its copy was below audio (the owner's deletion held) is not in the
        /// feed again when a later fetch's `xr.` raises the copy back: it is read by id, and the audio downloads again.
        /// A failed read forgets the zone's token, so the fetch after it reads the zone from nil and lists the `xa.`.
        @Test(arguments: [false, true])
        func aRaiseBackToAudioReadsTheAudioRecordThatStayed(_ lookUpFails: Bool) async throws {
            let f = try await F.make(level: .audio)
            defer { f.cleanup() }
            await f.settleAll()
            #expect(f.copy(f.s, f.o.r1)?.audioFileName != nil)
            let name = f.o.xr(f.o.r1)
            let record = try #require(await f.o.cloud.shareRecords(owner: OwnerFixture.account, zoneName: f.o.zone)?[name])
            var lowered = record.fields
            lowered[ShareKey.level] = .string(ShareLevel.transcript.rawValue)
            lowered[ShareKey.contentHash] = .string(SharedWithMeCoordinator.computedHash(
                ShareFetchedRecord(recordName: name, recordType: record.type, fields: lowered)))
            await f.o.cloud.injectShareRecord(owner: OwnerFixture.account, zoneName: f.o.zone, name: name,
                                              type: record.type, fields: lowered)
            await f.fetch([f.s])
            let low = try #require(f.copy(f.s, f.o.r1))
            #expect(low.level == .transcript && !low.audioInCloud && low.audioFileName == nil)
            #expect(await f.o.cloud.shareRecords(owner: OwnerFixture.account, zoneName: f.o.zone)?[f.o.xa(f.o.r1)] != nil,
                    "the xa. stayed")
            await f.o.cloud.injectShareRecord(owner: OwnerFixture.account, zoneName: f.o.zone, name: name,
                                              type: record.type, fields: record.fields)
            if lookUpFails { await f.o.cloud.failNextShare(.fetchAudioScalars, with: .networkUnavailable) }
            let lookUps = await f.counting(.fetchAudioScalars)
            await f.fetch([f.s])
            if lookUpFails {
                #expect(f.copy(f.s, f.o.r1)?.audioInCloud == false)
                #expect(f.s.shared.senders().first?.token == nil, "the zone is read from nil next")
                await f.fetch([f.s])
            }
            await f.o.cloud.setShareHook(nil)
            let raised = try #require(f.copy(f.s, f.o.r1))
            #expect(raised.level == .audio && raised.audioInCloud && raised.audioSHA256 != nil)
            #expect(raised.audioFileName != nil, "downloaded again")
            // One look-up that went through (a failed one never reaches the hook; a fetch from nil lists the xa. itself),
            // and the download's own read of the pointer's link.
            #expect(lookUps.value == (lookUpFails ? 1 : 2))
        }

        /// iPhone: a download in flight when the app leaves the front holds a short background task; when that ends
        /// it is cancelled with no failure counted, Download Now stays asked, and it runs again in front.
        @Test func aDownloadCutByTheBackgroundTimeRunsAgainInFront() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.r.conditions.network = .metered
            try await f.accept(on: f.r)
            await f.pointersAfterAccept([f.r])
            let bridge = ExpiringShortTasks()
            let shared = f.r.shared
            shared.background = bridge
            // In front as the app's phase says it (`AppEnvironment` reads `activity.inBackground`).
            shared.isInFront = { [unowned shared] in shared.inFront }
            shared.setForeground(true)
            await shared.drain()
            let gate = DownloadGate()
            await f.o.cloud.setShareHook { op, _ in if op == .downloadAudio { await gate.arriveAndWait() } }
            let key = try #require(f.copy(f.r, f.o.r1)).key
            shared.downloadNow(copyKey: key)
            await waitUntil("the download in flight") { await gate.arrived > 0 }
            shared.setForeground(false)
            await waitUntil("the short task") { bridge.begun == 1 }
            // A fetch ends while the download is held: the loop is asked to look again once it ends.
            shared.pumpDownloads()
            #expect(shared.downloadAgain)
            bridge.expire()
            await waitUntil("cancelled") { shared.downloadStoppedForBackground }
            await gate.open()
            await shared.drain()
            #expect(await f.r.recipientTransport!.downloads == 0)
            #expect(f.copy(f.r, f.o.r1)?.audioFileName == nil)
            #expect(shared.audioFailures[key] == nil && shared.audioRetryAt[key] == nil, "no failure counted")
            #expect(shared.askedDownloads == [key], "Download Now stays asked")
            // Still out of the front: a re-pump and a fetch (as after a silent push) start nothing.
            let attempts = await gate.arrived
            shared.pumpDownloads()
            await shared.fetchNow()
            await shared.drain()
            #expect(await gate.arrived == attempts, "no download starts out of the front")
            #expect(await f.r.recipientTransport!.downloads == 0)
            #expect(shared.askedDownloads == [key])
            await f.o.cloud.setShareHook(nil)
            shared.setForeground(true)
            await shared.drain()
            #expect(f.copy(f.r, f.o.r1)?.audioFileName != nil, "again in front")
            #expect(shared.askedDownloads.isEmpty)

            // A download that starts in front and ends in time out of it: the short task is ended.
            let gate2 = DownloadGate()
            await f.o.cloud.setShareHook { op, _ in if op == .downloadAudio { await gate2.arriveAndWait() } }
            shared.downloadNow(copyKey: try #require(f.copy(f.r, f.o.r2)).key)
            await waitUntil("the second download") { await gate2.arrived > 0 }
            shared.setForeground(false)
            await waitUntil("the second short task") { bridge.begun == 2 }
            await gate2.open()
            await shared.drain()
            await f.o.cloud.setShareHook(nil)
            #expect(f.copy(f.r, f.o.r2)?.audioFileName != nil)
            await waitUntil("the short task ended") { bridge.ended == 1 }
        }

        /// Final review: with sync off and no sender, an accepted zone the shared database's listing leaves out (a feed
        /// that lags right after the accept) is still read by id, so its copies arrive; one whose first read says it
        /// is missing removes nothing, keeps the fetch unsettled, and the next try (the backoff's) brings it.
        @Test func anAcceptedZoneTheListingLeavesOutStillArrives() async throws {
            let f = try await F.make(accept: false)
            defer { f.cleanup() }
            #expect(!f.r.settings.syncEnabled)
            await f.o.cloud.hideFromSharedListings(owner: OwnerFixture.account, zoneName: f.o.zone, count: 3)
            try await f.accept(on: f.r)
            #expect(f.ids(f.r) == [f.o.r1, f.o.r2])
            #expect(f.r.shared.hasSenders && f.r.shared.acceptedZones.isEmpty)

            await f.o.cloud.hideFromSharedListings(owner: OwnerFixture.account, zoneName: f.o.zone, count: 3)
            await f.o.cloud.reportNextSharedZoneMissing(owner: OwnerFixture.account, zoneName: f.o.zone)
            try await f.accept(on: f.s)
            #expect(f.ids(f.s).isEmpty)
            #expect(f.s.shared.acceptedUnfetched, "not settled: later fetches still run with sync off and no sender")
            await f.s.shared.fetchNow()
            await f.s.shared.drain()
            #expect(f.ids(f.s) == [f.o.r1, f.o.r2])
            #expect(f.s.shared.hasSenders && f.s.shared.acceptedZones.isEmpty)
        }

        /// The environment registers for pushes with sync off once someone shares with this account, and routes a
        /// push by database: shared → the recipient's fetch only, library → the library sync only, unknown → both.
        @Test func pushesRegisterForSendersAndRouteByDatabase() async throws {
            let f = try await F.make(accept: false)
            defer { f.cleanup() }
            let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine], environment: [:])
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("push-env-\(UUID().uuidString)",
                                                                                     isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let suite = "push-env-\(UUID().uuidString)"
            defer {
                try? FileManager.default.removeItem(at: root)
                UserDefaults().removePersistentDomain(forName: suite)
            }
            let library = FakeTransport(cloud: f.o.cloud, account: F.recipient)
            let audio = AudioSyncDependencies(transfer: FakeAudioTransfer(cloud: f.o.cloud, transport: library),
                                              encoder: CopyAudioEncoder(), conditions: FakeDeviceConditions(),
                                              platform: .iPhone)
            let app = try AppEnvironment(config: config,
                                         engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                         background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("push"),
                                         seeder: nil, syncTransport: library, audio: audio, paths: AppPaths(root: root),
                                         defaults: UserDefaults(suiteName: suite)!,
                                         shareTransport: FakeShareTransport(cloud: f.o.cloud, account: F.recipient,
                                                                            installID: "push"))
            let recipient = try #require(app.sharedWithMe)
            recipient.retryDelays = [.seconds(3600)]
            #expect(!app.settings.syncEnabled && !app.wantsPushes)
            // Each registration records whether pushes were wanted then (someone shares, or sync is on), so a wrong
            // one shows whenever it runs, not only before a sleep ends.
            var registrations: [Bool] = []
            app.followSyncSwitchForPushes { registrations.append(recipient.hasSenders || app.settings.syncEnabled) }
            #expect(registrations.isEmpty, "sync off and nobody shares: no registration")   // `start` checks at once
            await recipient.fetchNow()
            await recipient.drain()
            #expect(registrations.isEmpty)
            try await recipient.accept(f.invitation())
            await recipient.drain()
            #expect(recipient.hasSenders && app.wantsPushes && !app.settings.syncEnabled)
            try await eventually { !registrations.isEmpty }
            #expect(registrations == [true], "registered once, when someone shares")

            await app.sync!.enable()
            await recipient.drain()
            let fetches = await library.fetchCount, shared = recipient.databaseFetches
            await app.pushReceived(.shared)
            await recipient.drain()
            #expect(recipient.databaseFetches == shared + 1)
            #expect(await library.fetchCount == fetches, "a shared-database push never syncs the library")
            await app.pushReceived(.library)
            await recipient.drain()
            #expect(recipient.databaseFetches == shared + 1, "a library push never fetches what others share")
            let afterLibrary = await library.fetchCount
            #expect(afterLibrary > fetches)
            await app.pushReceived(.unknown)
            await recipient.drain()
            #expect(recipient.databaseFetches == shared + 2)
            #expect(await library.fetchCount > afterLibrary)
            #expect(registrations == [true], "turning sync on while registered registers nothing more")
            // Everything stops before the folder goes.
            try await app.sync!.disable(removeCloudCopy: false)
            recipient.stop()
            await recipient.drain()
        }

        @Test func launchCleanupNeverDeletesHiddenPairsAudio() async throws {
            let f = try await F.make(level: .audio)
            defer { f.cleanup() }
            await f.settleAll()
            let file = try #require(f.copy(f.s, f.o.r1)?.audioFileName)
            // Another account on S, then a relaunch (launch clean-up): the hidden pair's file stays.
            await f.s.recipientTransport!.signIn("other-account")
            await f.fetch([f.s])
            #expect(f.s.shared.copies().isEmpty)
            await f.s.relaunch(account: "other-account")
            try f.s.startSharedWithMe()
            await f.fetch([f.s])
            #expect(FileManager.default.fileExists(atPath: f.s.paths.sharedAudioURL(fileName: file).path))
            await f.s.recipientTransport!.signIn(F.recipient)
            await f.fetch([f.s])
            #expect(f.copy(f.s, f.o.r1)?.audioFileName == file)
        }
    }
}

/// Short background tasks a test ends by hand (`expire()` calls the last one's expiry handler).
final class ExpiringShortTasks: BackgroundTaskBridge, Sendable {
    private let state = Mutex((begun: 0, ended: 0, onExpire: (@Sendable () -> Void)?.none))
    var begun: Int { state.withLock { $0.begun } }
    var ended: Int { state.withLock { $0.ended } }
    func begin(recordingID: UUID, title: String, onExpire: @escaping @Sendable () -> Void) async -> BackgroundToken? { nil }
    func update(_ token: BackgroundToken, fraction: Double, subtitle: String) async {}
    func end(_ token: BackgroundToken, success: Bool) async { state.withLock { $0.ended += 1 } }
    func beginShortTask(name: String, onExpire: @escaping @Sendable () -> Void) async -> BackgroundToken? {
        state.withLock { $0.begun += 1; $0.onExpire = onExpire }
        return BackgroundToken()
    }
    func expire() {
        let handler = state.withLock { s -> (@Sendable () -> Void)? in defer { s.onExpire = nil }; return s.onExpire }
        handler?()
    }
}

/// Holds share downloads in the hook until `open()`.
actor DownloadGate {
    private(set) var arrived = 0
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func arriveAndWait() async {
        arrived += 1
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        isOpen = true
        for w in waiters { w.resume() }
        waiters = []
    }
}
