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

    /// The owner's keyed copy check (`hasLiveOwnedCopy`, the share sheet's and the sharing line's per-copy state)
    /// and the count of changes to the set of live copies (`liveCopiesGeneration`, what a pass compares instead of
    /// reading every zone): it moves when a copy comes or goes, never for a content change or a tombstone seen again.
    @Test func liveCopiesAreCheckedByKeyAndTheirChangesCounted() throws {
        let store = try makeStore()
        func live(_ name: String, _ scope: SharingScope = Self.dev) throws -> Bool {
            try store.hasLiveOwnedCopy(scope, zoneName: Self.zone, recordName: name)
        }
        var g = store.liveCopiesGeneration
        func moved() -> Bool { defer { g = store.liveCopiesGeneration }; return store.liveCopiesGeneration != g }
        #expect(try !live("xr.a"))
        try store.recordOwnedCopy(Self.dev, zoneName: Self.zone, recordName: "xr.a", contentHash: "h1", writer: "w", pv: 1)
        #expect(try live("xr.a") && !live("xr.a", Self.prod) && !live("xa.a"))
        #expect(moved(), "a new copy")
        try store.recordOwnedCopy(Self.dev, zoneName: Self.zone, recordName: "xr.a", contentHash: "h2", writer: "w", pv: 1)
        #expect(!moved(), "a content change of a live copy")
        try store.tombstoneOwnedCopy(Self.dev, zoneName: Self.zone, recordName: "xr.a")
        #expect(try !live("xr.a"))
        #expect(moved(), "a copy deleted")
        try store.tombstoneOwnedCopy(Self.dev, zoneName: Self.zone, recordName: "xr.a")
        try store.tombstoneOwnedCopy(Self.dev, zoneName: Self.zone, recordName: "xr.gone")
        #expect(!moved(), "a tombstone seen again, or of a copy never seen")
        try store.recordOwnedCopy(Self.dev, zoneName: Self.zone, recordName: "xr.a", contentHash: "h3", writer: "w", pv: 1)
        #expect(try live("xr.a"))
        #expect(moved(), "a tombstone cleared")
        try store.dropOwnedCopies(Self.dev, zoneName: Self.zone, keeping: ["xr.a"])
        #expect(!moved(), "nothing dropped")
        try store.dropOwnedCopies(Self.dev, zoneName: Self.zone, keeping: [])
        #expect(try !live("xr.a"))
        #expect(moved(), "dropped by a full fetch")
        try store.recordOwnedCopy(Self.dev, zoneName: Self.zone, recordName: "xr.b", contentHash: "h", writer: "w", pv: 1)
        _ = moved()
        try store.deleteOwnedZone(Self.dev, zoneName: Self.zone)
        #expect(try !live("xr.b"))
        #expect(moved(), "the zone's copies deleted")
    }

    /// Plans and commits a sender removal, as a coordinator does (the received summaries would go in between).
    func removeSender(_ store: SharingStore, _ scope: SharingScope, zone: String = zone) throws -> SharedRemoval {
        let removal = try store.planSenderRemoval(scope, ownerKey: Self.owner, zoneName: zone)
        try store.commit(removal)
        return removal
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
        let removal = try removeSender(store, Self.dev)
        #expect(removal.copyKeys.count == 2)
        #expect(removal.senderKey == "acct-1|Development|\(Self.owner)|\(Self.zone)")
        #expect(try store.senders(Self.dev).isEmpty)
        #expect(try store.copies(Self.dev).isEmpty)
        for scope in [Self.prod, Self.other] {
            #expect(try store.senders(scope).count == 1)
            #expect(try store.copies(scope).count == 2)
        }
        // Removing again finds nothing, and committing the old plan again changes nothing.
        #expect(try store.planSenderRemoval(Self.dev, ownerKey: Self.owner, zoneName: Self.zone).isEmpty)
        try store.commit(removal)
        #expect(try store.context.fetchCount(FetchDescriptor<SharedCopy>()) == 4)
    }

    /// A removal names the (owner, recording) pairs no copy is left of, through any zone and in any pair (their
    /// received summary goes: `Library.store` has no account or environment), and the audio files no copy of any pair
    /// still names.
    @Test func aRemovalOrphansOnlyRecordingsWithNoCopyLeft() throws {
        let store = try makeStore()
        let zone2 = "Share-22222222-2222-4222-8222-222222222222"
        let a1 = "\(Self.r1.uuidString).m4a", a2 = "\(Self.r2.uuidString).m4a"
        // r1 reaches this pair through two zones of the same owner; r2 through one. The other environment also has
        // r2, naming the same audio file (shared names are still counted, though each copy has its own name now).
        try addCopy(store, Self.dev, recording: Self.r1, audio: a1)
        try addCopy(store, Self.dev, zone: zone2, recording: Self.r1, audio: a1)
        try addCopy(store, Self.dev, recording: Self.r2, audio: a2)
        try addCopy(store, Self.prod, recording: Self.r2, audio: a2)

        let first = try store.planCopyRemoval(Self.dev, ownerKey: Self.owner, zoneName: Self.zone,
                                              recordingIDs: [Self.r1, Self.r2])
        try store.commit(first)
        #expect(first.copyKeys.count == 2)
        #expect(first.senderKey == nil)
        // r1 is still here through zone 2; r2 is still copied in the other environment: nothing is orphaned.
        #expect(first.orphanedRecordings.isEmpty)
        // a1 is still named by zone 2's copy, a2 by the hidden pair's copy: no file is freed.
        #expect(first.freedAudioFiles.isEmpty)

        let second = try removeSender(store, Self.dev, zone: zone2)
        #expect(second.orphanedRecordings == [SharedRecordingRef(ownerKey: Self.owner, recordingID: Self.r1)])
        #expect(second.freedAudioFiles == [a1])
        #expect(try store.audioFileNamesInUse() == [a2])

        // The hidden pair's own removal, later, orphans r2.
        let third = try store.planCopyRemoval(Self.prod, ownerKey: Self.owner, zoneName: Self.zone, recordingIDs: [Self.r2])
        #expect(third.orphanedRecordings == [SharedRecordingRef(ownerKey: Self.owner, recordingID: Self.r2)])
        #expect(third.freedAudioFiles == [a2])
    }

    /// Removing B's copy of a recording keeps the received summary while account A still has a copy of it: one
    /// pair's server signal never removes the summary another pair's copy belongs to (account switch, or a Debug and a
    /// released build sharing one container).
    @Test func removingOneAccountsCopyKeepsTheSummaryAnotherAccountStillHas() throws {
        let store = try makeStore()
        let accountA = SharingScope(accountHash: "acct-A", environment: "Production")
        let accountB = SharingScope(accountHash: "acct-B", environment: "Production")
        try addCopy(store, accountA, recording: Self.r1)
        try addCopy(store, accountB, recording: Self.r1)
        let removal = try store.planCopyRemoval(accountB, ownerKey: Self.owner, zoneName: Self.zone, recordingIDs: [Self.r1])
        #expect(removal.copyKeys.count == 1)
        #expect(removal.orphanedRecordings.isEmpty)
        try store.commit(removal)
        #expect(try store.copies(accountA).count == 1)
        #expect(try store.copies(accountB).isEmpty)
    }

    /// A removal is planned before anything is deleted: interrupted before its commit (the app killed while the
    /// received summary is deleted in `Library.store`), the same server signal fetched again plans the same removal,
    /// orphans included. Committed in one save with the page's token, a failed save keeps both as they were.
    @Test func aRemovalFetchedAgainBeforeItsCommitPlansTheSame() throws {
        let store = try makeStore()
        try store.updateSender(Self.dev, ownerKey: Self.owner, zoneName: Self.zone) { $0.token = Data("t0".utf8) }
        try addCopy(store, Self.dev, recording: Self.r1, audio: "a.m4a")
        let planned = try store.planCopyRemoval(Self.dev, ownerKey: Self.owner, zoneName: Self.zone, recordingIDs: [Self.r1])
        #expect(planned.orphanedRecordings == [SharedRecordingRef(ownerKey: Self.owner, recordingID: Self.r1)])
        #expect(planned.freedAudioFiles == ["a.m4a"])
        // Not committed: nothing changed, and the signal fetched again plans the same.
        #expect(try store.copies(Self.dev).count == 1)
        #expect(try store.planCopyRemoval(Self.dev, ownerKey: Self.owner, zoneName: Self.zone, recordingIDs: [Self.r1])
                == planned)

        // A page whose save fails rolls the removal and the token back together.
        struct Failed: Error {}
        #expect(throws: Failed.self) {
            try store.inOneSave {
                try store.commit(planned)
                try store.updateSender(Self.dev, ownerKey: Self.owner, zoneName: Self.zone) { $0.token = Data("t1".utf8) }
                throw Failed()
            }
        }
        #expect(try store.copies(Self.dev).count == 1)
        #expect(try store.sender(Self.dev, ownerKey: Self.owner, zoneName: Self.zone)?.token == Data("t0".utf8))

        // Committed with the token in one save.
        try store.inOneSave {
            try store.commit(planned)
            try store.updateSender(Self.dev, ownerKey: Self.owner, zoneName: Self.zone) { $0.token = Data("t1".utf8) }
        }
        #expect(try store.copies(Self.dev).isEmpty)
        #expect(try store.sender(Self.dev, ownerKey: Self.owner, zoneName: Self.zone)?.token == Data("t1".utf8))
        #expect(!store.context.hasChanges)
    }

    /// Each copy has its own audio file name, derived from its key; releasing a copy's audio (a level drop below audio,
    /// or its `xa.` deleted) clears its audio fields and hands back the file only when no other copy names it.
    @Test func eachCopyHasItsOwnAudioFileAndReleasingCountsUsers() throws {
        let store = try makeStore()
        let zone2 = "Share-22222222-2222-4222-8222-222222222222"
        let k1 = SharingStore.copyKey(Self.dev, ownerKey: Self.owner, zoneName: Self.zone, recordingID: Self.r1)
        let k2 = SharingStore.copyKey(Self.dev, ownerKey: Self.owner, zoneName: zone2, recordingID: Self.r1)
        let k3 = SharingStore.copyKey(Self.prod, ownerKey: Self.owner, zoneName: Self.zone, recordingID: Self.r1)
        let names = [k1, k2, k3].map(SharingStore.audioFileName(copyKey:))
        #expect(Set(names).count == 3)
        #expect(names[0] == SharingStore.audioFileName(copyKey: k1))
        for name in names {
            #expect(name.hasSuffix(".m4a"))
            #expect(UUID(uuidString: String(name.dropLast(4))) != nil)
        }

        try addCopy(store, Self.dev, recording: Self.r1, audio: names[0])
        try addCopy(store, Self.dev, zone: zone2, recording: Self.r1, audio: names[1])
        // An older copy that shares a name with another (counted all the same).
        try addCopy(store, Self.prod, recording: Self.r1, audio: names[1])
        #expect(try store.releaseAudio(copyKey: k1) == names[0])
        let released = try #require(try store.copy(key: k1))
        #expect(released.audioFileName == nil && !released.audioInCloud && released.audioSHA256 == nil)
        #expect(try store.releaseAudio(copyKey: k1) == nil)
        #expect(try store.releaseAudio(copyKey: k2) == nil)       // the prod copy still names it
        #expect(try store.releaseAudio(copyKey: k3) == names[1])
        #expect(try store.releaseAudio(copyKey: "missing") == nil)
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
    /// seen again clearing it; a complete fetch from nil turns the live rows it did not list into tombstones (as a
    /// feed deletion does) and keeps tombstones; contested writes count; a deleted zone takes its rows with it, in
    /// this pair only.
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

        // A complete fetch from nil listed info and r2 only: r1 becomes a tombstone naming its last writer (another
        // device removed it), the a2 tombstone stays as it was.
        try store.dropOwnedCopies(Self.dev, zoneName: Self.zone, keeping: ["info", r2])
        rows = Dictionary(uniqueKeysWithValues: try store.ownedCopies(Self.dev, zoneName: Self.zone).map { ($0.recordName, $0) })
        #expect(rows.keys.sorted() == [a2, "info", r1, r2].sorted())
        #expect(rows[r1]?.isTombstone == true)
        #expect(rows[r1]?.deletedBy == "wA")
        #expect(rows[r1]?.deletedAt == Self.now)
        #expect(rows[r1]?.contested == 2)
        #expect(rows["info"]?.isTombstone == false && rows[r2]?.isTombstone == false)
        #expect(rows[a2]?.isTombstone == true && rows[a2]?.deletedBy == nil)
        #expect(try store.ownedCopies(Self.prod, zoneName: Self.zone).map(\.recordName) == [r1])
        #expect(try store.ownedCopies(Self.prod, zoneName: Self.zone).first?.isTombstone == false)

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

    /// The contested cap counts per launch: within a launch the count survives a write being recorded again, and the
    /// launch clean-up sets every pair's counts back to 0, so a record contested twice once is written again later.
    @Test func theContestedCountStartsAtZeroEachLaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sharing-contested-\(UUID().uuidString)",
                                                                                 isDirectory: true)
        let paths = AppPaths(root: root)
        try paths.prepare()
        try paths.prepareSharing()
        defer { try? FileManager.default.removeItem(at: root) }
        let r1 = "xr.\(Self.r1.uuidString)"
        do {
            let store = SharingStore(container: try SharingContainerFactory.make(inMemory: false, url: paths.sharingStoreURL),
                                     clock: .frozen(Self.now))
            try store.recordOwnedCopy(Self.dev, zoneName: Self.zone, recordName: r1, contentHash: "h1", writer: "wA", pv: 1)
            try store.recordOwnedCopy(Self.prod, zoneName: Self.zone, recordName: r1, contentHash: "h1", writer: "wA", pv: 1)
            #expect(try store.bumpContested(Self.dev, zoneName: Self.zone, recordName: r1) == 1)
            try store.recordOwnedCopy(Self.dev, zoneName: Self.zone, recordName: r1, contentHash: "h2", writer: "wB", pv: 1)
            #expect(try store.bumpContested(Self.dev, zoneName: Self.zone, recordName: r1) == 2)
            #expect(try store.bumpContested(Self.prod, zoneName: Self.zone, recordName: r1) == 1)
        }
        // The next launch: the store is opened again and cleaned up before the first pass.
        let store = SharingStore(container: try SharingContainerFactory.make(inMemory: false, url: paths.sharingStoreURL),
                                 clock: .frozen(Self.now))
        #expect(try store.ownedCopies(Self.dev, zoneName: Self.zone).first?.contested == 2)
        store.launchCleanUp(paths: paths)
        #expect(try store.ownedCopies(Self.dev, zoneName: Self.zone).first?.contested == 0)
        #expect(try store.ownedCopies(Self.prod, zoneName: Self.zone).first?.contested == 0)
        #expect(try store.ownedCopies(Self.dev, zoneName: Self.zone).first?.contentHash == "h2")
        #expect(try store.bumpContested(Self.dev, zoneName: Self.zone, recordName: r1) == 1)
        #expect(try store.resetContested() == 1)
        #expect(try store.resetContested() == 0)
    }

    // MARK: Recipient

    /// A copy is made unseen and received now, edited in place under one key (`updatedAt` moves, `receivedAt` stays),
    /// an edit that changes nothing leaves `updatedAt` alone, and its level and speakers read back.
    @Test func aCopyIsMadeOnceAndEditedInPlace() throws {
        let clock = TestClock()
        let t0 = clock.date
        let store = SharingStore(container: try SharingContainerFactory.make(inMemory: true, url: nil), clock: clock.appClock)
        let speakers = [SharedSpeaker(key: "S1", ordinal: 1, colourSlot: 0, name: "Sam", auto: false)]
        let key = try store.updateCopy(Self.dev, ownerKey: Self.owner, zoneName: Self.zone, recordingID: Self.r1,
                                       level: .summary, createdAt: Self.now, duration: 20, contentHash: "h1") { _ in }
        clock.advance(60)
        let t1 = clock.date
        let again = try store.updateCopy(Self.dev, ownerKey: Self.owner, zoneName: Self.zone, recordingID: Self.r1,
                                         level: .summary, createdAt: Self.now, duration: 20, contentHash: "h1") {
            $0.levelRaw = ShareLevel.transcript.rawValue
            $0.speakersJSON = ShareCopyContent.encodeSpeakers(speakers)
            $0.contentHash = "h2"
        }
        #expect(key == again)
        let copy = try #require(try store.copy(key: key))
        #expect(copy.isUnseen)
        #expect(copy.receivedAt == t0)
        #expect(copy.updatedAt == t1)
        // The same values again (a page fetched twice) change nothing.
        clock.advance(60)
        try store.updateCopy(Self.dev, ownerKey: Self.owner, zoneName: Self.zone, recordingID: Self.r1,
                             level: .summary, createdAt: Self.now, duration: 20, contentHash: "h1") {
            if $0.contentHash != "h2" { $0.contentHash = "h2" }
        }
        #expect(copy.updatedAt == t1)
        #expect(copy.isUnseen)
        #expect(copy.level == .transcript)
        #expect(copy.speakers == speakers)
        #expect(copy.contentHash == "h2")
        #expect(try store.context.fetchCount(FetchDescriptor<SharedCopy>()) == 1)
        copy.levelRaw = "fromANewerBuild"
        #expect(copy.level == nil)
    }

    /// Opening an item marks every copy of that owner's recording seen in the visible pair (M24 review): the lists
    /// fold copies from two zones of one owner into one item, unseen while any copy is. Another recording, another
    /// owner's copy of the same recording id, and the same copies in another account or environment stay unseen.
    @Test func markSeenMarksEveryCopyOfTheOwnersRecordingInThePair() throws {
        let store = try makeStore()
        let zoneB = "Share-22222222-2222-4222-8222-222222222222"
        let a = try addCopy(store, Self.dev, recording: Self.r1)
        let b = try addCopy(store, Self.dev, zone: zoneB, recording: Self.r1)
        let otherRecording = try addCopy(store, Self.dev, recording: Self.r2)
        let otherOwner = try addCopy(store, Self.dev, owner: "owner-key-2", recording: Self.r1)
        let hidden = try [Self.prod, Self.other].map { try addCopy(store, $0, recording: Self.r1) }
        func unseen(_ key: String) throws -> Bool { try #require(try store.copy(key: key)).isUnseen }

        #expect(try store.markSeen(Self.dev, ownerKey: Self.owner, recordingID: Self.r1))
        #expect(try !unseen(a) && !unseen(b), "both zones' copies of that recording")
        #expect(try unseen(otherRecording) && unseen(otherOwner))
        for key in hidden { #expect(try unseen(key), "another pair's copy stays unseen") }
        #expect(try !store.markSeen(Self.dev, ownerKey: Self.owner, recordingID: Self.r1), "nothing left to mark")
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
