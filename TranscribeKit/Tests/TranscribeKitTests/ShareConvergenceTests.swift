import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// A seeded random run of sharing (`sharing-status.md` "Test plan", `ShareConvergenceTests`): two owner devices (A an
/// iPhone, B a Mac, both running the share owner) and two recipient devices of Sam (R an iPhone, S a Mac, sync on).
/// Each step is one of: a share set, raised, lowered or removed (a tag or a recording, Sam or Priya); a recording
/// tagged or untagged, renamed, made or deleted; a sync round and the owner's passes on one owner device; a fetch on one
/// recipient device; the recipient's own summary written; a relaunch of any device; one failed share request; one
/// failed `Library` sync with the network down; on the recipient's side, Sam revoked and invited again (one device
/// fetching in between, then accepting), a device leaving and accepting again, every token expired (a from-nil listing
/// and probes), the zone reported deleted for a reason that never removes, and an account switch on one device and back.
/// Then everything settles with no failures (held removals confirmed, the remote-removal wait run out), and at
/// quiescence:
/// - each person's zone holds exactly what both owners project (`info` and every `xr.`, by content hash; an `xa.` for
///   every recording shared at the audio level);
/// - each recipient device's copies equal Sam's zone (the same recordings and content hashes, audio in iCloud exactly
///   where there is an `xa.`);
/// - shared audio is the owner's one copy: each person is on a recording's audio share exactly when it is at the audio
///   level for them and they accepted their zone share (nobody only invited is on any), there is one blob per
///   recording (all in `Audio`, none in the default zone), no `xa.` holds an asset, and every file a recipient device
///   downloaded has the owner's sha256;
/// - a recipient's own summary is only of a recording it has a copy of, and every own summary written whose recording
///   both devices kept a copy of ever since is still there (no over-deletion);
/// - a few more rounds write nothing, on the server or in any copy.
@MainActor
struct ShareConvergenceRun {
    static let owner = OwnerFixture.account
    static let recipient = OwnerFixture.recipient

    let seed: UInt64
    let operations: Int
    var rng: SeededRNG
    let f: RecipientFixture
    let priya: UUID
    var recordings: [UUID]
    var log: [String] = []
    /// Own summaries written (case 10) whose recording every recipient device has held a copy of since: they must
    /// still be there at the end.
    var ownKept: Set<UUID> = []
    /// The most copies a recipient device showed after a step (the run is not vacuous).
    var mostCopies = 0
    /// The copies both recipient devices held just before quiescence, and how many own summaries `ownKept` followed
    /// into it (the no-over-deletion check is not vacuous; quiescence may still remove a copy legitimately).
    var commonBeforeQuiesce = 0
    var ownTracked = 0
    /// The most audio files a recipient device held after a step (downloads happened in the run).
    var mostFiles = 0

    init(seed: UInt64, operations: Int) async throws {
        self.seed = seed
        self.operations = operations
        rng = SeededRNG(seed: seed)
        f = try await RecipientFixture.make(level: .transcript, recipientSync: true)
        let o = f.o
        priya = try o.a.store.createPerson(label: "Priya", senderName: "Liam")
        try o.a.store.setShare(personID: priya, target: .recording(o.r3), level: .audio)
        // Sam starts with r3's audio too, so shared audio downloads in every run.
        try o.a.store.setShare(personID: o.sam, target: .recording(o.r3), level: .audio)
        try await o.invite(priya, participant: "priya-account", accept: false)
        recordings = [o.r1, o.r2, o.r3]
        await f.settleAll()
        await settle(f.devices, account: Self.recipient)
    }

    var owners: [FakeDevice] { [f.o.a, f.o.b] }
    var people: [UUID] { [f.o.sam, priya] }
    var cloud: FakeCloud { f.o.cloud }

    mutating func pick<T>(_ items: [T]) -> T { items[Int.random(in: 0..<items.count, using: &rng)] }

    mutating func run() async throws {
        for step in 0..<operations {
            try await operate(step)
            // An own summary goes legitimately once a device held no copy of its recording: stop tracking it then.
            for d in f.devices {
                let held = Set(d.shared.copies().map(\.recordingID))
                mostCopies = max(mostCopies, held.count)
                mostFiles = max(mostFiles, d.shared.copies().filter { $0.audioFileName != nil }.count)
                ownKept.formIntersection(held)
            }
            f.o.clock.advance(Double(Int.random(in: 1...120, using: &rng)))
        }
        // A last own summary on a copy every recipient device holds, so the no-over-deletion check always has one to
        // follow through quiescence (a revoke or a leave may have emptied `ownKept` late in the run).
        await f.fetch()
        await settle(f.devices, account: Self.recipient)   // acknowledges pending own-summary deletes
        let common = f.devices.map { Set($0.shared.copies().map(\.recordingID)) }.reduce(nil as Set<UUID>?) { all, held in
            all.map { $0.intersection(held) } ?? held
        } ?? []
        // A write is refused while a delete of the same id is pending: then the next copy is tried.
        for id in common.sorted(by: { $0.uuidString < $1.uuidString }) {
            for d in f.devices where !f.hasOwnSummary(d, id) { writeOwnSummary(on: d, id, step: operations) }
            if f.devices.allSatisfy({ f.hasOwnSummary($0, id) }) {
                ownKept.insert(id)
                break
            }
        }
        commonBeforeQuiesce = common.count
        ownTracked = ownKept.count
        try await quiesce()
        for d in f.devices { mostFiles = max(mostFiles, d.shared.copies().filter { $0.audioFileName != nil }.count) }
    }

    func writeOwnSummary(on d: FakeDevice, _ id: UUID, step: Int) {
        let by = RecordingSummary.Provenance(device: d.store.deviceRecordID ?? UUID(), channel: d.store.localChannel,
                                             provider: "fake", model: "fake", inputs: "h", promptVersion: 1,
                                             madeAt: d.clock.date, how: .asked)
        let expected = try? d.store.receivedSummary(ownerKey: f.ownerKey, recordingID: id)?.summaryData
        _ = try? d.store.writeReceivedSummary(.ready(title: "Own \(step)", overview: "Notes.", method: .structured, by: by),
                                              ownerKey: f.ownerKey, recordingID: id, expected: expected)
    }

    mutating func operate(_ step: Int) async throws {
        let o = f.o
        switch Int.random(in: 0..<19, using: &rng) {
        case 0, 1:
            let d = pick(owners), person = pick(people)
            let target: ShareTarget = Bool.random(using: &rng) ? .tag(o.work) : .recording(pick(recordings))
            let level: ShareLevel? = pick([nil, .summary, .transcript, .audio])
            log.append("\(step) \(d.name) share \(level?.rawValue ?? "none")")
            try? d.store.setShare(personID: person, target: target, level: level)
        case 2:
            let d = pick(owners), id = pick(recordings)
            guard d.recording(id) != nil else { return }
            if d.recording(id)?.tagIDs?.contains(o.work) == true {
                log.append("\(step) \(d.name) untag")
                try? d.store.removeTag(o.work, fromRecordings: [id])
            } else {
                log.append("\(step) \(d.name) tag")
                try? d.store.addTag(o.work, toRecordings: [id])
            }
        case 3:
            let d = pick(owners), id = pick(recordings)
            log.append("\(step) \(d.name) rename")
            try? d.store.rename(id: id, title: "Title \(step)")
        case 4:
            log.append("\(step) A records")
            let id = try o.a.record([SyncVoices.stranger(40 + step % 30)])
            recordings.append(id)
            if Bool.random(using: &rng) { try o.a.store.addTag(o.work, toRecordings: [id]) }
        case 5:
            guard recordings.count > 2 else { return }
            let d = pick(owners), id = pick(recordings)
            log.append("\(step) \(d.name) deletes")
            try? d.store.delete(id: id)
        case 6, 7:
            let d = pick(owners)
            log.append("\(step) \(d.name) syncs")
            await d.sync.syncNow()
            if d.settings.syncEnabled { await d.sharing.drain() }
        case 8, 9:
            let d = pick(f.devices)
            log.append("\(step) \(d.name) fetches")
            await d.shared.fetchNow()
            await d.shared.drain()
        case 10:
            let d = pick(f.devices)
            guard let copy = d.shared.copies().randomElement(using: &rng) else { return }
            log.append("\(step) \(d.name) own summary")
            writeOwnSummary(on: d, copy.recordingID, step: step)
            if f.hasOwnSummary(d, copy.recordingID) { ownKept.insert(copy.recordingID) }
            if Bool.random(using: &rng) { await d.sync.syncNow() }
        case 11:
            let d = pick(owners + f.devices)
            log.append("\(step) \(d.name) relaunches")
            await d.relaunch()
            if f.devices.contains(where: { $0 === d }) {
                try await d.startSharedWithMe().drain()
            }
        case 12:
            let op = pick([FakeCloud.ShareOp.write, .fetchOwned, .fetchSharedDatabase, .fetchSharedZone, .downloadAudio,
                           .probe])
            log.append("\(step) fail \(op)")
            await cloud.failNextShare(op, with: .networkUnavailable)
        case 14:
            // The owner removes Sam in the system UI; one device sees it, then Sam is invited again and accepts there.
            let d = pick(f.devices)
            log.append("\(step) revoke, \(d.name) fetches and accepts again")
            await cloud.revoke(owner: Self.owner, zoneName: o.zone, participant: Self.recipient)
            await d.shared.fetchNow()
            await d.shared.drain()
            ownKept = []
            await cloud.invite(owner: Self.owner, zoneName: o.zone, participant: Self.recipient)
            try? await f.accept(on: d)
        case 15:
            let d = pick(f.devices)
            guard let sender = d.shared.senders().first(where: { $0.zoneName == o.zone }) else { return }
            log.append("\(step) \(d.name) leaves and accepts again")
            try? await d.shared.leave(ownerKey: sender.ownerKey, zoneName: sender.zoneName)
            await d.shared.drain()
            ownKept = []
            await cloud.invite(owner: Self.owner, zoneName: o.zone, participant: Self.recipient)
            try? await f.accept(on: d)
        case 16:
            log.append("\(step) Sam's tokens expire")
            await cloud.expireSharedTokens(account: Self.recipient)
        case 17:
            let reason = pick([SharedZoneDeletionReason.encryptedDataReset, .unknown])
            log.append("\(step) zone reported deleted (\(reason.rawValue))")
            await cloud.reportSharedZoneDeleted(account: Self.recipient, owner: Self.owner, zoneName: o.zone, reason: reason)
        case 18:
            let d = pick(f.devices)
            log.append("\(step) \(d.name) switches account and back")
            await d.recipientTransport?.signIn("other-account")
            await d.shared.fetchNow()
            await d.shared.drain()
            await d.recipientTransport?.signIn(Self.recipient)
            await d.shared.fetchNow()
            await d.shared.drain()
        default:
            let d = pick(owners + f.devices)
            log.append("\(step) \(d.name) offline round")
            await cloud.setNetworkDown(true)
            await d.sync.syncNow()
            await cloud.setNetworkDown(false)
        }
    }

    /// No failure left; every device syncs, owners pass (the remote-removal wait run out, held removals confirmed),
    /// recipients fetch and download, until nothing changes.
    mutating func quiesce() async throws {
        await cloud.setNetworkDown(false)
        var last: [Int]?
        for round in 0..<16 {
            await settle(owners)
            for d in owners where d.settings.syncEnabled { await d.audio.drain() }
            for d in owners where d.settings.syncEnabled { await d.sharing.drain() }
            f.o.clock.advance(11 * 60)
            for d in owners where d.settings.syncEnabled {
                for person in d.sharing.heldRemovals.keys { d.sharing.confirmRemovals(personID: person) }
                await d.sharing.drain()
            }
            await f.fetch()
            await settle(f.devices, account: Self.recipient)
            await f.fetch()
            let seqs = await sequences()
            if seqs == last, owners.allSatisfy({ $0.sharing.heldRemovals.isEmpty }) { return }
            last = seqs
            // A contested record is left alone for the rest of a launch: a relaunch (as the user's next launch) lets it
            // converge.
            if round == 8 { for d in owners { await d.relaunch() } }
        }
    }

    func sequences() async -> [Int] {
        var out: [Int] = []
        for zone in await cloud.shareZoneNames(owner: Self.owner) {
            out.append(await cloud.shareZoneSequence(owner: Self.owner, zoneName: zone))
        }
        out.append(await cloud.sequence(account: Self.owner))
        out.append(await cloud.sequence(account: Self.recipient))
        // Audio shares and blobs: who is on each share, and how many blobs (one per recording).
        for (_, share) in await cloud.audioShares(owner: Self.owner).sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            out.append(share.participants.count)
        }
        out.append(await cloud.audio(account: Self.owner).count)
        return out
    }

    /// The checks at quiescence.
    func expectConvergedSharing(sourceLocation: SourceLocation = #_sourceLocation) async {
        let o = f.o
        expectConverged(owners, sourceLocation: sourceLocation)
        for d in owners {
            guard let projections = d.sharing.project() else {
                Issue.record("\(d.name) projects nothing (seed \(seed))", sourceLocation: sourceLocation)
                continue
            }
            for p in projections {
                let records = await cloud.shareRecords(owner: Self.owner, zoneName: p.zoneName) ?? [:]
                let hashes = records.reduce(into: [String: String]()) { out, entry in
                    if case .string(let h)? = entry.value.fields[ShareKey.contentHash] { out[entry.key] = h }
                }
                let expected = Dictionary(uniqueKeysWithValues: ([p.info] + Array(p.recordings.values))
                    .map { ($0.name.name, $0.contentHash) })
                let ours = hashes.filter { ShareRecordName($0.key)?.type != .audio }
                #expect(ours == expected, "\(d.name) \(p.zoneName): zone \(ours.keys.sorted()) vs projection \(expected.keys.sorted()) (seed \(seed))",
                        sourceLocation: sourceLocation)
                let audio = Set(records.keys.compactMap { name -> UUID? in
                    if case .audio(let id)? = ShareRecordName(name) { id } else { nil }
                })
                // One stored copy: a pointer (no asset) for every recording at the audio level once the person
                // accepted their zone share, and they are on that recording's audio share exactly then.
                let accepted = await cloud.share(owner: Self.owner, zoneName: p.zoneName)?.participants
                    .filter { $0.value.acceptance == .accepted }.keys.first
                let expectedAudio = accepted == nil ? [] : p.audioRecordingIDs
                #expect(audio == expectedAudio, "\(d.name) \(p.zoneName): audio (seed \(seed))",
                        sourceLocation: sourceLocation)
                #expect(records.values.allSatisfy { $0.fields[ShareKey.audio] == nil },
                        "\(d.name) \(p.zoneName): an xa. with an asset (seed \(seed))", sourceLocation: sourceLocation)
                let shares = await cloud.audioShares(owner: Self.owner)
                if let accepted {
                    let on = Set(shares.filter { $0.value.participants[accepted] != nil }.keys)
                    #expect(on == expectedAudio, "\(d.name) \(p.zoneName): audio shares (seed \(seed))",
                            sourceLocation: sourceLocation)
                } else {
                    // Invited only (or nobody): on no audio share.
                    let invited = Set(await cloud.share(owner: Self.owner, zoneName: p.zoneName)?.participants.keys ?? [:].keys)
                    #expect(shares.values.allSatisfy { Set($0.participants.keys).isDisjoint(with: invited) },
                            "\(d.name) \(p.zoneName): someone not accepted on an audio share (seed \(seed))",
                            sourceLocation: sourceLocation)
                }
            }
        }
        // One blob per recording the owner has, all in `Audio`.
        let blobs = await cloud.audio(account: Self.owner, place: .audio)
        let ready = Set(((try? f.o.a.context.fetch(FetchDescriptor<Recording>())) ?? []).filter { $0.stage == .ready }.map(\.id))
        #expect(Set(blobs.keys) == ready, "blobs vs recordings (seed \(seed))", sourceLocation: sourceLocation)
        #expect(await cloud.audio(account: Self.owner, place: .legacy).isEmpty, "a blob in the default zone (seed \(seed))",
                sourceLocation: sourceLocation)
        // The recipients' copies equal Sam's zone.
        let records = await cloud.shareRecords(owner: Self.owner, zoneName: o.zone) ?? [:]
        var zoneHashes: [UUID: String] = [:], zoneAudio = Set<UUID>()
        for (name, record) in records {
            switch ShareRecordName(name) {
            case .recording(let id)?: zoneHashes[id] = record.fields[ShareKey.contentHash]?.string
            case .audio(let id)?: zoneAudio.insert(id)
            default: break
            }
        }
        for d in f.devices {
            let copies = d.shared.copies()
            let hashes = Dictionary(uniqueKeysWithValues: copies.map { ($0.recordingID, $0.contentHash) })
            #expect(hashes == zoneHashes, "\(d.name): copies vs zone (seed \(seed))", sourceLocation: sourceLocation)
            #expect(Set(copies.filter(\.audioInCloud).map(\.recordingID)) == zoneAudio,
                    "\(d.name): audio in iCloud (seed \(seed))", sourceLocation: sourceLocation)
            // A downloaded file is the owner's one copy.
            for c in copies {
                guard let name = c.audioFileName else { continue }
                let data = (try? Data(contentsOf: d.paths.sharedAudioURL(fileName: name))) ?? Data()
                let owners = blobs[c.recordingID]?.descriptor.sha256
                #expect(FakeShareTransport.sha256(data) == owners && c.audioSHA256 == owners,
                        "\(d.name): a file that is not the owner's audio (seed \(seed))", sourceLocation: sourceLocation)
            }
            let held = Set(copies.map(\.recordingID))
            for summary in (try? d.context.fetch(FetchDescriptor<ReceivedSummary>())) ?? [] {
                #expect(held.contains(summary.recordingID), "\(d.name): an own summary with no copy (seed \(seed))",
                        sourceLocation: sourceLocation)
            }
            // The other direction: an own summary whose recording kept a copy throughout is never deleted.
            for id in ownKept where held.contains(id) {
                #expect(f.hasOwnSummary(d, id), "\(d.name): an own summary of a held copy went (seed \(seed)) \(log)",
                        sourceLocation: sourceLocation)
            }
        }
    }

    /// A few more rounds of everything change nothing: no share-zone or library write, no copy changed.
    mutating func expectQuiet(rounds: Int = 2, sourceLocation: SourceLocation = #_sourceLocation) async {
        let before = await sequences()
        let copies = f.devices.map { $0.shared.copies().map { "\($0.key)|\($0.contentHash)|\($0.updatedAt)" } }
        for _ in 0..<rounds {
            await settle(owners)
            for d in owners where d.settings.syncEnabled { await d.audio.drain() }
            for d in owners where d.settings.syncEnabled { await d.sharing.drain() }
            await f.fetch()
            await settle(f.devices, account: Self.recipient)
        }
        #expect(await sequences() == before, "writes after quiescence (seed \(seed))", sourceLocation: sourceLocation)
        #expect(f.devices.map { $0.shared.copies().map { "\($0.key)|\($0.contentHash)|\($0.updatedAt)" } } == copies,
                "copies changed after quiescence (seed \(seed))", sourceLocation: sourceLocation)
    }
}

extension SyncSuites {
    @Suite("Sync: share convergence")
    @MainActor
    struct ShareConvergenceTests {
        @Test(arguments: Array(UInt64(1)...UInt64(5)))   // 1 to 10 until 2026-12-10, halved for time
        func randomRunsConverge(seed: UInt64) async throws {
            var run = try await ShareConvergenceRun(seed: seed, operations: 60)
            defer { run.f.cleanup() }
            try await run.run()
            await run.expectConvergedSharing()
            await run.expectQuiet()
            // The run was not vacuous: both zones exist, and the recipients held copies during the run.
            #expect(await run.cloud.shareZoneNames(owner: ShareConvergenceRun.owner).count == 2)
            #expect(run.mostCopies > 0)
            #expect(run.mostFiles > 0, "no shared audio downloaded (seed \(seed))")
            // And the no-over-deletion check followed at least one own summary into quiescence whenever the
            // recipient devices held a copy in common then.
            #expect(run.ownTracked > 0 || run.commonBeforeQuiesce == 0, "no own summary followed (seed \(seed))")
            #expect(run.commonBeforeQuiesce > 0 || run.mostCopies > 0)
        }
    }
}
