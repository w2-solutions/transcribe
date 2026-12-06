import CryptoKit
import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension RecipientFixture {
    /// The owner devices hear of a change to Sam's zone as from iCloud, and run their passes until settled.
    func ownerPasses() async {
        for owner in o.devices where owner.sharingOn && owner.settings.syncEnabled {
            await owner.sync.handle(.shareZonesChanged([o.zone]))
        }
        await o.settleSharing()
    }

    /// Sam's participation in the owner's audio share of a recording; nil when Sam is not on it (or there is none).
    func samOnShare(_ id: UUID) async -> ShareParticipantAcceptance? {
        await o.audioShare(id)?.participants[Self.recipient]?.acceptance
    }

    /// The bytes of the owner's one copy of a recording's audio.
    func ownerBlob(_ id: UUID) async throws -> FakeCloud.StoredAudio {
        try #require(await o.cloud.audio(account: OwnerFixture.account, place: .audio)[id])
    }

    /// The file a copy of `d` holds, if any.
    func file(_ d: FakeDevice, _ id: UUID) -> URL? {
        copy(d, id)?.audioFileName.map { d.paths.sharedAudioURL(fileName: $0) }
    }

    /// Rewrites the `xa.` of a recording in Sam's zone with `change` applied to its fields, its content hash made
    /// valid again (as an owner device would write it).
    func rewritePointer(_ id: UUID, _ change: (inout [String: ShareValue]) -> Void) async throws {
        let name = o.xa(id)
        let record = try #require(await o.cloud.shareRecords(owner: OwnerFixture.account, zoneName: o.zone)?[name])
        var fields = record.fields
        change(&fields)
        fields[ShareKey.contentHash] = .string(SharedWithMeCoordinator.computedHash(
            ShareFetchedRecord(recordName: name, recordType: record.type, fields: fields)))
        await o.cloud.injectShareRecord(owner: OwnerFixture.account, zoneName: o.zone, name: name, type: record.type,
                                        fields: fields)
    }
}

extension SyncSuites {
    /// The recipient side of shared audio kept once (`one-copy` design, sections 2 R to T): a copy's `xa.` is a
    /// pointer to the owner's record-level share; the device accepts it silently (only while pending) and reads the
    /// audio from the owner's `Audio` zone. A pointer that changes shape, an accept that fails or a share this account
    /// is no longer on never deletes a downloaded file: only a pointer or zone delete does.
    @Suite("Sync: shared with me, the owner's one copy of the audio")
    @MainActor
    struct SharedWithMeAudioTests {
        typealias F = RecipientFixture

        /// Sam accepts the zone; the owner adds Sam to each recording's audio share (pending) and writes the pointers.
        /// The Mac accepts each share silently and downloads `af.` from the owner's `Audio` zone: the bytes are the
        /// owner's one copy, and no audio is ever written into Sam's zone. The privacy line holds throughout.
        @Test func acceptsSilentlyThenDownloadsFromTheOwnersAudioZone() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            let watch = await PrivacyWatch(f.o, people: [F.recipient: f.o.sam])
            try await f.accept(on: f.s)
            await f.o.settleSharing()
            #expect(await f.samOnShare(f.o.r1) == .pending, "added by the owner, not accepted yet")
            await f.fetch([f.s])
            for id in [f.o.r1, f.o.r2] {
                #expect(await f.samOnShare(id) == .accepted, "accepted silently")
                let file = try #require(f.file(f.s, id))
                #expect(try Data(contentsOf: file) == (try await f.ownerBlob(id)).data, "the owner's one copy")
                let pointer = try #require(await f.o.pointer(id))
                #expect(pointer.fields[ShareKey.audio] == nil && pointer.fields[ShareKey.url] != nil)
            }
            let transport = try #require(f.s.recipientTransport)
            #expect(await transport.audioShareAccepts == 2)
            #expect(await transport.downloadedRecordingIDs.sorted { $0.uuidString < $1.uuidString }
                    == [f.o.r1, f.o.r2].sorted { $0.uuidString < $1.uuidString })
            #expect(await f.o.cloud.audioShareAccepts == 2)
            #expect(await f.o.cloud.audio(account: OwnerFixture.account).count == 3, "one blob per recording")
            #expect(watch.found.isEmpty, "\(watch.found)")
        }

        /// Acceptance belongs to the account: Sam's iPhone finds each share already accepted (the Mac did it) and goes
        /// straight to the download; the cloud accepted each share once. Later downloads of a copy whose link it
        /// accepted this launch skip the metadata read.
        @Test func secondDeviceDoesNotAcceptAgain() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            try await f.accept(on: f.s)
            await f.pointersAfterAccept([f.s])
            #expect(await f.o.cloud.audioShareAccepts == 2)
            #expect(f.file(f.s, f.o.r1) != nil && f.file(f.s, f.o.r2) != nil)

            try await f.accept(on: f.r)
            await f.fetch([f.r])
            #expect(f.file(f.r, f.o.r1) != nil && f.file(f.r, f.o.r2) != nil, "the iPhone downloads too")
            #expect(await f.o.cloud.audioShareAccepts == 2, "no second accept")
            for id in [f.o.r1, f.o.r2] { #expect(await f.samOnShare(id) == .accepted) }

            // The same copy again (new audio, the same link): no metadata read this time.
            let before = await f.r.recipientTransport!.audioShareAccepts
            try await f.replaceAudio(f.o.r1, with: Data("newer audio".utf8))
            await f.fetch([f.r])
            #expect(try Data(contentsOf: try #require(f.file(f.r, f.o.r1))) == Data("newer audio".utf8))
            #expect(await f.r.recipientTransport!.audioShareAccepts == before)
        }

        /// Sam taken off both audio shares on the server while the pointers stay (the owner's state out of step, or a
        /// share briefly unreadable): the download of the copy not yet here fails and backs off, the copy, its other
        /// facts and the file already downloaded all stay, through fetches and Try Again. Once the owner's pass adds
        /// Sam again, Download Now accepts again and the audio comes.
        @Test func removedFromTheShareBacksOffAndDeletesNothing() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.s.conditions.network = .metered   // nothing by itself: each download is asked for
            try await f.accept(on: f.s)
            await f.pointersAfterAccept([f.s])
            let k1 = try #require(f.copy(f.s, f.o.r1)).key, k2 = try #require(f.copy(f.s, f.o.r2)).key
            f.s.shared.downloadNow(copyKey: k1)
            await f.s.shared.drain()
            let kept = try #require(f.file(f.s, f.o.r1))
            let keptData = try Data(contentsOf: kept)

            let owner = try #require(f.o.a.shareTransport)
            let sam = ShareParticipantIdentity(userRecordName: F.recipient)
            for id in [f.o.r1, f.o.r2] { _ = try await owner.setAudioShareParticipants(id, add: [], remove: [sam]) }
            #expect(await f.samOnShare(f.o.r2) == nil)
            let downloads = await f.s.recipientTransport!.downloads
            for _ in 0 ..< 2 {
                f.s.shared.downloadNow(copyKey: k2)
                await f.s.shared.drain()
                await f.fetch([f.s])
                #expect(f.s.shared.audioState(copyKey: k2) == .failed)
                let c2 = try #require(f.copy(f.s, f.o.r2))
                #expect(c2.level == .audio && c2.audioInCloud && c2.audioSHA256 != nil && c2.audioFileName == nil)
                #expect(f.file(f.s, f.o.r1) == kept, "the file stays")
                #expect(try Data(contentsOf: kept) == keptData)
                #expect(f.ids(f.s) == [f.o.r1, f.o.r2])
                f.s.shared.syncNow()   // Try Again ends the backoff
                await f.s.shared.drain()
            }
            #expect(await f.s.recipientTransport!.downloads == downloads)

            // The owner's pass puts Sam back (the target still says audio); the next Download Now accepts again.
            await f.ownerPasses()
            #expect(await f.samOnShare(f.o.r2) == .pending)
            f.s.shared.downloadNow(copyKey: k2)
            await f.s.shared.drain()
            #expect(f.file(f.s, f.o.r2) != nil)
            #expect(await f.samOnShare(f.o.r2) == .accepted)
            #expect(f.file(f.s, f.o.r1) == kept)
        }

        /// A pointer with no link (an earlier build's `xa.`: the audio as an asset, no `url`) says the audio is not in
        /// iCloud: a copy with no file shows "not arrived" and downloads nothing; a copy whose file is here keeps it
        /// and plays. When the owner rewrites the pointers, the link is back and the kept file is not downloaded again.
        @Test func aPointerWithoutAURLSaysNotInICloud() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.s.conditions.network = .metered
            try await f.accept(on: f.s)
            await f.pointersAfterAccept([f.s])
            let k1 = try #require(f.copy(f.s, f.o.r1)).key, k2 = try #require(f.copy(f.s, f.o.r2)).key
            f.s.shared.downloadNow(copyKey: k1)
            await f.s.shared.drain()
            let kept = try #require(f.file(f.s, f.o.r1))
            let downloads = await f.s.recipientTransport!.downloads

            for id in [f.o.r1, f.o.r2] {
                let blob = try await f.ownerBlob(id)
                try await f.rewritePointer(id) { fields in
                    fields[ShareKey.url] = .null
                    fields[ShareKey.audio] = .asset(blob.data)
                }
            }
            await f.fetch([f.s])
            let c1 = try #require(f.copy(f.s, f.o.r1)), c2 = try #require(f.copy(f.s, f.o.r2))
            #expect(!c1.audioInCloud && !c2.audioInCloud)
            #expect(f.s.shared.audioState(copyKey: k1) == .local(kept), "the file is kept and plays")
            #expect(FileManager.default.fileExists(atPath: kept.path))
            #expect(f.s.shared.audioState(copyKey: k2) == .notArrived)
            f.s.shared.downloadNow(copyKey: k2)
            await f.s.shared.drain()
            #expect(f.file(f.s, f.o.r2) == nil)
            #expect(await f.s.recipientTransport!.downloads == downloads)

            // The owner's normal diff rewrites both as pointers: the link is back.
            await f.ownerPasses()
            await f.fetch([f.s])
            #expect(try #require(f.copy(f.s, f.o.r1)).audioInCloud && f.file(f.s, f.o.r1) == kept)
            #expect(try #require(f.copy(f.s, f.o.r2)).audioInCloud)
            #expect(await f.s.recipientTransport!.downloads == downloads, "the kept file is not downloaded again")
        }

        /// An `xa.` written by 0.5.1 (an owner device not yet updated): the audio as an asset, no `url`, and its
        /// `contentHash` over `bytes`, `duration`, `format`, `sha256`, `sv` and `pv` only (its `audio` was a file, which
        /// the hash leaves out, and `url` was not a key yet). It is applied as "not in iCloud yet", the zone's token is
        /// saved and nothing retries; the owner's later pointer for the same id replaces it and downloads. One copy's
        /// record has no `url` field, the other `url` null (as `CKShareCodec.decode` reads an absent key).
        @Test func anXaWrittenBy051IsAppliedAndItsTokenSaved() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.s.conditions.network = .metered   // nothing downloads by itself until the end
            try await f.accept(on: f.s)
            await f.pointersAfterAccept([f.s])
            let tokenBefore = try #require(f.s.shared.senders().first?.token)
            for (id, urlField) in [(f.o.r1, nil), (f.o.r2, ShareValue.null)] {
                let name = f.o.xa(id)
                let record = try #require(await f.o.cloud.shareRecords(owner: OwnerFixture.account, zoneName: f.o.zone)?[name])
                var fields = record.fields
                fields[ShareKey.url] = urlField
                fields[ShareKey.audio] = .asset(try await f.ownerBlob(id).data)
                // 0.5.1's `ShareCopyRecord.make`: every key of its type (no `url`), absent ones null, then `sv` and `pv`;
                // the hash is SHA-256 over sorted-key JSON of those values, the audio file left out.
                var canonical: [String: SyncValue] = [:]
                for key in [ShareKey.bytes, ShareKey.duration, ShareKey.format, ShareKey.sha256, ShareKey.sv, ShareKey.pv] {
                    canonical[key] = (fields[key] ?? .null).canonical
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let hash = SHA256.hash(data: try encoder.encode(canonical)).map { String(format: "%02x", $0) }.joined()
                fields[ShareKey.contentHash] = .string(hash)
                // Written whole, as 0.5.1 made it (the fake's save keeps keys a save leaves out).
                await f.o.cloud.injectShareDelete(owner: OwnerFixture.account, zoneName: f.o.zone, name: name)
                await f.o.cloud.injectShareRecord(owner: OwnerFixture.account, zoneName: f.o.zone, name: name,
                                                  type: record.type, fields: fields)
            }
            await f.fetch([f.s])
            for id in [f.o.r1, f.o.r2] {
                let c = try #require(f.copy(f.s, id))
                #expect(!c.audioInCloud && c.audioFileName == nil, "applied: not in iCloud yet")
                #expect(f.s.shared.audioState(copyKey: c.key) == .notArrived)
            }
            let token = f.s.shared.senders().first?.token
            #expect(token != nil && token != tokenBefore, "the page's token is saved")
            #expect(f.s.shared.retryTask == nil, "nothing retries")
            let zonePages = await f.counting(.fetchSharedZone)
            await f.fetch([f.s])
            #expect(f.s.shared.senders().first?.token == token)
            #expect(zonePages.value == 0, "nothing read again")
            await f.o.cloud.setShareHook(nil)

            // The owner's normal diff writes the pointers: the link is back and the audio downloads.
            f.s.conditions.network = .unmetered
            await f.ownerPasses()
            await f.fetch([f.s])
            for id in [f.o.r1, f.o.r2] {
                #expect(try #require(f.copy(f.s, id)).audioInCloud)
                let file = try #require(f.file(f.s, id))
                #expect(try Data(contentsOf: file) == (try await f.ownerBlob(id)).data)
            }
        }

        /// The owner's share of a recording is deleted and made again (a rebuild). Its link is the same (`CKShare.URL`
        /// is stable per root record), so the pointer does not change: the file here is kept, nothing downloads again.
        /// The other copy, not yet here, accepts the new share (Sam pending on it) and downloads.
        @Test func aRebuiltShareKeepsItsLinkAndTheFile() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.s.conditions.network = .metered
            try await f.accept(on: f.s)
            await f.pointersAfterAccept([f.s])
            let k1 = try #require(f.copy(f.s, f.o.r1)).key, k2 = try #require(f.copy(f.s, f.o.r2)).key
            f.s.shared.downloadNow(copyKey: k1)
            await f.s.shared.drain()
            let kept = try #require(f.file(f.s, f.o.r1))
            let downloads = await f.s.recipientTransport!.downloads
            let oldLinks = [await f.o.audioShare(f.o.r1)?.url, await f.o.audioShare(f.o.r2)?.url]
            let oldPointer = try #require(await f.o.pointer(f.o.r1))

            let owner = try #require(f.o.a.shareTransport)
            for id in [f.o.r1, f.o.r2] { try await owner.deleteAudioShare(id) }
            await f.ownerPasses()
            let newLinks = [await f.o.audioShare(f.o.r1)?.url, await f.o.audioShare(f.o.r2)?.url]
            #expect(newLinks.allSatisfy { $0 != nil } && newLinks == oldLinks, "the same link")
            #expect(await f.o.pointer(f.o.r1)?.fields == oldPointer.fields, "the pointer did not change")
            #expect(await f.samOnShare(f.o.r2) == .pending)

            await f.fetch([f.s])
            #expect(f.file(f.s, f.o.r1) == kept && FileManager.default.fileExists(atPath: kept.path))
            #expect(try #require(f.copy(f.s, f.o.r1)).audioInCloud)
            #expect(await f.s.recipientTransport!.downloads == downloads)

            f.s.shared.downloadNow(copyKey: k2)
            await f.s.shared.drain()
            #expect(f.file(f.s, f.o.r2) != nil)
            #expect(await f.samOnShare(f.o.r2) == .accepted, "the new share accepted")
            #expect(f.file(f.s, f.o.r1) == kept)
        }

        /// Review: Sam's place on a share is pending again under the same link (the share rebuilt; the same with Sam
        /// removed and added again), while this device remembers that link as accepted. New audio comes: the download
        /// finds no place, the device accepts again and tries once more at once, and the audio arrives with no backoff.
        @Test func aPlacePendingAgainUnderTheSameLinkIsAcceptedAgainAtOnce() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            try await f.accept(on: f.s)
            await f.pointersAfterAccept([f.s])
            #expect(f.file(f.s, f.o.r1) != nil, "downloaded, its link remembered as accepted")
            let link = await f.o.audioShare(f.o.r1)?.url
            let k1 = try #require(f.copy(f.s, f.o.r1)).key

            let owner = try #require(f.o.a.shareTransport)
            try await owner.deleteAudioShare(f.o.r1)
            await f.ownerPasses()
            #expect(await f.o.audioShare(f.o.r1)?.url == link)
            #expect(await f.samOnShare(f.o.r1) == .pending, "pending again under the same link")

            let accepts = await f.s.recipientTransport!.audioShareAccepts
            try await f.replaceAudio(f.o.r1, with: Data("newer audio".utf8))
            await f.fetch([f.s])
            #expect(try Data(contentsOf: try #require(f.file(f.s, f.o.r1))) == Data("newer audio".utf8))
            #expect(await f.samOnShare(f.o.r1) == .accepted)
            #expect(await f.s.recipientTransport!.audioShareAccepts == accepts + 1, "accepted again")
            #expect(f.s.shared.audioState(copyKey: k1) != .failed)
            #expect(f.s.shared.audioRetryAt[k1] == nil, "no backoff")
        }

        /// Stop Receiving leaves every audio share of that owner first, then the zone share. The owner's pass then
        /// adds nobody back. With the audio leave failing, Stop Receiving still goes through, and the owner's next
        /// read of the zone's participants removes Sam from the audio shares (Sam is no longer on the zone share).
        @Test(arguments: [false, true])
        func stopReceivingLeavesTheAudioSharesFirst(_ audioLeaveFails: Bool) async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            try await f.accept(on: f.s)
            await f.pointersAfterAccept([f.s])
            #expect(await f.samOnShare(f.o.r1) == .accepted && f.file(f.s, f.o.r1) != nil)
            // Only the order of requests is read here: the person's own leave takes them off a share their pointer
            // still names, which `PrivacyWatch.found` counts against the owner.
            let watch = await PrivacyWatch(f.o, people: [F.recipient: f.o.sam])
            if audioLeaveFails { await f.o.cloud.failNextShare(.leaveAudioShares, with: .networkUnavailable) }
            let sender = try #require(f.s.shared.senders().first)
            #expect(try await f.s.shared.leave(ownerKey: sender.ownerKey, zoneName: sender.zoneName))
            let log = watch.log
            if !audioLeaveFails {
                let leaveAudio = try #require(log.firstIndex(of: "leaveAudioShares Audio"))
                let leave = try #require(log.firstIndex(of: "leave \(f.o.zone)"))
                #expect(leaveAudio < leave, "the audio shares first")
                for id in [f.o.r1, f.o.r2] { #expect(await f.samOnShare(id) == nil) }
            }
            #expect(f.s.shared.copies().isEmpty)

            // The owner reads an accepted zone's participants every `participantsInterval`: then Sam, gone from the
            // zone share, is in neither the add nor the keep set.
            f.o.clock.advance(ShareOwnerCoordinator.participantsInterval + 1)
            await f.ownerPasses()
            for id in [f.o.r1, f.o.r2] { #expect(await f.samOnShare(id) == nil, "nobody re-added") }
            #expect(f.o.a.sharing.personStatus(personID: f.o.sam) == .notInvited)
        }

        /// A pointer whose link is this account's own audio share (never written by an owner, but read from a zone):
        /// the accept is refused as the user's own share, the copy backs off, nothing downloads and nothing is removed;
        /// the user's own share is untouched.
        @Test func ownShareIsRefused() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.s.conditions.network = .metered
            try await f.accept(on: f.s)
            await f.pointersAfterAccept([f.s])
            // Sam's own recording, in Sam's own `Audio` zone, with Sam's own share on it.
            let data = Data("sam's own audio".utf8)
            let own = AudioDescriptor(recordingID: UUID(), format: .aac16kMono, bytes: Int64(data.count),
                                      sha256: FakeShareTransport.sha256(data), duration: 1)
            await f.o.cloud.injectAudio(account: F.recipient, own, data: data, created: f.o.clock.date)
            let samShares = FakeShareTransport(cloud: f.o.cloud, account: F.recipient, installID: "sam-own")
            let ownShare = try await samShares.ensureAudioShare(own.recordingID)
            let link = try #require(ownShare.url)
            try await f.rewritePointer(f.o.r1) { $0[ShareKey.url] = .string(link.absoluteString) }
            await f.fetch([f.s])
            let key = try #require(f.copy(f.s, f.o.r1)).key

            f.s.shared.downloadNow(copyKey: key)
            await f.s.shared.drain()
            #expect(f.s.shared.audioState(copyKey: key) == .failed)
            #expect(f.file(f.s, f.o.r1) == nil)
            #expect(await f.s.recipientTransport!.downloads == 0)
            let c = try #require(f.copy(f.s, f.o.r1))
            #expect(c.audioInCloud && c.audioSHA256 != nil && f.ids(f.s) == [f.o.r1, f.o.r2])
            #expect(await f.o.cloud.audioShare(owner: F.recipient, recordingID: own.recordingID) != nil)
            #expect(await f.o.cloud.audioShareAccepts == 0)
        }
    }
}
