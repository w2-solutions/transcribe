import Foundation
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension FakeCloud {
    /// Forgets the failures still waiting for `op` (`failNextShare`).
    func clearShareFailures(_ op: ShareOp) { sharing.failures[op] = nil }
}

extension OwnerFixture {
    static let priyaAccount = "priya-account"

    /// The owner's audio share of a recording, nil when there is none.
    func audioShare(_ id: UUID) async -> FakeCloud.FakeRecordShare? {
        await cloud.audioShare(owner: Self.account, recordingID: id)
    }

    /// The accounts on a recording's audio share.
    func onShare(_ id: UUID) async -> Set<String> { Set(await audioShare(id)?.participants.keys ?? [:].keys) }

    /// A person (by zone) and their accepted pointer to a recording's audio.
    func pointer(_ id: UUID, zone: String? = nil) async -> FakeCloud.StoredShareRecord? {
        await record(xa(id), zone: zone)
    }

    /// Adds a person, invites `account` and accepts, as the system UI would.
    func addPerson(_ label: String, account: String) async throws -> UUID {
        let id = try a.store.createPerson(label: label, senderName: "Liam")
        try await invite(id, participant: account)
        return id
    }

    /// Sam's zone paused for a full iCloud, as a refused write leaves it.
    func pauseForQuota() throws {
        let scope = try #require(a.sharing.scope)
        try a.sharing.sharingStore.updateOwnedZone(scope, zoneName: zone) {
            $0.quotaBlockedUntil = clock.date.addingTimeInterval(AudioPolicy.quotaRetry)
        }
    }

    /// Ordinary rounds on both devices and A's passes, never Sync Now (which ends a quota pause).
    func quietRounds(_ count: Int = 3) async {
        for _ in 0..<count {
            for d in devices { await d.sync.sync(fullScan: false) }
            await a.sharing.drain()
        }
    }
}

/// Watches every share request the fake cloud answers and records each moment the privacy line was crossed:
/// - a person on a recording's audio share who has neither the right to its audio (A's projection) nor a pointer to
///   it in their zone (a removal that did not reach the server before the pointer went, or a re-add);
/// - a pointer written (new or changed since the last request) whose link is a live share's while its person, who has
///   the right to it, is not on that share (a pointer that went out before its participant). A pointer left as it was
///   while its person is briefly off the share (a rebuilt share keeps its link, as `CKShare.URL` does) is less access.
@MainActor
final class PrivacyWatch {
    /// Lines appended from the hook (off the main actor).
    final class Lines: Sendable {
        let lines = Mutex<[String]>([])
        func append(_ line: String) { lines.withLock { $0.append(line) } }
        var all: [String] { lines.withLock { $0 } }
    }
    let violations = Lines()
    let ops = Lines()
    /// account → person id, for every person watched.
    let people: [String: UUID]

    /// `also` runs in the hook after the checks (a test's own step at that moment).
    init(_ f: OwnerFixture, people: [String: UUID],
         also: (@Sendable (FakeCloud.ShareOp, String) async -> Void)? = nil) async {
        self.people = people
        let cloud = f.cloud, owner = f.a
        let violations = self.violations, ops = self.ops
        // Each person's pointers as last seen (account|record name → fields).
        var initial: [String: [String: ShareValue]] = [:]
        for (account, person) in people {
            let zone = ShareZoneName.zoneName(personID: person)
            for (name, record) in await cloud.shareRecords(owner: OwnerFixture.account, zoneName: zone) ?? [:]
            where name.hasPrefix("xa.") { initial[account + "|" + name] = record.fields }
        }
        let seen = Mutex(initial)
        await cloud.setShareHook { op, zone in
            ops.append("\(op.rawValue) \(zone)")
            let entitled: [UUID: Set<UUID>] = await MainActor.run {
                Dictionary(((owner.sharing.project() ?? []).map { ($0.personID, $0.audioRecordingIDs) }),
                           uniquingKeysWith: { a, _ in a })
            }
            let shares = await cloud.audioShares(owner: OwnerFixture.account)
            for (account, person) in people {
                let zone = ShareZoneName.zoneName(personID: person)
                let records = await cloud.shareRecords(owner: OwnerFixture.account, zoneName: zone) ?? [:]
                let rights = entitled[person] ?? []
                seen.withLock { seen in   // a pointer deleted and written again counts as written
                    for key in seen.keys where key.hasPrefix(account + "|")
                        && records[String(key.dropFirst(account.count + 1))] == nil { seen[key] = nil }
                }
                for (id, share) in shares where share.participants[account] != nil {
                    if !rights.contains(id), records[ShareRecordName.audio(id).name] == nil {
                        violations.append("after \(op.rawValue): \(account) on as.\(id) with no right and no pointer")
                    }
                }
                for (name, record) in records {
                    guard case .audio(let id)? = ShareRecordName(name) else { continue }
                    let written = seen.withLock { seen in
                        defer { seen[account + "|" + name] = record.fields }
                        return seen[account + "|" + name] != record.fields
                    }
                    guard written, rights.contains(id),
                          let link = record.fields[ShareKey.url]?.string, let share = shares[id],
                          share.url.absoluteString == link, share.participants[account] == nil else { continue }
                    violations.append("after \(op.rawValue): \(account)'s pointer to as.\(id) before them")
                }
            }
            await also?(op, zone)
        }
    }

    var found: [String] { violations.all }
    var log: [String] { ops.all }
}

extension SyncSuites {
    /// Shared audio kept once (`one-copy` design, sections 2 C to L, U and V): a recording shared at the audio level
    /// has one share `as.<id>` on its blob in the owner's `Audio` zone; the people who get it are on that share, each
    /// with an `xa.` pointer and never an asset. Adds come only from the target, removals reach the server before the
    /// pointer goes, and a stop between steps leaves less access, never more.
    @Suite("Sync: share owner, one copy of the audio")
    @MainActor
    struct ShareOwnerAudioTests {
        typealias F = OwnerFixture

        /// Sync audio off on both devices: nothing is uploaded until sharing asks; while audio sync waits (busy), the
        /// copy goes and the audio waits (no share, no pointer); once the blob is in `Audio`, Sam is added and then
        /// the pointer is written (its link the share's, no asset).
        @Test func firstAudioShareWaitsForTheAudioZoneThenAddsThenWritesThePointer() async throws {
            let f = try await F.make(audio: true, syncAudio: false)
            defer { f.cleanup() }
            #expect(await f.cloud.audio(account: F.account).isEmpty, "Sync audio off: nothing uploaded by itself")
            f.a.audio.isBusy = { true }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r3)])
            #expect(await f.audioShare(f.r3) == nil)
            #expect(f.a.audio.sharingDemand == [f.r3], "asked of audio sync")

            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam])
            f.a.audio.isBusy = { false }
            await f.settleSharing()
            #expect(Set(await f.cloud.audio(account: F.account, place: .audio).keys) == [f.r3], "only what sharing asked")
            let share = try #require(await f.audioShare(f.r3))
            #expect(share.participants.keys.sorted() == [F.recipient])
            let pointer = try #require(await f.pointer(f.r3))
            #expect(pointer.fields[ShareKey.url] == .string(share.url.absoluteString))
            #expect(pointer.fields[ShareKey.audio] == nil, "no asset")
            #expect(pointer.fields[ShareKey.sha256] == .string(try #require(f.a.audio.audioRow(f.r3)?.audioFacts).descriptor.sha256))
            let log = watch.log
            let add = try #require(log.firstIndex(of: "setAudioParticipants Audio"))
            let write = try #require(log.lastIndex(of: "write \(f.zone)"))
            #expect(add < write, "the participant before the pointer")
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// A failed add leaves no pointer; the pass after it adds and then writes. At no request in between does a
        /// pointer to a live share precede its participant.
        @Test func aPointerNeverPrecedesItsParticipant() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try await f.invite()
            await f.settleSharing()
            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam])
            await f.cloud.failNextShare(.setAudioParticipants, with: .networkUnavailable)
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .audio)
            await settle([f.a])
            await f.a.sharing.drain()
            let written = await f.names() ?? []
            for id in [f.r1, f.r2] where await !f.onShare(id).contains(F.recipient) {
                #expect(!written.contains(f.xa(id)), "no pointer for a share Sam is not on")
            }
            await f.settleSharing()
            for id in [f.r1, f.r2] {
                #expect(await f.onShare(id) == [F.recipient])
                #expect(await f.pointer(id)?.fields[ShareKey.url] != nil)
            }
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// An add that fails with an unclassified error (`.other`) schedules a pass, as a retryable one does: the
        /// retry adds Sam and writes the pointers with no other trigger.
        @Test func anOtherErrorOnAnAudioShareSchedulesARetry() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try await f.invite()
            await f.settleSharing()
            // Long enough that the scheduled pass cannot have run already when it is checked below, even on a busy
            // machine (at 20 ms it sometimes had, and the check failed).
            f.a.sharing.retryDelays = [.milliseconds(400)]
            await f.cloud.failNextShare(.setAudioParticipants, with: .other(code: 1))
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .audio)
            await settle([f.a])
            await f.a.sharing.drain()
            #expect(f.a.sharing.retryTask != nil, "a pass is scheduled")
            // No Sync Now, no drain: only the scheduled pass can add Sam now.
            for _ in 0..<300 {
                if f.a.sharing.retryTask == nil, f.a.sharing.passTask == nil,
                   await f.onShare(f.r1).contains(F.recipient), await f.onShare(f.r2).contains(F.recipient) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            for id in [f.r1, f.r2] {
                #expect(await f.onShare(id) == [F.recipient])
                #expect(await f.pointer(id)?.fields[ShareKey.url] != nil)
            }
        }

        /// A second person joins the same share: one share, one blob, both on it, both pointers with its link.
        @Test func secondPersonJoinsTheSameShare() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            let first = try #require(await f.audioShare(f.r3))
            let priya = try await f.addPerson("Priya", account: F.priyaAccount)
            try f.a.store.setShare(personID: priya, target: .recording(f.r3), level: .audio)
            await f.settleSharing()
            let share = try #require(await f.audioShare(f.r3))
            #expect(share.url == first.url, "the same share")
            #expect(Set(share.participants.keys) == [F.recipient, F.priyaAccount])
            #expect(await f.cloud.audioShares(owner: F.account).count == 1)
            #expect(await f.a.shareTransport?.audioShareEnsures == 1)
            let priyaZone = ShareZoneName.zoneName(personID: priya)
            #expect(await f.pointer(f.r3, zone: priyaZone)?.fields[ShareKey.url] == .string(share.url.absoluteString))
            #expect(await f.pointer(f.r3)?.fields[ShareKey.url] == .string(share.url.absoluteString))
        }

        /// Someone invited who has not accepted gets their copies but no audio: nobody to add, no pointer. Once they
        /// accept (the zone changed), the next pass adds them and writes it.
        @Test func pendingZoneShareGetsNoAudioUntilAccepted() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite(accept: false)
            await f.settleSharing()
            #expect(await f.names() == ["info", f.xr(f.r3)])
            #expect(await f.onShare(f.r3).isEmpty)
            await f.cloud.acceptShare(participant: F.recipient, owner: F.account, zoneName: f.zone)
            await f.a.sync.handle(.shareZonesChanged([f.zone]))
            await f.settleSharing()
            #expect(await f.onShare(f.r3) == [F.recipient])
            #expect(await f.pointer(f.r3) != nil)
        }

        /// A level drop: Sam leaves the share before the pointer goes; a failed removal keeps the pointer (and Sam)
        /// until a later pass removes them in that order. With nobody left the share goes, its blob stays.
        @Test func levelDropRemovesTheParticipantBeforeThePointer() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            #expect(await f.onShare(f.r3) == [F.recipient])
            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam])

            for _ in 0..<50 { await f.cloud.failNextShare(.setAudioParticipants, with: .networkUnavailable) }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .transcript)
            await f.settleSharing()
            #expect(await f.onShare(f.r3) == [F.recipient], "the removal failed")
            #expect(await f.pointer(f.r3) != nil, "so the pointer stays")

            await f.cloud.clearShareFailures(.setAudioParticipants)
            await f.settleSharing()
            #expect(await f.audioShare(f.r3) == nil, "nobody kept: the share went")
            #expect(await f.pointer(f.r3) == nil)
            #expect(await f.cloud.audio(account: F.account)[f.r3] != nil, "the blob stays")
            let log = watch.log
            let removal = try #require(log.lastIndex(of: "setAudioParticipants Audio"))
            let delete = try #require(log.lastIndex(of: "write \(f.zone)"))
            #expect(removal < delete)
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// The app stops right after Sam's removal reached the server (a relaunch inside that request, so the pointer
        /// delete never went from that launch): the next launch deletes the pointer and never adds Sam again.
        @Test func aStopAfterRemovalNeverReAdds() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            let relaunched = Mutex(false)
            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam]) { [a = f.a] op, zone in
                guard op == .setAudioParticipants, zone == AudioZoneName.zoneName,
                      relaunched.withLock({ done in defer { done = true }; return !done }) else { return }
                await Task { @MainActor in await a.relaunch() }.value
            }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .transcript)
            await f.settleSharing()
            #expect(relaunched.withLock { $0 }, "the stop came inside the removal")
            #expect(await f.pointer(f.r3) == nil)
            #expect(await f.audioShare(f.r3) == nil, "never added again; nobody kept, so the share went")
            let log = watch.log
            let removal = try #require(log.firstIndex(of: "setAudioParticipants Audio"))
            #expect(!log[(removal + 1)...].contains("setAudioParticipants Audio"), "no later add")
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// A whole copy removed on another device (nobody here caused it) waits and is held: Sam keeps the audio
        /// (on the share, pointer kept) until the owner confirms; then Sam leaves the share before the pointer goes.
        @Test func heldRemovalKeepsAccess() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam])
            try f.b.store.setShare(personID: f.sam, target: .recording(f.r3), level: nil)
            await f.settleSharing()
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r3]])
            #expect(await f.onShare(f.r3) == [F.recipient], "a held pointer keeps its participant")
            #expect(await f.pointer(f.r3) != nil)

            f.a.sharing.confirmRemovals(personID: f.sam)
            await f.settleSharing()
            #expect(await f.pointer(f.r3) == nil)
            #expect(await f.audioShare(f.r3) == nil)
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// Review: a level drop whose write meets a full iCloud (the zone pauses in that pass) still takes Sam off the
        /// audio share at once; the pointer delete waits for the zone, and goes once the pause ends.
        @Test func levelDropWhileQuotaPausedStillCutsTheAudio() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            #expect(await f.onShare(f.r3) == [F.recipient])
            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam])

            await f.cloud.failNextShare(.write, with: .quotaExceeded)
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .transcript)
            await f.quietRounds()
            #expect(f.a.sharing.isQuotaPaused(personID: f.sam))
            #expect(await f.onShare(f.r3).isEmpty, "off the share while the zone is paused")
            #expect(await f.pointer(f.r3) != nil, "the pointer delete waits for the zone")

            await f.a.sync.syncNow()   // ends the pause
            await f.settleSharing()
            #expect(await f.pointer(f.r3) == nil)
            #expect(await f.audioShare(f.r3) == nil)
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// Review: an untag here while the zone is paused takes Sam off that recording's audio share at once; an untag
        /// nobody here caused keeps its place (it would wait, then be held), even past the 10 minutes.
        @Test func untagWhileQuotaPausedStillCutsTheAudio() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .audio)
            try await f.invite()
            await f.settleSharing()
            #expect(await f.onShare(f.r1) == [F.recipient])
            #expect(await f.onShare(f.r2) == [F.recipient])
            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam])

            try f.pauseForQuota()
            try f.a.store.removeTag(f.work, fromRecording: f.r2)
            try f.b.store.removeTag(f.work, fromRecording: f.r1)
            await f.quietRounds()
            f.clock.advance(11 * 60)
            await f.quietRounds()
            #expect(f.a.sharing.isQuotaPaused(personID: f.sam))
            #expect(await f.onShare(f.r2).isEmpty, "the owner's own untag cuts the audio")
            #expect(await f.pointer(f.r2) != nil, "its pointer waits for the zone")
            #expect(await f.onShare(f.r1) == [F.recipient], "an untag nobody here caused keeps access")
            #expect(await f.pointer(f.r1) != nil)
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// Review: the rule removed here while the zone is paused takes Sam off every audio share it gave.
        @Test func ruleRemovedWhileQuotaPausedStillCutsTheAudio() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .audio)
            try await f.invite()
            await f.settleSharing()
            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam])

            try f.pauseForQuota()
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: nil)
            await f.quietRounds()
            for id in [f.r1, f.r2] {
                #expect(await f.onShare(id).isEmpty)
                #expect(await f.pointer(id) != nil, "the pointer delete waits for the zone")
            }

            await f.a.sync.syncNow()
            await f.settleSharing()
            for id in [f.r1, f.r2] {
                #expect(await f.pointer(id) == nil)
                #expect(await f.audioShare(id) == nil)
            }
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// Review: a held removal keeps access while the zone is paused; once the owner confirms it, Sam leaves the
        /// audio share at once and the pointer delete waits for the zone.
        @Test func heldRemovalWhileQuotaPausedKeepsAccessUntilConfirmed() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam])
            try f.b.store.setShare(personID: f.sam, target: .recording(f.r3), level: nil)
            await f.settleSharing()
            f.clock.advance(11 * 60)
            await f.settleSharing()
            #expect(f.a.sharing.heldRemovals == [f.sam: [f.r3]])

            try f.pauseForQuota()
            await f.quietRounds()
            #expect(await f.onShare(f.r3) == [F.recipient], "held: access kept")
            #expect(await f.pointer(f.r3) != nil)

            f.a.sharing.confirmRemovals(personID: f.sam)
            await f.quietRounds()
            #expect(f.a.sharing.isQuotaPaused(personID: f.sam))
            #expect(await f.onShare(f.r3).isEmpty, "confirmed: off the share at once")
            #expect(await f.pointer(f.r3) != nil, "the pointer delete waits for the zone")

            await f.a.sync.syncNow()
            await f.settleSharing()
            #expect(await f.pointer(f.r3) == nil)
            #expect(await f.audioShare(f.r3) == nil)
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// Review: the pass whose fetch of Sam's zone fails still takes Sam off the audio share after a level drop (the
        /// removal rests on the zone's cache), before any later fetch of the zone; the pointer delete goes in a later
        /// pass. (A failed request reaches no hook, so the first fetch the log shows is the next pass's.)
        @Test func levelDropInAPassWhoseZoneFetchFailsStillCutsTheAudio() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            let taken = await f.cloud.shareFailuresTaken
            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam])

            await f.cloud.failNextShare(.fetchOwned, with: .other(code: 1))
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .transcript)
            await f.settleSharing()
            #expect(await f.cloud.shareFailuresTaken == taken + 1, "one pass's fetch failed")
            #expect(await f.pointer(f.r3) == nil)
            #expect(await f.audioShare(f.r3) == nil)
            let log = watch.log
            let removal = try #require(log.firstIndex(of: "setAudioParticipants Audio"))
            let fetch = try #require(log.firstIndex(of: "fetchOwned \(f.zone)"))
            #expect(removal < fetch, "the removal came in the pass whose fetch failed")
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// A person removed: they leave every audio share before their zone (and pointers) goes; others stay.
        @Test func removedPersonLeavesEveryAudioShareBeforeTheZoneGoes() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .audio)
            try await f.invite()
            let priya = try await f.addPerson("Priya", account: F.priyaAccount)
            try f.a.store.setShare(personID: priya, target: .recording(f.r1), level: .audio)
            await f.settleSharing()
            #expect(await f.onShare(f.r1) == [F.recipient, F.priyaAccount])
            #expect(await f.onShare(f.r2) == [F.recipient])
            let early = Mutex<[String]>([])
            let owner = F.account, sam = F.recipient
            await f.cloud.setShareHook { [cloud = f.cloud, zone = f.zone] op, name in
                guard op == .deleteZone, name == zone else { return }
                for (id, share) in await cloud.audioShares(owner: owner) where share.participants[sam] != nil {
                    early.withLock { $0.append("as.\(id)") }
                }
            }
            try f.a.store.deletePerson(id: f.sam)
            await f.settleSharing()
            #expect(await f.cloud.shareZoneNames(owner: F.account) == [ShareZoneName.zoneName(personID: priya)])
            #expect(await f.onShare(f.r1) == [F.priyaAccount], "Priya stays")
            #expect(await f.audioShare(f.r2) == nil, "nobody left on r2's share")
            #expect(early.withLock { $0 }.isEmpty, "the zone went only after every removal")
        }

        /// Stop Sharing in the system UI, or a zone changed outside Transcribe (paused): nobody on it can be trusted,
        /// so its person leaves every audio share at the next pass, though the pointers stay where they are.
        @Test(arguments: [false, true])
        func stoppedOrPausedZoneLosesAudioAccess(_ paused: Bool) async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .audio)
            try await f.invite()
            await f.settleSharing()
            #expect(await f.onShare(f.r1) == [F.recipient])
            if paused {
                await f.cloud.addParticipant(owner: F.account, zoneName: f.zone, account: "stranger-account",
                                             .init(acceptance: .accepted, permission: .readOnly))
                f.clock.advance(11 * 60)
            } else {
                await f.cloud.stopSharing(owner: F.account, zoneName: f.zone)
                f.a.sharing.inviteFinished(personID: f.sam, outcome: .stoppedSharing)
            }
            await f.settleSharing()
            #expect(await f.onShare(f.r1).isEmpty)
            #expect(await f.onShare(f.r2).isEmpty)
            #expect(await f.pointer(f.r1) != nil, "the zone is not written to")
            #expect(f.a.sharing.personStatus(personID: f.sam) == (paused ? .paused : .notInvited))
        }

        /// The daily sweep reads every audio share from nil: one left with someone on it who gets nothing (a stop
        /// before its delete, or another device's) is emptied and deleted, though no pass this launch needed audio.
        @Test func sweepEmptiesSharesWithNoPeopleLeft() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .transcript)
            try await f.invite()
            await f.settleSharing()
            // Left over: r1's share with Sam on it, and r2's with nobody.
            let transport = try #require(f.a.shareTransport)
            _ = try await transport.ensureAudioShare(f.r1)
            _ = try await transport.setAudioShareParticipants(f.r1, add: [ShareParticipantIdentity(userRecordName: F.recipient)],
                                                              remove: [])
            _ = try await transport.ensureAudioShare(f.r2)
            await f.a.relaunch()
            await f.settleSharing()
            #expect(await f.onShare(f.r1) == [F.recipient], "no pass this launch needed the audio shares")
            f.clock.advance(ShareOwnerCoordinator.sweepInterval + 1)
            await f.settleSharing()
            #expect(await f.cloud.audioShares(owner: F.account).isEmpty)
        }

        /// A share whose blob is gone (another device deleted the blob and its marker, and the share stayed): the
        /// daily sweep deletes it, though Sam still gets the recording at the audio level. Once a device uploads the
        /// audio again, sharing makes a new share and Sam is on it.
        @Test func sweepDeletesAShareWhoseBlobIsGone() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.settleSharing()
            let before = try #require(await f.audioShare(f.r3))
            #expect(Set(before.participants.keys) == [F.recipient])
            // Nothing uploads the audio again meanwhile (A holds the recording's file, B a downloaded copy).
            f.a.audio.isBusy = { true }
            f.b.audio.isBusy = { true }
            #expect(await f.cloud.removeAudioBlobLeavingShare(account: F.account, f.r3))
            await f.cloud.injectDelete(account: F.account, SyncRecordID(type: .audio, entityID: f.r3))
            await f.settleSharing()
            #expect(f.a.audio.audioRow(f.r3) == nil, "the marker's delete reached A")
            #expect(await f.cloud.audio(account: F.account)[f.r3] == nil)
            #expect(await f.audioShare(f.r3) != nil, "a pass that is not the sweep leaves it")

            f.clock.advance(ShareOwnerCoordinator.sweepInterval + 1)
            await f.settleSharing()
            #expect(await f.audioShare(f.r3) == nil, "the sweep deleted the share of a blob that is gone")
            #expect(f.a.audio.sharingDemand.contains(f.r3), "sharing still wants the audio")

            f.a.audio.isBusy = { false }
            f.b.audio.isBusy = { false }
            await f.settleSharing()
            #expect(await f.cloud.audio(account: F.account, place: .audio)[f.r3] != nil, "uploaded again")
            let after = try #require(await f.audioShare(f.r3))
            #expect(after.url == before.url, "the root's link (`CKShare.URL` is stable per root)")
            #expect(Set(after.participants.keys) == [F.recipient])
            #expect(await f.pointer(f.r3)?.fields[ShareKey.url] == .string(after.url.absoluteString))
        }

        /// A share whose participants cannot be identified is never changed one person at a time: Priya's drop rebuilds
        /// it (the same link, as `CKShare.URL` is stable per root) with Sam alone, whose pointer keeps that link;
        /// Priya's pointer goes.
        @Test func unreadableIdentityRebuildsTheShare() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            let priya = try await f.addPerson("Priya", account: F.priyaAccount)
            try f.a.store.setShare(personID: priya, target: .recording(f.r3), level: .audio)
            await f.settleSharing()
            let before = try #require(await f.audioShare(f.r3))
            #expect(Set(before.participants.keys) == [F.recipient, F.priyaAccount])
            await f.cloud.setAudioShareIdentityUnreadable(owner: F.account, recordingID: f.r3)
            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam, F.priyaAccount: priya])

            try f.a.store.setShare(personID: priya, target: .recording(f.r3), level: .transcript)
            await f.settleSharing()
            let after = try #require(await f.audioShare(f.r3))
            #expect(await f.a.shareTransport?.audioShareEnsures == 2, "rebuilt")
            #expect(after.url == before.url, "its link stable")
            #expect(Set(after.participants.keys) == [F.recipient])
            #expect(await f.pointer(f.r3)?.fields[ShareKey.url] == .string(after.url.absoluteString))
            #expect(await f.pointer(f.r3, zone: ShareZoneName.zoneName(personID: priya)) == nil)
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// An `xa.` an earlier build uploaded (the audio as an asset, written by another device) is rewritten as a
        /// pointer by the normal diff: the asset is cleared.
        @Test func oldXaWithAnAssetIsRewrittenAsAPointer() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            await f.cloud.setShareHook(onceOnMain(.write, zone: f.zone) {
                await f.cloud.injectShareRecord(owner: F.account, zoneName: f.zone, name: f.xa(f.r3), type: "SharedAudio",
                                                fields: [ShareKey.audio: .asset(Data("RIFF".utf8)), ShareKey.pv: .int(1),
                                                         ShareKey.bytes: .int(4), ShareKey.sv: .int(1),
                                                         ShareKey.contentHash: .string("theirs"),
                                                         ShareKey.writer: .string("0000111122223333")])
            })
            await f.settleSharing()
            await f.cloud.setShareHook(nil)
            await f.settleSharing()
            let pointer = try #require(await f.pointer(f.r3))
            #expect(pointer.fields[ShareKey.audio] == nil, "the asset was cleared")
            #expect(pointer.fields[ShareKey.url] == .string(try #require(await f.audioShare(f.r3)).url.absoluteString))
        }

        /// Both owner devices run the pass: one share, the same participants, the same pointer (equal content hash, so
        /// the second device writes nothing), and quiet after.
        @Test func twoOwnerDevicesConvergeOnOneParticipantSet() async throws {
            let f = try await F.make(audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .audio)
            try await f.invite()
            let priya = try await f.addPerson("Priya", account: F.priyaAccount)
            await f.settleSharing()
            try f.b.store.setShare(personID: priya, target: .recording(f.r1), level: .audio)
            await f.settleSharing()
            #expect(await f.cloud.audioShares(owner: F.account).count == 2)
            #expect(await f.onShare(f.r1) == [F.recipient, F.priyaAccount])
            #expect(await f.onShare(f.r2) == [F.recipient])
            let watch = await PrivacyWatch(f, people: [F.recipient: f.sam, F.priyaAccount: priya])
            let seq = await f.sequence()
            f.clock.advance(11 * 60)
            await f.b.relaunch()
            await f.settleSharing()
            #expect(await f.sequence() == seq, "no pointer written again")
            let changes = watch.log.filter { ["setAudioParticipants", "ensureAudioShare", "deleteAudioShare"].contains(String($0.prefix { $0 != " " })) }
            #expect(changes.isEmpty, "nobody added or removed again: \(changes)")
            #expect(await f.onShare(f.r1) == [F.recipient, F.priyaAccount])
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// At the participant limit the rest are left out for the launch: no share place, so no pointer.
        @Test func participantLimitLeavesTheRestOut() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            await f.cloud.setAudioShareParticipantLimit(1)
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            try await f.invite()
            let priya = try await f.addPerson("Priya", account: F.priyaAccount)
            try f.a.store.setShare(personID: priya, target: .recording(f.r3), level: .audio)
            await f.settleSharing()
            let on = await f.onShare(f.r3)
            #expect(on.count == 1)
            let priyaZone = ShareZoneName.zoneName(personID: priya)
            #expect((await f.pointer(f.r3) != nil) == on.contains(F.recipient))
            #expect((await f.pointer(f.r3, zone: priyaZone) != nil) == on.contains(F.priyaAccount))
            #expect(await f.record(f.xr(f.r3), zone: priyaZone) != nil, "their copy still goes")
        }

        /// A full iCloud on the share save pauses the person's sharing ("Sharing paused: iCloud storage is full."):
        /// nobody added, no pointer, until Sync Now.
        @Test func quotaOnAShareSavePausesSharing() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try await f.invite()
            await f.settleSharing()
            await f.cloud.failNextShare(.setAudioParticipants, with: .quotaExceeded)
            try f.a.store.setShare(personID: f.sam, target: .recording(f.r3), level: .audio)
            // Ordinary rounds (Sync Now would end the pause).
            for _ in 0..<3 {
                await f.a.sync.sync(fullScan: false)
                await f.a.sharing.drain()
            }
            #expect(f.a.sharing.isQuotaPaused(personID: f.sam))
            #expect(await f.onShare(f.r3).isEmpty)
            #expect(await f.pointer(f.r3) == nil)
            await f.a.sync.syncNow()   // clears the pause
            await f.settleSharing()
            #expect(!f.a.sharing.isQuotaPaused(personID: f.sam))
            #expect(await f.onShare(f.r3) == [F.recipient])
            #expect(await f.pointer(f.r3) != nil)
        }

        /// Three people get the same recordings with audio: one blob per recording, one share each with all three on
        /// it, and no asset in any zone.
        @Test func oneBlobWhateverThePeopleCount() async throws {
            let f = try await F.make(bSharing: false, audio: true)
            defer { f.cleanup() }
            try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .audio)
            try await f.invite()
            var zones = [f.zone]
            for (label, account) in [("Priya", F.priyaAccount), ("Jo", "jo-account")] {
                let id = try await f.addPerson(label, account: account)
                try f.a.store.setShare(personID: id, target: .tag(f.work), level: .audio)
                zones.append(ShareZoneName.zoneName(personID: id))
            }
            await f.settleSharing()
            #expect(await f.cloud.audio(account: F.account).count == 3, "one blob per recording")
            #expect(await f.cloud.audio(account: F.account, place: .legacy).isEmpty)
            for id in [f.r1, f.r2] {
                #expect(await f.onShare(id) == [F.recipient, F.priyaAccount, "jo-account"])
            }
            for zone in zones {
                let records = await f.cloud.shareRecords(owner: F.account, zoneName: zone) ?? [:]
                #expect(records.values.allSatisfy { $0.fields[ShareKey.audio] == nil }, "no asset in \(zone)")
                #expect(Set(records.keys.filter { $0.hasPrefix("xa.") }) == [f.xa(f.r1), f.xa(f.r2)])
            }
        }
    }
}
