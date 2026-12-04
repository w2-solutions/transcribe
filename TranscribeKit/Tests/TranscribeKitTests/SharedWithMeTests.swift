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
        let o = try await OwnerFixture.make()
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

    func accept(on d: FakeDevice, zone: String? = nil) async throws {
        try await d.shared.accept(invitation(zone))
        await d.shared.drain()
    }

    /// Each recipient device fetches and downloads until nothing is left.
    func fetch(_ devices: [FakeDevice]? = nil) async {
        for d in devices ?? self.devices {
            await d.shared.fetchNow()
            await d.shared.drain()
        }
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
            // R pastes the link (inside a sentence): accepted, and a fetch follows at once.
            let url = try #require(await f.o.cloud.share(owner: OwnerFixture.account, zoneName: f.o.zone)?.url)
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
            // An invitation the system marks as the user's own is refused before iCloud is asked.
            let own = ShareInvitation(ownerName: nil, url: url, zone: f.zoneID(), isOwnShare: true, platformHandle: nil,
                                      fakeOwnerAccount: OwnerFixture.account)
            await #expect(throws: ShareAcceptError.ownShare) { try await f.r.shared.accept(own) }
            // Not a link at all; a stranger's link.
            await #expect(throws: ShareAcceptError.notAShare) { try await f.r.shared.acceptLink("see you at 5") }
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

            try await f.r.shared.leave(ownerKey: sender.ownerKey, zoneName: sender.zoneName)
            await f.r.shared.drain()
            #expect(f.r.shared.copies().isEmpty && f.r.shared.senders().isEmpty && !f.hasOwnSummary(f.r, f.o.r1))
            #expect(f.r.shared.recentRemoval?.wholeSender == true)
            // S sees the zone deleted in its own feed.
            #expect(f.ids(f.s) == [f.o.r1, f.o.r2])
            await f.fetch([f.s])
            #expect(f.s.shared.copies().isEmpty && f.s.shared.senders().isEmpty)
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
            // After a relaunch, still signed out: the same copies show.
            await f.r.relaunch()
            try f.r.startSharedWithMe()
            await f.r.recipientTransport!.signOut()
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
            await f.o.cloud.expireSharedTokens(account: F.recipient)
            await f.o.cloud.revoke(owner: OwnerFixture.account, zoneName: f.o.zone, participant: F.recipient)
            let probes = await f.counting(.probe)
            await f.fetch([f.r])
            #expect(probes.value == 1, "the sender the from-nil listing left out is probed once")
            #expect(f.r.shared.copies().isEmpty && !f.hasOwnSummary(f.r, f.o.r1))
            #expect(try f.r.recipientStore!.sharedDatabaseToken(f.scope) != nil, "every probe settled: the cursor is saved")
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
            // Back to sv 1 with a hash that does not match: kept as it was, and read again at the next fetch.
            await f.o.cloud.injectShareRecord(owner: OwnerFixture.account, zoneName: f.o.zone, name: f.o.xr(f.o.r1),
                                              type: ShareRecordType.recording.rawValue,
                                              fields: [ShareKey.sv: .int(1), ShareKey.contentHash: .string("nonsense")])
            await f.fetch([f.r])
            #expect(f.copy(f.r, f.o.r1)?.title == oldTitle)
            let token = f.r.shared.senders().first?.token
            await f.fetch([f.r])
            #expect(f.r.shared.senders().first?.token == token, "the page is read again, its token never saved")
            // The owner writes it again properly: applied.
            try f.o.a.store.rename(id: f.o.r1, title: "Fixed")
            await f.o.a.sync.syncNow()
            await f.settleAll()
            let fixed = try #require(f.copy(f.r, f.o.r1))
            #expect(fixed.title == "Fixed" && !fixed.newerFormat)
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
