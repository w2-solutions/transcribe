import Foundation
import SwiftData
import Testing
@testable import TranscribeKit

/// The writer of `Sharing.store` (`sharing.md`): every row keyed by (account, environment), rows of another pair kept
/// and hidden, never deleted; the owner's zone caches and tombstones; the recipient's senders and copies, and what a
/// removal leaves to do (received summaries, audio files); the launch clean-up.
@Suite("Sharing: store")
@MainActor
struct SharingStoreTests {
    static let now = Date(timeIntervalSince1970: 1_764_000_000)
    static let dev = SharingScope(accountHash: "acct-1", environment: "Development")
    static let prod = SharingScope(accountHash: "acct-1", environment: "Production")
    static let other = SharingScope(accountHash: "acct-2", environment: "Development")
    static let owner = "owner-key-1", zone = "Share-11111111-1111-4111-8111-111111111111"
    static let r1 = UUID(uuidString: "C0000000-0000-4000-8000-000000000001")!
    static let r2 = UUID(uuidString: "C0000000-0000-4000-8000-000000000002")!

    func makeStore() throws -> SharingStore {
        SharingStore(container: try SharingContainerFactory.make(inMemory: true, url: nil), clock: .frozen(Self.now))
    }

    /// A copy of `recording` from one zone, with an optional downloaded audio file.
    @discardableResult
    func addCopy(_ store: SharingStore, _ scope: SharingScope, owner: String = owner, zone: String = zone,
                 recording: UUID, audio: String? = nil, title: String = "T") throws -> String {
        try store.updateCopy(scope, ownerKey: owner, zoneName: zone, recordingID: recording, level: .audio,
                             createdAt: Self.now, duration: 20, contentHash: "h") {
            $0.title = title
            $0.audioFileName = audio
            $0.audioInCloud = audio != nil
        }
    }

    // MARK: Keys

    @Test func aFakeICloudHasNoEnvironment() {
        #expect(SharingScope(accountHash: "a", environment: nil).environment == SharingScope.noEnvironment)
        #expect(SharingScope(accountHash: "a", environment: nil) != SharingScope(accountHash: "a", environment: "Development"))
        #expect(SharingStore.copyKey(Self.dev, ownerKey: "o", zoneName: "z", recordingID: Self.r1)
                == "acct-1|Development|o|z|\(Self.r1.uuidString)")
    }

    /// Senders, copies, cursors and owned zones of one (account, environment) are seen only through it: another
    /// account and the other environment each see their own, though the owner, zone and recording are the same.
    @Test func rowsAreKeyedByAccountAndEnvironment() throws {
        let store = try makeStore()
        for (scope, name) in [(Self.dev, "Sam (dev)"), (Self.prod, "Sam (prod)"), (Self.other, "Sam (other)")] {
            try store.updateSender(scope, ownerKey: Self.owner, zoneName: Self.zone) { $0.senderName = name }
            try addCopy(store, scope, recording: Self.r1, title: name)
            try store.setSharedDatabaseToken(scope, Data(name.utf8))
            try store.updateOwnedZone(scope, zoneName: Self.zone) { $0.shareExists = true; $0.token = Data(name.utf8) }
            try store.recordOwnedCopy(scope, zoneName: Self.zone, recordName: "info", contentHash: name, writer: "w", pv: 1)
        }
        for (scope, name) in [(Self.dev, "Sam (dev)"), (Self.prod, "Sam (prod)"), (Self.other, "Sam (other)")] {
            #expect(try store.senders(scope).map(\.senderName) == [name])
            #expect(try store.copies(scope).map(\.title) == [name])
            #expect(try store.copies(scope, ownerKey: Self.owner, zoneName: Self.zone).count == 1)
            #expect(try store.sharedDatabaseToken(scope) == Data(name.utf8))
            #expect(try store.ownedZones(scope).map(\.token) == [Data(name.utf8)])
            #expect(try store.ownedCopies(scope, zoneName: Self.zone).map(\.contentHash) == [name])
        }
        #expect(try store.senders(SharingScope(accountHash: "acct-3", environment: "Development")).isEmpty)
        #expect(try store.context.fetchCount(FetchDescriptor<SharedCopy>()) == 3)
    }

    /// Removing a sender (an explicit server signal for that pair) removes only that pair's sender and copies: the
    /// same owner's zone seen by another account or in the other environment is kept, hidden from this pair.
    @Test func hiddenPairsAreKeptWhenAPairRemovesItsSender() throws {
        let store = try makeStore()
        for scope in [Self.dev, Self.prod, Self.other] {
            try store.updateSender(scope, ownerKey: Self.owner, zoneName: Self.zone) { $0.senderName = "Sam" }
            try addCopy(store, scope, recording: Self.r1)
            try addCopy(store, scope, recording: Self.r2)
        }
        let removal = try store.removeSender(Self.dev, ownerKey: Self.owner, zoneName: Self.zone)
        #expect(removal.copyKeys.count == 2)
        #expect(try store.senders(Self.dev).isEmpty)
        #expect(try store.copies(Self.dev).isEmpty)
        for scope in [Self.prod, Self.other] {
            #expect(try store.senders(scope).count == 1)
            #expect(try store.copies(scope).count == 2)
        }
        // Removing again finds nothing.
        #expect(try store.removeSender(Self.dev, ownerKey: Self.owner, zoneName: Self.zone).isEmpty)
    }

    /// A removal names the (owner, recording) pairs this pair has no copy of any more, through any zone (their
    /// received summary goes), and the audio files no copy of any pair still names (hidden pairs' included).
    @Test func aRemovalOrphansOnlyRecordingsWithNoCopyLeft() throws {
        let store = try makeStore()
        let zone2 = "Share-22222222-2222-4222-8222-222222222222"
        let a1 = "\(Self.r1.uuidString).m4a", a2 = "\(Self.r2.uuidString).m4a"
        // r1 reaches this pair through two zones of the same owner; r2 through one. The other environment also has
        // r2 with the same audio file name.
        try addCopy(store, Self.dev, recording: Self.r1, audio: a1)
        try addCopy(store, Self.dev, zone: zone2, recording: Self.r1, audio: a1)
        try addCopy(store, Self.dev, recording: Self.r2, audio: a2)
        try addCopy(store, Self.prod, recording: Self.r2, audio: a2)

        let first = try store.removeCopies(Self.dev, ownerKey: Self.owner, zoneName: Self.zone,
                                           recordingIDs: [Self.r1, Self.r2])
        #expect(first.copyKeys.count == 2)
        // r1 is still here through zone 2; r2 has no copy left for this pair (the other environment's does not count).
        #expect(first.orphanedRecordings == [SharedRecordingRef(ownerKey: Self.owner, recordingID: Self.r2)])
        // a1 is still named by zone 2's copy, a2 by the hidden pair's copy: no file is freed.
        #expect(first.freedAudioFiles.isEmpty)

        let second = try store.removeSender(Self.dev, ownerKey: Self.owner, zoneName: zone2)
        #expect(second.orphanedRecordings == [SharedRecordingRef(ownerKey: Self.owner, recordingID: Self.r1)])
        #expect(second.freedAudioFiles == [a1])
        #expect(try store.audioFileNamesInUse() == [a2])
    }

    /// At launch the scratch folders are emptied and a `SharedAudio/` file goes only when no copy of any pair names
    /// it: a hidden pair's audio is kept.
    @Test func launchCleanUpNeverDeletesAHiddenPairsAudio() throws {
        let paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("sharing-store-\(UUID().uuidString)", isDirectory: true))
        try paths.prepare()
        try paths.prepareSharing()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try makeStore()
        let mine = "\(Self.r1.uuidString).m4a", hidden = "\(Self.r2.uuidString).m4a", stray = "\(UUID().uuidString).m4a"
        try addCopy(store, Self.dev, recording: Self.r1, audio: mine)
        try addCopy(store, Self.other, recording: Self.r2, audio: hidden)
        for name in [mine, hidden, stray] { try Data("x".utf8).write(to: paths.sharedAudioURL(fileName: name)) }
        let part = paths.sharedIncomingDirectory.appendingPathComponent("\(mine).part")
        try Data("x".utf8).write(to: part)

        #expect(store.launchCleanUp(paths: paths) == [stray])
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: paths.sharedAudioURL(fileName: mine).path))
        #expect(fm.fileExists(atPath: paths.sharedAudioURL(fileName: hidden).path))
        #expect(!fm.fileExists(atPath: paths.sharedAudioURL(fileName: stray).path))
        #expect(!fm.fileExists(atPath: part.path))
        #expect(try store.copies(Self.other).count == 1)
    }

    // MARK: Owner

    /// What a zone holds: a record seen or written, a tombstone naming its last writer when it is deleted, a record
    /// seen again clearing it; a complete fetch from nil drops the live rows it did not list and keeps tombstones;
    /// contested writes count; a deleted zone takes its rows with it, in this pair only.
    @Test func ownedCopiesTombstonesAndServerTruth() throws {
        let store = try makeStore()
        let r1 = "xr.\(Self.r1.uuidString)", r2 = "xr.\(Self.r2.uuidString)", a2 = "xa.\(Self.r2.uuidString)"
        try store.recordOwnedCopy(Self.dev, zoneName: Self.zone, recordName: "info", contentHash: "i", writer: "wA", pv: 1)
        try store.recordOwnedCopy(Self.dev, zoneName: Self.zone, recordName: r1, contentHash: "h1", writer: "wA", pv: 1)
        try store.recordOwnedCopy(Self.dev, zoneName: Self.zone, recordName: r2, contentHash: "h2", writer: "wB", pv: 1)
        try store.recordOwnedCopy(Self.prod, zoneName: Self.zone, recordName: r1, contentHash: "p", writer: "wA", pv: 1)

        try store.tombstoneOwnedCopy(Self.dev, zoneName: Self.zone, recordName: r2)
        try store.tombstoneOwnedCopy(Self.dev, zoneName: Self.zone, recordName: a2)   // never seen here
        var rows = Dictionary(uniqueKeysWithValues: try store.ownedCopies(Self.dev, zoneName: Self.zone).map { ($0.recordName, $0) })
        #expect(rows[r2]?.isTombstone == true)
        #expect(rows[r2]?.deletedBy == "wB")
        #expect(rows[r2]?.deletedAt == Self.now)
        #expect(rows[a2]?.isTombstone == true)
        #expect(rows[a2]?.deletedBy == nil)
        #expect(rows[r1]?.parsedName == .recording(Self.r1))
        #expect(rows["info"]?.parsedName == .info)

        // Written again (by another device, newer projector): the tombstone clears.
        try store.recordOwnedCopy(Self.dev, zoneName: Self.zone, recordName: r2, contentHash: "h2b", writer: "wC", pv: 2)
        rows = Dictionary(uniqueKeysWithValues: try store.ownedCopies(Self.dev, zoneName: Self.zone).map { ($0.recordName, $0) })
        #expect(rows[r2]?.isTombstone == false)
        #expect(rows[r2]?.writer == "wC")
        #expect(rows[r2]?.pv == 2)
        #expect(rows[r2]?.deletedBy == nil)

        #expect(try store.bumpContested(Self.dev, zoneName: Self.zone, recordName: r1) == 1)
        #expect(try store.bumpContested(Self.dev, zoneName: Self.zone, recordName: r1) == 2)

        // A complete fetch from nil listed info and r2 only: r1 goes, the a2 tombstone stays.
        try store.dropOwnedCopies(Self.dev, zoneName: Self.zone, keeping: ["info", r2])
        #expect(try store.ownedCopies(Self.dev, zoneName: Self.zone).map(\.recordName) == [a2, "info", r2].sorted())
        #expect(try store.ownedCopies(Self.prod, zoneName: Self.zone).map(\.recordName) == [r1])

        try store.updateOwnedZone(Self.dev, zoneName: Self.zone) { $0.problemRaw = OwnedZoneProblem.changedOutside.rawValue }
        #expect(try store.ownedZone(Self.dev, zoneName: Self.zone)?.problem == .changedOutside)
        try store.updateOwnedZone(Self.dev, zoneName: Self.zone) { $0.problemRaw = "fromANewerBuild" }
        #expect(try store.ownedZone(Self.dev, zoneName: Self.zone)?.problem == nil)

        try store.updateOwnedZone(Self.prod, zoneName: Self.zone) { $0.shareExists = true }
        try store.deleteOwnedZone(Self.dev, zoneName: Self.zone)
        #expect(try store.ownedZone(Self.dev, zoneName: Self.zone) == nil)
        #expect(try store.ownedCopies(Self.dev, zoneName: Self.zone).isEmpty)
        #expect(try store.ownedZone(Self.prod, zoneName: Self.zone)?.shareExists == true)
        #expect(try store.ownedCopies(Self.prod, zoneName: Self.zone).count == 1)
    }

    // MARK: Recipient

    /// A copy is made unseen and received now, edited in place under one key, and its level and speakers read back.
    @Test func aCopyIsMadeOnceAndEditedInPlace() throws {
        let store = try makeStore()
        let speakers = [SharedSpeaker(key: "S1", ordinal: 1, colourSlot: 0, name: "Sam", auto: false)]
        let key = try store.updateCopy(Self.dev, ownerKey: Self.owner, zoneName: Self.zone, recordingID: Self.r1,
                                       level: .summary, createdAt: Self.now, duration: 20, contentHash: "h1") { _ in }
        let again = try store.updateCopy(Self.dev, ownerKey: Self.owner, zoneName: Self.zone, recordingID: Self.r1,
                                         level: .summary, createdAt: Self.now, duration: 20, contentHash: "h1") {
            $0.levelRaw = ShareLevel.transcript.rawValue
            $0.speakersJSON = ShareCopyContent.encodeSpeakers(speakers)
            $0.contentHash = "h2"
        }
        #expect(key == again)
        let copy = try #require(try store.copy(key: key))
        #expect(copy.isUnseen)
        #expect(copy.receivedAt == Self.now)
        #expect(copy.updatedAt == Self.now)
        #expect(copy.level == .transcript)
        #expect(copy.speakers == speakers)
        #expect(copy.contentHash == "h2")
        #expect(try store.context.fetchCount(FetchDescriptor<SharedCopy>()) == 1)
        copy.levelRaw = "fromANewerBuild"
        #expect(copy.level == nil)
    }

    /// The writer salt is made once per install and kept.
    @Test func theWriterSaltIsMadeOnce() throws {
        let store = try makeStore()
        let salt = try store.writerSalt()
        #expect(salt.count >= 32)
        #expect(try store.writerSalt() == salt)
        #expect(try store.context.fetchCount(FetchDescriptor<SharingInstall>()) == 1)
        #expect(try makeStore().writerSalt() != salt)
    }
}
