import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// The recipient side of the shared transcript (M25 review): the player lets go of every shared audio file the
    /// coordinator deletes (a withdrawal, a level below audio, new audio), exported text goes with its copy, removals
    /// are announced only for copies still gone and are capped, an opened copy's audio downloads whatever its age, and
    /// the banner's wait (with its free-space query) is worked out only when it is shown.
    @Suite("Sync: shared transcript, recipient side")
    @MainActor
    struct SharedTranscriptRecipientTests {
        typealias F = RecipientFixture

        /// A player with `url` loaded and playing, on a scripted backend.
        func playing(_ url: URL) throws -> PlaybackController {
            let player = PlaybackController(backend: { _ in ScriptedBackend(duration: 30) })
            try player.load(url: url)
            player.play()
            return player
        }

        // MARK: The player and deleted files

        /// The sender lowers the copies below audio: their files are deleted and reported, and a player that was
        /// playing one stops and unloads it (as `AppEnvironment` wires `onAudioFilesDeleted`).
        @Test func aLevelDropUnloadsThePlayer() async throws {
            let f = try await F.make(level: .audio)
            defer { f.cleanup() }
            await f.settleAll()
            let url1 = f.s.paths.sharedAudioURL(fileName: try #require(f.copy(f.s, f.o.r1)?.audioFileName))
            let player = try playing(url1)
            var deleted: [URL] = []
            f.s.shared.onAudioFilesDeleted = { urls in
                deleted += urls
                for url in urls { player.unload(url: url) }
            }

            try f.o.a.store.setShare(personID: f.o.sam, target: .tag(f.o.work), level: .transcript)
            await f.o.a.sync.syncNow()
            await f.settleAll()
            #expect(f.copy(f.s, f.o.r1)?.level == .transcript && f.copy(f.s, f.o.r1)?.audioFileName == nil)
            #expect(!FileManager.default.fileExists(atPath: url1.path))
            #expect(deleted.contains(url1))
            #expect(!player.isPlaying && player.loadedURL == nil, "nothing plays audio the sender stopped sharing")
            #expect(f.s.shared.audioState(copyKey: try #require(f.copy(f.s, f.o.r1)).key) == .none)
        }

        /// New audio for a copy (another sha256) under the same file name: the old file is reported before the new
        /// one downloads, so a player that held it reads the new file on its next load.
        @Test func newAudioUnloadsTheOldFileFirst() async throws {
            let f = try await F.make(level: .audio)
            defer { f.cleanup() }
            await f.settleAll()
            let old = try #require(f.copy(f.s, f.o.r1)?.audioFileName)
            let oldURL = f.s.paths.sharedAudioURL(fileName: old)
            let player = try playing(oldURL)
            var deleted: [URL] = []
            f.s.shared.onAudioFilesDeleted = { urls in
                deleted += urls
                for url in urls { player.unload(url: url) }
            }
            let name = f.o.xa(f.o.r1)
            let record = try #require(await f.o.cloud.shareRecords(owner: OwnerFixture.account, zoneName: f.o.zone)?[name])
            let data = Data("other audio bytes".utf8)
            var fields = record.fields
            fields[ShareKey.audio] = .asset(data)
            fields[ShareKey.sha256] = .string(FakeShareTransport.sha256(data))
            fields[ShareKey.bytes] = .int(Int64(data.count))
            fields[ShareKey.contentHash] = .string(SharedWithMeCoordinator.computedHash(
                ShareFetchedRecord(recordName: name, recordType: record.type, fields: fields)))
            await f.o.cloud.injectShareRecord(owner: OwnerFixture.account, zoneName: f.o.zone, name: name,
                                              type: record.type, fields: fields)
            await f.fetch([f.s])
            #expect(deleted == [oldURL])
            #expect(!player.isPlaying && player.loadedURL == nil)
            let new = try #require(f.copy(f.s, f.o.r1)?.audioFileName)
            #expect(new == old, "the same name: only the unload makes a later load read the new bytes")
            #expect(try Data(contentsOf: f.s.paths.sharedAudioURL(fileName: new)) == data)
        }

        /// A fetch that deletes no audio file reports nothing.
        @Test func noDeleteNoReport() async throws {
            let f = try await F.make(level: .audio)
            defer { f.cleanup() }
            await f.settleAll()
            var reports = 0
            f.s.shared.onAudioFilesDeleted = { _ in reports += 1 }
            try f.o.a.store.rename(id: f.o.r1, title: "Renamed")
            await f.o.a.sync.syncNow()
            await f.settleAll()
            #expect(f.copy(f.s, f.o.r1)?.title == "Renamed")
            #expect(reports == 0)
        }

        // MARK: Exported text goes with the copy

        enum Gone: CaseIterable { case recordDeleted, zoneDeleted, leave }

        /// Share… and Export… files of a copy are deleted when the copy goes: the owner deletes its record, the owner
        /// deletes the zone, or the user stops receiving. The export of a copy that stays is kept.
        @Test(arguments: Gone.allCases)
        func exportsGoWithTheirCopy(_ how: Gone) async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("shared-exports-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try await TranscriptExport.$temporaryRootOverride.withValue(root) {
                @MainActor func export(_ id: UUID) throws -> URL {
                    let copy = try #require(f.copy(f.r, id))
                    let document = try TranscriptDocument.decode(try #require(copy.transcriptData))
                    return try SharedCopyText.export(SharedCopyText.Source(copy), document: document, hideFillers: false)
                        .writeTemporaryFile()
                }
                let one = try export(f.o.r1), two = try export(f.o.r2)
                #expect(FileManager.default.fileExists(atPath: one.path) && FileManager.default.fileExists(atPath: two.path))
                switch how {
                case .recordDeleted:
                    try f.o.a.store.removeTag(f.o.work, fromRecordings: [f.o.r1])
                    await f.o.a.sync.syncNow()
                    await f.o.settleSharing()
                    await f.fetch([f.r])
                case .zoneDeleted:
                    await f.o.cloud.deleteShareZone(owner: OwnerFixture.account, zoneName: f.o.zone)
                    await f.fetch([f.r])
                case .leave:
                    let sender = try #require(f.r.shared.senders().first)
                    #expect(try await f.r.shared.leave(ownerKey: sender.ownerKey, zoneName: sender.zoneName))
                    await f.r.shared.drain()
                }
                #expect(f.copy(f.r, f.o.r1) == nil)
                #expect(!FileManager.default.fileExists(atPath: one.path), "the gone copy's export is deleted")
                #expect(FileManager.default.fileExists(atPath: two.path) == (how == .recordDeleted),
                        "a copy that stays keeps its export")
            }
        }

        // MARK: Removals for the views

        /// A copy withdrawn and shared again under the same key before the views took the removal is no withdrawal:
        /// `takeRemovals` keeps only copies still gone. A removal names its sender.
        @Test func aCopyBackAgainIsNoWithdrawal() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            try f.o.a.store.removeTag(f.o.work, fromRecordings: [f.o.r1])
            await f.o.a.sync.syncNow()
            await f.settleAll()
            let key = f.r.shared.pendingRemovals.flatMap(\.keys).first
            #expect(key != nil && f.r.shared.pendingRemovals.last?.ownerKey == f.ownerKey)
            #expect(f.r.shared.pendingRemovals.last?.wholeSender == false)

            try f.o.a.store.addTag(f.o.work, toRecordings: [f.o.r1])
            await f.o.a.sync.syncNow()
            await f.settleAll()
            #expect(f.copy(f.r, f.o.r1)?.key == key, "shared again under the same key")
            #expect(f.r.shared.takeRemovals().isEmpty, "nothing to announce for a copy that is here")
            #expect(f.r.shared.pendingRemovals.isEmpty && f.r.shared.recentRemoval == nil)

            // Withdrawn for good: announced, with its sender.
            try f.o.a.store.removeTag(f.o.work, fromRecordings: [f.o.r1])
            await f.o.a.sync.syncNow()
            await f.settleAll()
            let taken = f.r.shared.takeRemovals()
            #expect(taken.count == 1 && taken.first?.keys == [key!] && taken.first?.ownerKey == f.ownerKey)
        }

        /// Removals wait for the views at most `pendingRemovalsCap` deep (the Mac fetches with no window open); the
        /// newest stay.
        @Test func pendingRemovalsAreCapped() async throws {
            let f = try await F.make(accept: false)
            defer { f.cleanup() }
            let cap = SharedWithMeCoordinator.pendingRemovalsCap
            for i in 0..<(cap + 5) {
                f.r.shared.noteRemoval(SharedRemovalNotice(senderName: "Sam", keys: ["gone-\(i)"], wholeSender: false))
            }
            #expect(f.r.shared.pendingRemovals.count == cap)
            let taken = f.r.shared.takeRemovals()
            #expect(taken.count == cap && taken.first?.keys == ["gone-5"] && taken.last?.keys == ["gone-\(cap + 4)"])
            #expect(f.r.shared.takeRemovals().isEmpty)
        }

        // MARK: Old copies and the banner's wait

        /// The iPhone downloads copies older than 30 days only once their transcript is opened (then on Wi-Fi by
        /// itself, as audio sync does for the user's own older recordings), so the banner's "It downloads on Wi-Fi."
        /// holds on the screen that shows it. The Mac downloads them all.
        @Test func anOldCopyDownloadsOnTheIPhoneOnceOpened() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.o.clock.advance(40 * 86_400)
            try await f.accept(on: f.r)
            try await f.accept(on: f.s)
            await f.settleAll()
            #expect(f.s.shared.copies().allSatisfy { $0.audioFileName != nil }, "Mac: every copy, whatever its age")
            #expect(f.r.shared.copies().allSatisfy { $0.audioFileName == nil }, "iPhone: older than 30 days")
            let one = try #require(f.copy(f.r, f.o.r1))
            #expect(f.r.shared.audioState(copyKey: one.key) == .inICloud(bytes: one.audioBytes, wait: .network))

            f.r.shared.transcriptOpened(copyKey: one.key)
            await f.r.shared.drain()
            #expect(f.copy(f.r, f.o.r1)?.audioFileName != nil, "opened on Wi-Fi: it downloads by itself")
            #expect(f.copy(f.r, f.o.r2)?.audioFileName == nil, "the other old copy still waits")

            // Opened on mobile data: it waits for Wi-Fi, as the banner says, then goes by itself.
            let two = try #require(f.copy(f.r, f.o.r2))
            f.r.conditions.network = .metered
            f.r.shared.transcriptOpened(copyKey: two.key)
            await f.r.shared.drain()
            #expect(f.copy(f.r, f.o.r2)?.audioFileName == nil)
            #expect(f.r.shared.audioState(copyKey: two.key) == .inICloud(bytes: two.audioBytes, wait: .network))
            f.r.conditions.network = .unmetered
            f.r.shared.pumpDownloads()
            await f.r.shared.drain()
            #expect(f.copy(f.r, f.o.r2)?.audioFileName != nil)
        }

        /// An opened copy downloads before the rest: the iPhone has a recent copy waiting too (newest first, within
        /// its 30 days), and the old copy the user opened goes first once Wi-Fi is back.
        @Test func anOpenedCopyDownloadsBeforeTheRest() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.o.clock.advance(40 * 86_400)
            let recent = try f.o.a.record([SyncVoices.karan(40)])
            try f.o.a.store.addTag(f.o.work, toRecordings: [recent])
            await f.o.a.sync.syncNow()
            await f.o.settleSharing()
            f.r.conditions.network = .metered   // nothing goes by itself yet
            try await f.accept(on: f.r)
            await f.pointersAfterAccept([f.r])
            #expect(f.copy(f.r, recent)?.audioInCloud == true && f.copy(f.r, recent)?.audioFileName == nil)
            let old = try #require(f.copy(f.r, f.o.r1))
            #expect(old.audioInCloud && old.audioFileName == nil)
            f.r.shared.transcriptOpened(copyKey: old.key)
            await f.r.shared.drain()
            #expect(await f.r.recipientTransport!.downloadedRecordingIDs.isEmpty, "mobile data: the opened copy waits")

            f.r.conditions.network = .unmetered
            f.r.shared.pumpDownloads()
            await f.r.shared.drain()
            #expect(await f.r.recipientTransport!.downloadedRecordingIDs == [f.o.r1, recent],
                    "the opened old copy first, then the recent one; the other old copy waits")
            #expect(f.copy(f.r, f.o.r2)?.audioFileName == nil)
        }

        /// The banner's wait: the network, Low Power Mode, then room on this device; the free space is asked
        /// only while the banner shows a wait, never once the audio is here.
        @Test func theWaitSaysLowPowerNetworkOrRoom() async throws {
            let f = try await F.make(level: .audio, accept: false)
            defer { f.cleanup() }
            f.r.conditions.network = .metered
            try await f.accept(on: f.r)
            await f.settleAll()
            let c = try #require(f.copy(f.r, f.o.r1))
            func wait() -> SharedAudioState { f.r.shared.audioState(copyKey: c.key) }
            #expect(wait() == .inICloud(bytes: c.audioBytes, wait: .network))
            f.r.conditions.network = .unmetered
            f.r.conditions.lowPowerMode = true
            #expect(wait() == .inICloud(bytes: c.audioBytes, wait: .lowPower))
            f.r.conditions.lowPowerMode = false
            f.r.conditions.free = 10   // bytes: no room for the file and its margin
            #expect(wait() == .inICloud(bytes: c.audioBytes, wait: .room))
            f.r.conditions.free = nil
            #expect(wait() == .inICloud(bytes: c.audioBytes, wait: .network))

            f.r.shared.downloadNow(copyKey: c.key)
            await f.r.shared.drain()
            #expect(wait().playableURL != nil)
            let asked = f.r.conditions.freeQueries
            for _ in 0..<5 { _ = wait() }
            #expect(f.r.conditions.freeQueries == asked, "no free-space query while the audio is here")
        }
    }
}
