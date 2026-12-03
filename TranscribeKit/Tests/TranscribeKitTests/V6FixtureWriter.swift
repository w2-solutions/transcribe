import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Writes `Fixtures/V6Library`: a store made by the V6 schema, committed so that later schema versions can prove they
/// open a V6 library (0.4.0 and 0.4.1 on the iPhone and Mac) without losing anything, sync state, group labels,
/// speakers' capture sources and recordings' tags included. The content is `V4FixtureWriter`'s (with ids of its own),
/// with the Mac recording made from the microphone and Mac audio (one speaker heard on each, version 3 traces) and the
/// queued recording saved from always-on listening, plus what V6 adds: two tags, the iPhone recording tagged with both
/// (Work its primary tag and legacy folder), the Mac recording with its last tag removed (`tagIDs == []`, sent as
/// `SyncSchema.noTagsMarker`), and the queued recording never tag-written (`tagIDs == nil`).
///
/// The writer runs only when `TRANSCRIBE_WRITE_V6_FIXTURE` names a folder:
///
///     cd TranscribeKit && TRANSCRIBE_WRITE_V6_FIXTURE=$PWD/Tests/TranscribeKitTests/Fixtures/V6Library \
///         swift test --filter V6FixtureWriter
///
/// It names every model as `TranscribeSchemaV6.X` and sets stored fields only (never the type aliases or the computed
/// accessors), so it keeps writing a true V6 store after the aliases move to a newer schema. Every id and date is
/// fixed. `manifest.json` is read back from the written store, not from the inputs.
///
/// One exception: the sync rows' base hashes are the record projector's, computed on a scratch copy of the store
/// opened by the current build (`ModelContainerFactory`), because the projector only reads the current types. The
/// fixture was written while V7 had only added the `DictationWord` record type and changed no projected field of a
/// V6 type, so these are the hashes a V6 build agreed with the server (the two tag-written recordings' bases include
/// their `tags` group), and the committed fixture pins them: `MigrationV7Tests.upgradeQueuesNothingToSync` fails if
/// an upgrade would change one. Never regenerate this fixture after a change to the projector's fields: it would no
/// longer hold a V6 build's hashes.
@Suite("V6 fixture writer")
@MainActor
struct V6FixtureWriter {
    nonisolated static let envKey = "TRANSCRIBE_WRITE_V6_FIXTURE"
    nonisolated static var outputFolder: String? {
        ProcessInfo.processInfo.environment[envKey].flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: Fixed ids and dates

    enum ID {
        static func u(_ s: String) -> UUID { UUID(uuidString: s)! }
        static let recordingA = u("A6000000-0000-4000-8000-00000000000A")   // ready, iphone, tagged Work (primary) and Clients
        static let recordingB = u("A6000000-0000-4000-8000-00000000000B")   // ready, mac, microphone and Mac audio, favourite, no tags
        static let queued = u("A6000000-0000-4000-8000-000000000012")       // saved from always-on, queued (never synced)
        static let goneRecording = u("A6000000-0000-4000-8000-000000000099") // deleted: exists nowhere
        static let liam = u("B6000000-0000-4000-8000-000000000001")
        static let karan = u("B6000000-0000-4000-8000-000000000002")
        static let work = u("F6000000-0000-4000-8000-000000000001")
        static let clients = u("F6000000-0000-4000-8000-000000000002")
        static let speakerA1 = u("C6000000-0000-4000-8000-00000000A001")
        static let speakerA2 = u("C6000000-0000-4000-8000-00000000A002")
        static let speakerB1 = u("C6000000-0000-4000-8000-00000000B001")    // heard on the microphone ("mic")
        static let speakerB2 = u("C6000000-0000-4000-8000-00000000B002")    // heard through Mac audio ("system")
        static let liamNamed = u("56000000-0000-4000-8000-000000000001")       // iphone, clip
        static let karanNamed = u("56000000-0000-4000-8000-000000000002")      // iphone, no clip
        static let liamMac = u("56000000-0000-4000-8000-000000000003")         // mac, clip; its sync row must merge
        static let liamGoneSource = u("56000000-0000-4000-8000-000000000004")  // mac, its recording was deleted
        static let deletedSample = u("56000000-0000-4000-8000-000000000099")   // gone here; its delete not yet sent
        static let karanNegative = u("E6000000-0000-4000-8000-000000000001")   // mac
        static let unresolvedProfile = u("B6000000-0000-4000-8000-000000000077") // a link whose target has not arrived
        static let deskLabel = u("66000000-0000-4000-8000-000000000001")       // Liam's Mac group, "Desk", synced
    }

    /// Whole seconds, so ISO 8601 in the manifest round-trips exactly (`V4FixtureWriter.date`).
    static func date(day: Int, hour: Int, minute: Int) -> Date { V4FixtureWriter.date(day: day, hour: hour, minute: minute) }

    static let modelKey = EmbeddingModelID.fake.key
    static let asrModelID = "fake-parakeet"
    static let iphoneDetail = CaptureDetail(hardwareModel: "iPhone15,4", input: CaptureDetail.Input.builtInMic)
    static let macDetail = CaptureDetail(hardwareModel: "Mac16,5", input: CaptureDetail.Input.usbAudio, inputName: "Desk mic",
                                         inputModelUID: "usb:1234")
    static let accountHash = String(repeating: "6e", count: 32)
    static let engineState = Data((0..<64).map { UInt8(($0 * 13 + 6) % 256) })
    /// The capture source of each speaker that has one (raw values; the iPhone recording's speakers have none).
    static let captureSources: [UUID: String] = [ID.speakerB1: SpeakerSource.mic.rawValue, ID.speakerB2: SpeakerSource.system.rawValue]
    /// The tags each tag-written recording holds (sorted by `uuidString`, as a V6 build stores them): A both tags, B none
    /// left. The queued recording was never tag-written (nil).
    static let tagIDs: [UUID: [UUID]] = [ID.recordingA: [ID.work, ID.clients].sorted { $0.uuidString < $1.uuidString },
                                         ID.recordingB: []]

    // MARK: Writer (gated)

    @Test(.enabled(if: V6FixtureWriter.outputFolder != nil, "set TRANSCRIBE_WRITE_V6_FIXTURE to a folder to write the fixture"))
    func writeV6Fixture() throws {
        let fm = FileManager.default
        let output = URL(fileURLWithPath: try #require(Self.outputFolder), isDirectory: true)
        let work = fm.temporaryDirectory.appendingPathComponent("v6-fixture-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let storeURL = work.appendingPathComponent("Library.store")

        // Write the library, close, work out the agreed hashes on a scratch copy, write the sync state, close, then
        // reopen to read back the manifest; each container is released before the next step so the store is
        // checkpointed and closed when its files are copied.
        try autoreleasepool { try Self.writeLibrary(at: storeURL) }
        let hashes = try autoreleasepool { try Self.agreedHashes(of: storeURL) }
        try autoreleasepool { try Self.writeSyncState(at: storeURL, hashes: hashes) }
        let manifest = try autoreleasepool { try Self.readManifest(at: storeURL) }

        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: output.path) where name.hasPrefix("Library.store") || name == "manifest.json" {
            try fm.removeItem(at: output.appendingPathComponent(name))
        }
        for name in try fm.contentsOfDirectory(atPath: work.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: work.appendingPathComponent(name), to: output.appendingPathComponent(name))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest).write(to: output.appendingPathComponent("manifest.json"), options: .atomic)

        #expect(manifest.base.schemaVersion == "6.0.0")
        #expect(try MigrationTests.versionHashes(at: output.appendingPathComponent("Library.store")) == (try Self.v6VersionHashes()))
    }

    // MARK: Committed fixture check (always runs, except while the writer is replacing it)

    @Test(.enabled(if: V6FixtureWriter.outputFolder == nil))
    func committedFixtureIsV6() throws {
        let fm = FileManager.default
        let source = try Self.fixtureDirectory
        let manifest = try V4FixtureWriter.decoder.decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        let root = fm.temporaryDirectory.appendingPathComponent("v6-fixture-check-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let storeURL = root.appendingPathComponent("Library.store")

        // The store's own metadata says V6 (the manifest cannot: it is written by the generator).
        let hashes = try MigrationTests.versionHashes(at: storeURL)
        #expect(hashes == (try Self.v6VersionHashes()))
        #expect(Set(hashes.keys) == ["Folder", "Recording", "RecordingSpeaker", "SyncAccountState", "SyncRecordState",
                                     "VoiceGroupLabel", "VoiceNegative", "VoiceProfile", "VoiceSample"])
        let base = manifest.base
        #expect(base.schemaVersion == "6.0.0" && base.modelKey == Self.modelKey)

        // Reading it back gives the manifest exactly, and the manifest covers every case the spec lists.
        let readBack = try autoreleasepool { try Self.readManifest(at: storeURL) }
        #expect(readBack == manifest)
        #expect(base.counts == .init(recordings: 3, speakers: 4, profiles: 2, samples: 4, folders: 2, negatives: 1,
                                     syncRecords: 17, syncAccounts: 1, groupLabels: 1))
        // Capture sources: none on the iPhone recording, one speaker on each stream on the Mac.
        #expect(manifest.captureSources == Dictionary(uniqueKeysWithValues: Self.captureSources.map { ($0.key.uuidString, $0.value) }))
        #expect(base.recordings.contains { $0.id == ID.queued && $0.source == RecordingSource.alwaysOn.rawValue })
        // One label, synced, anchored on Liam's two Mac samples in canonical order.
        #expect(base.groupLabels == [Self.expectedLabel])
        #expect(base.syncRecords.contains { $0.entityID == ID.deskLabel && $0.typeRaw == SyncRecordType.groupLabel.rawValue })
        #expect(base.stages == ["queued": 1, "ready": 2])
        let samples = base.samples
        #expect(Set(samples.compactMap(\.captureChannel)) == [CaptureChannel.iphone, CaptureChannel.mac])
        #expect(samples.contains { $0.clipStart == nil && $0.clipEnd == nil })
        let recordingIDs = Set(base.recordings.map(\.id))
        #expect(samples.contains { $0.sourceRecordingID.map { !recordingIDs.contains($0) } == true })
        #expect(base.negatives.count == 1 && base.negatives[0].captureChannel == CaptureChannel.mac)
        // Tags: A in both, its legacy folder its primary tag; B with its last tag removed; the queued one never written.
        #expect(Set(base.folders.map(\.name)) == ["Work", "Clients"])
        #expect(base.recordings.first { $0.id == ID.recordingA }?.folderID == ID.work)
        #expect(base.recordings.first { $0.id == ID.recordingB }?.folderID == nil)
        #expect(manifest.tagIDs == Dictionary(uniqueKeysWithValues: Self.tagIDs.map { ($0.key.uuidString, $0.value.map(\.uuidString)) }))
        #expect(base.recordings.allSatisfy { $0.captureChannel != nil && $0.captureDetailJSON != nil })
        #expect(base.speakers.allSatisfy { $0.matchTrace != nil && $0.vectorCoherence != nil })
        // Sync: every syncable row has agreed hashes and system fields; one must merge, one delete is pending, one
        // link is unresolved; the account has engine state.
        #expect(base.syncRecords.contains { $0.baseHashesJSON.contains("~mustMerge") && $0.pendingRaw == SyncPending.save.rawValue })
        #expect(base.syncRecords.contains { $0.entityID == ID.deletedSample && $0.pendingRaw == SyncPending.delete.rawValue })
        #expect(base.syncRecords.contains { $0.unresolvedLinksJSON != nil })
        #expect(base.syncRecords.allSatisfy { $0.systemFields != nil && $0.baseHashesJSON != "{}" })
        #expect(!base.syncRecords.contains { $0.entityID == ID.queued })
        // The speakers with a source carry it in their agreed hashes (V5 and later builds sync it in the stats group).
        let b2Row = try #require(base.syncRecords.first { $0.entityID == ID.speakerB2 })
        let b2Hashes = try JSONDecoder().decode([String: String].self, from: Data(b2Row.baseHashesJSON.utf8))
        #expect(b2Hashes["stats"] != nil)
        // The tag-written recordings carry their tags in their agreed hashes (a V6 build syncs them in the tags group).
        for id in [ID.recordingA, ID.recordingB] {
            let row = try #require(base.syncRecords.first { $0.entityID == id })
            let hashes = try JSONDecoder().decode([String: String].self, from: Data(row.baseHashesJSON.utf8))
            #expect(hashes[SyncSchema.Group.tags] != nil, "\(id)")
        }
        #expect(base.syncAccounts == [.init(key: "default", accountHash: Self.accountHash,
                                            engineState: Self.engineState.base64EncodedString(), zoneReady: true,
                                            pausedReasonRaw: nil, lastFetchAt: Self.date(day: 28, hour: 9, minute: 0),
                                            lastSendAt: Self.date(day: 28, hour: 8, minute: 59))])
    }

    static var fixtureDirectory: URL {
        get throws { try #require(Bundle.module.url(forResource: "V6Library", withExtension: nil, subdirectory: "Fixtures")) }
    }

    // MARK: Writing the store (V6 types, stored fields only)

    typealias V6 = TranscribeSchemaV6

    static func v6Container(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: TranscribeSchemaV6.self)
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
    }

    static func v6VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV6.self))
    }

    /// Everything but the sync state: a phone-and-Mac library after stamping, with sync on.
    static func writeLibrary(at url: URL) throws {
        let container = try v6Container(at: url)
        let context = ModelContext(container)

        let work = V6.Folder(id: ID.work, name: "Work", createdAt: date(day: 24, hour: 8, minute: 0))
        let clients = V6.Folder(id: ID.clients, name: "Clients", createdAt: date(day: 24, hour: 8, minute: 5))
        for f in [work, clients] { context.insert(f) }

        let liam = V6.VoiceProfile(id: ID.liam, name: "Liam", colourSlot: 0, embeddingModelKey: modelKey,
                                   now: date(day: 24, hour: 9, minute: 20))
        liam.isMe = true
        let karan = V6.VoiceProfile(id: ID.karan, name: "Karan", colourSlot: 1, embeddingModelKey: modelKey,
                                    now: date(day: 24, hour: 9, minute: 25))
        context.insert(liam)
        context.insert(karan)

        // A (Tue 24 Nov 09:02, on the iPhone, in "Work"): Liam and Karan named; no capture source.
        let a = recording(context, id: ID.recordingA, createdAt: date(day: 24, hour: 9, minute: 2), channel: CaptureChannel.iphone,
                          detail: iphoneDetail, turns: SeedContent.conversationA, duration: SeedContent.conversationADuration)
        a.folder = work
        a.tagIDs = tagIDs[ID.recordingA]
        let a1 = speaker(context, a, id: ID.speakerA1, key: "S1", ordinal: 1, slot: 0, clean: 14.0, total: 15.2,
                         vector: SyntheticVoices.vector(near: .liam, cosine: 0.88, variant: 21), label: .named, profile: liam,
                         coherence: 0.93, trace: trace(key: "S1", clean: 14.0, kind: .unknown, profile: nil, reason: "noEligibleProfiles",
                                                       score: nil, evidence: [], channel: CaptureChannel.iphone))
        let a2 = speaker(context, a, id: ID.speakerA2, key: "S2", ordinal: 2, slot: 1, clean: 12.5, total: 13.0,
                         vector: SyntheticVoices.vector(near: .karan, cosine: 0.9, variant: 2), label: .named, profile: karan,
                         coherence: 0.88, trace: trace(key: "S2", clean: 12.5, kind: .unknown, profile: nil, reason: "lowScore",
                                                       score: 0.05, evidence: [V4FixtureWriter.evidence(ID.liam, 0.05)],
                                                       channel: CaptureChannel.iphone))
        finish(a)

        // B (Wed 25 Nov 14:24, on the Mac, microphone and Mac audio, favourite): Liam at the desk microphone,
        // auto-labelled; a stranger on the call the user said is not Karan, whose suggestion's profile has not
        // arrived from the other device yet.
        let b = recording(context, id: ID.recordingB, createdAt: date(day: 25, hour: 14, minute: 24), channel: CaptureChannel.mac,
                          detail: macDetail, turns: SeedContent.conversationB, duration: SeedContent.conversationBDuration)
        b.isFavourite = true
        b.hasUnseenResult = true
        b.tagIDs = tagIDs[ID.recordingB]
        let b1 = speaker(context, b, id: ID.speakerB1, key: "S1", ordinal: 1, slot: 0, clean: 11.0, total: 11.4,
                         vector: SyntheticVoices.vector(near: .liam, cosine: 0.86, variant: 5), label: .autoLabelled, profile: liam,
                         score: 0.86, margin: 0.8, coherence: 0.92,
                         trace: trace(key: "S1", clean: 11.0, kind: .auto, profile: ID.liam, reason: "auto", score: 0.86,
                                      evidence: [V4FixtureWriter.evidence(ID.liam, 0.86), V4FixtureWriter.evidence(ID.karan, 0.06)],
                                      channel: CaptureChannel.mac, source: .mic, systemShare: 0.02))
        let b2 = speaker(context, b, id: ID.speakerB2, key: "S2", ordinal: 2, slot: 1, clean: 11.5, total: 13.0,
                         vector: SyntheticVoices.vector(near: .stranger, cosine: 0.9, variant: 20), label: .unnamed,
                         coherence: 0.7, trace: trace(key: "S2", clean: 11.5, kind: .ask, profile: ID.karan, reason: "belowAuto",
                                                      score: 0.44, evidence: [V4FixtureWriter.evidence(ID.karan, 0.44)],
                                                      channel: CaptureChannel.mac, source: .system, systemShare: 0.97))
        b2.rejectedProfileIDs = [ID.karan]
        for s in [b1, b2] { s.captureSource = captureSources[s.id] }
        finish(b)

        // Queued (Fri 27 Nov 09:30, on the iPhone): saved from always-on while the models were not ready; never synced.
        let queued = V6.Recording(id: ID.queued, createdAt: date(day: 27, hour: 9, minute: 30),
                                  audioFileName: "\(ID.queued.uuidString).wav", source: .alwaysOn)
        context.insert(queued)
        queued.duration = 300
        queued.peaks = V4FixtureWriter.peaks(count: 60)
        queued.marks = [12.0]
        queued.stageRaw = RecordingStage.queued.rawValue
        queued.queueReasonRaw = QueueReason.modelsNotReady.rawValue
        queued.languageRaw = "en"
        queued.captureChannel = CaptureChannel.iphone
        queued.captureDetailJSON = iphoneDetail.json()

        // Samples on both channels: one with no clip, one whose recording was deleted since.
        sample(context, liam, id: ID.liamNamed, vector: SyntheticVoices.base(.liam), origin: .named,
               added: date(day: 24, hour: 9, minute: 20), seconds: 14.0, recordingID: ID.recordingA, speakerID: a1.id,
               clip: (1.0, 5.8), quote: "Hey, Karan. Um, I just want to test out if this transcription app works.",
               channel: CaptureChannel.iphone, input: iphoneDetail.input)
        sample(context, karan, id: ID.karanNamed, vector: SyntheticVoices.base(.karan), origin: .named,
               added: date(day: 24, hour: 9, minute: 25), seconds: 12.5, recordingID: ID.recordingA, speakerID: a2.id,
               clip: nil, quote: nil, channel: CaptureChannel.iphone, input: iphoneDetail.input)
        sample(context, liam, id: ID.liamMac, vector: SyntheticVoices.vector(near: .liam, cosine: 0.86, variant: 5), origin: .confirmed,
               added: date(day: 25, hour: 14, minute: 26), seconds: 11.0, recordingID: ID.recordingB, speakerID: b1.id,
               clip: (0.6, 4.9), quote: "Uh yes, testing the transcription app.", channel: CaptureChannel.mac, input: macDetail.input)
        sample(context, liam, id: ID.liamGoneSource, vector: SyntheticVoices.vector(near: .liam, cosine: 0.9, variant: 1),
               origin: .corrected, added: date(day: 26, hour: 10, minute: 6), seconds: 10.4, recordingID: ID.goneRecording,
               speakerID: UUID(uuidString: "C6000000-0000-4000-8000-00000000F001")!, clip: (10.8, 14.8), quote: nil,
               channel: CaptureChannel.mac, input: macDetail.input)

        // A negative: the stranger in B is not Karan.
        let n = V6.VoiceNegative(id: ID.karanNegative, vector: SyntheticVoices.vector(near: .stranger, cosine: 0.9, variant: 20),
                                 embeddingModelKey: modelKey, addedAt: date(day: 25, hour: 15, minute: 0), speechSeconds: 11.5)
        context.insert(n)
        n.profile = karan
        n.sourceRecordingID = ID.recordingB
        n.sourceSpeakerID = b2.id
        n.captureChannel = CaptureChannel.mac
        n.captureInput = macDetail.input

        // A label on Liam's Mac group, anchored on its two members in canonical order, decoded the way grouping
        // decodes them (`VoiceVector(packed:)`).
        let label = V6.VoiceGroupLabel(id: ID.deskLabel, text: "Desk", createdAt: date(day: 26, hour: 11, minute: 0),
                                       embeddingModelKey: modelKey, captureChannel: CaptureChannel.mac, anchors: deskAnchors)
        context.insert(label)
        label.editedAt = date(day: 26, hour: 11, minute: 5)
        label.profile = liam

        try context.save()
    }

    /// The vectors of Liam's Mac samples (`liamMac`, `liamGoneSource`) by `id.uuidString`, as stored and decoded.
    static var deskAnchors: [VoiceVector] {
        let members: [(UUID, VoiceVector)] = [
            (ID.liamMac, SyntheticVoices.vector(near: .liam, cosine: 0.86, variant: 5)),
            (ID.liamGoneSource, SyntheticVoices.vector(near: .liam, cosine: 0.9, variant: 1)),
        ]
        return members.sorted { $0.0.uuidString < $1.0.uuidString }.compactMap { VoiceVector(packed: $0.1.packed) }
    }

    static var expectedLabel: Manifest.GroupLabelRow {
        .init(id: ID.deskLabel, profileID: ID.liam, text: "Desk", createdAt: date(day: 26, hour: 11, minute: 0),
              editedAt: date(day: 26, hour: 11, minute: 5), embeddingModelKey: modelKey, captureChannel: CaptureChannel.mac,
              anchor: VoiceVector.packed(deskAnchors).base64EncodedString(), anchorDimension: 256)
    }

    /// The links in each record's sync row that have not arrived: B2's suggestion names a profile not here yet.
    static let unresolvedLinks: [String: [String: String]] = [
        SyncRecordID(type: .speaker, entityID: ID.speakerB2).recordName: ["profileID": ID.unresolvedProfile.uuidString],
    ]

    /// [recordName: base hashes] for every syncable entity, as the record projector computes them, read from a
    /// scratch copy of the V6 store opened by the current build (see the type's doc comment).
    static func agreedHashes(of v6Store: URL) throws -> [String: [String: String]] {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent("v6-fixture-hashes-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }
        let dir = v6Store.deletingLastPathComponent()
        for name in try fm.contentsOfDirectory(atPath: dir.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: dir.appendingPathComponent(name), to: scratch.appendingPathComponent(name))
        }
        let container = try ModelContainerFactory.make(inMemory: false, url: scratch.appendingPathComponent("Library.store"))
        let projector = RecordProjector(context: container.mainContext)
        var out: [String: [String: String]] = [:]
        for type in SyncRecordType.allCases {
            for e in try projector.all(type) where e.isSyncable {
                let name = e.recordID.recordName
                out[name] = RecordProjector.hashes(e, unresolved: unresolvedLinks[name] ?? [:])
            }
        }
        return out
    }

    /// One row per syncable entity, all acknowledged by the server with agreed hashes, plus: Liam's Mac sample must
    /// merge (a server change skipped while it was processed), a deleted sample's delete is waiting to be sent, and B2
    /// has an unresolved link. The account row holds engine state.
    static func writeSyncState(at url: URL, hashes: [String: [String: String]]) throws {
        let container = try v6Container(at: url)
        let context = ModelContext(container)
        let updatedAt = date(day: 28, hour: 8, minute: 30)
        for (name, base) in hashes.sorted(by: { $0.key < $1.key }) {
            let id = try #require(SyncRecordID(recordName: name))
            let row = V6.SyncRecordState(recordName: name, type: id.type, entityID: id.entityID, now: updatedAt)
            context.insert(row)
            row.systemFields = Data("system-fields:\(name)".utf8)
            row.baseHashesJSON = SyncSchema.sortedJSON(base)
            if let links = unresolvedLinks[name] { row.unresolvedLinksJSON = SyncSchema.sortedJSON(links) }
            if id.entityID == ID.liamMac {
                row.baseHashesJSON = SyncSchema.sortedJSON(base.merging(["~mustMerge": "1"]) { a, _ in a })
                row.pendingRaw = SyncPending.save.rawValue
                row.updatedAt = date(day: 28, hour: 8, minute: 45)
            }
        }
        let gone = SyncRecordID(type: .sample, entityID: ID.deletedSample)
        let deleted = V6.SyncRecordState(recordName: gone.recordName, type: .sample, entityID: ID.deletedSample,
                                         now: date(day: 28, hour: 8, minute: 50))
        context.insert(deleted)
        deleted.systemFields = Data("system-fields:\(gone.recordName)".utf8)
        deleted.baseHashesJSON = SyncSchema.sortedJSON(try #require(hashes[SyncRecordID(type: .sample, entityID: ID.liamNamed).recordName]))
        deleted.pendingRaw = SyncPending.delete.rawValue

        let account = V6.SyncAccountState()
        context.insert(account)
        account.accountHash = accountHash
        account.engineState = engineState
        account.zoneReady = true
        account.lastFetchAt = date(day: 28, hour: 9, minute: 0)
        account.lastSendAt = date(day: 28, hour: 8, minute: 59)
        try context.save()
    }

    static func recording(_ context: ModelContext, id: UUID, createdAt: Date, channel: String, detail: CaptureDetail,
                          turns: [ScriptTurn], duration: TimeInterval) -> V6.Recording {
        let r = V6.Recording(id: id, createdAt: createdAt, audioFileName: "\(id.uuidString).wav", source: .microphone)
        context.insert(r)
        let doc = TranscriptDocument(words: SeedContent.allWords(turns), turns: SeedContent.speakerTurns(turns), asrModelID: asrModelID)
        r.duration = duration
        r.peaks = V4FixtureWriter.peaks(count: 40)
        r.stageRaw = RecordingStage.ready.rawValue
        r.transcriptData = try? doc.encoded()
        r.asrModelID = asrModelID
        r.embeddingModelKey = modelKey
        r.previewText = String(doc.plainText.replacingOccurrences(of: "\n", with: " ").prefix(200))
        r.captureChannel = channel
        r.captureDetailJSON = detail.json()
        return r
    }

    @discardableResult
    static func speaker(_ context: ModelContext, _ r: V6.Recording, id: UUID, key: SpeakerKey, ordinal: Int, slot: Int,
                        clean: Double, total: Double, vector: VoiceVector, label: SpeakerLabelState, profile: V6.VoiceProfile? = nil,
                        score: Double? = nil, margin: Double? = nil, coherence: Double, trace: Data) -> V6.RecordingSpeaker {
        let s = V6.RecordingSpeaker(id: id, key: key, ordinal: ordinal, colourSlot: slot)
        context.insert(s)
        s.recording = r
        s.cleanSeconds = clean
        s.totalSeconds = total
        s.turnCount = r.transcriptData.flatMap { try? TranscriptDocument.decode($0) }?.turns.filter { $0.speakerKey == key }.count ?? 0
        s.vectorData = vector.packed
        s.embeddingModelKey = modelKey
        s.labelRaw = label.rawValue
        s.profile = profile
        s.matchScore = score
        s.matchMargin = margin
        s.vectorCoherence = coherence
        s.matchTraceData = trace
        return s
    }

    static func sample(_ context: ModelContext, _ p: V6.VoiceProfile, id: UUID, vector: VoiceVector, origin: SampleOrigin, added: Date,
                       seconds: Double, recordingID: UUID, speakerID: UUID, clip: (Double, Double)?, quote: String?,
                       channel: String, input: String?) {
        let s = V6.VoiceSample(id: id, vector: vector, embeddingModelKey: modelKey, origin: origin, addedAt: added, speechSeconds: seconds)
        context.insert(s)
        s.profile = p
        s.sourceRecordingID = recordingID
        s.sourceSpeakerID = speakerID
        s.clipStart = clip?.0
        s.clipEnd = clip?.1
        s.quote = quote
        s.captureChannel = channel
        s.captureInput = input
    }

    /// searchText = lowercased title + transcript + speaker names (as the store builds it).
    static func finish(_ r: V6.Recording) {
        var parts: [String] = []
        if let title = r.title { parts.append(title) }
        if let doc = r.transcriptData.flatMap({ try? TranscriptDocument.decode($0) }) { parts.append(doc.plainText) }
        parts.append(contentsOf: r.speakers.sorted { $0.ordinal < $1.ordinal }.compactMap { $0.profile?.name ?? $0.nameSnapshot })
        r.searchText = parts.joined(separator: "\n").lowercased()
    }

    /// A version 3 trace (the format V5 and V6 stores hold), with the probe's channel and, on the Mac recording, the
    /// speaker's source and Mac audio share.
    static func trace(key: SpeakerKey, clean: Double, kind: TraceKind, profile: UUID?, reason: String, score: Float?,
                      evidence: [ProfileEvidence], channel: String, source: SpeakerSource? = nil, systemShare: Float? = nil) -> Data {
        try! JSONEncoder().encode(MatchTrace(version: MatchTrace.groupsVersion, key: key, cleanSeconds: clean, kind: kind,
                                             profileID: profile, reason: reason, score: score, runnerUp: nil, margin: nil,
                                             profiles: evidence, cohortSize: 0, cohortTopMean: nil, cohortTopStd: nil,
                                             autoLabelMin: 0.55, autoLabelMargin: 0.10, askMin: 0.40, probeChannel: channel,
                                             speakerSource: source?.rawValue, systemShare: systemShare))
    }

    // MARK: Manifest (read back from a store with the V6 schema)

    /// V4's manifest (every row V4 had, read with the V6 types) plus each speaker's capture source and each recording's
    /// written tags.
    struct Manifest: Codable, Equatable {
        typealias GroupLabelRow = V4FixtureWriter.Manifest.GroupLabelRow

        var base: V4FixtureWriter.Manifest
        /// [speaker id uuidString: captureSource] for every speaker that has one.
        var captureSources: [String: String]
        /// [recording id uuidString: tag id uuidStrings, as stored] for every recording whose tags were written.
        var tagIDs: [String: [String]]
    }

    static func readManifest(at url: URL) throws -> Manifest {
        let container = try v6Container(at: url)
        let context = ModelContext(container)
        let recordings = try context.fetch(FetchDescriptor<V6.Recording>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let speakers = try context.fetch(FetchDescriptor<V6.RecordingSpeaker>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let profiles = try context.fetch(FetchDescriptor<V6.VoiceProfile>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let samples = try context.fetch(FetchDescriptor<V6.VoiceSample>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let negatives = try context.fetch(FetchDescriptor<V6.VoiceNegative>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let folders = try context.fetch(FetchDescriptor<V6.Folder>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let states = try context.fetch(FetchDescriptor<V6.SyncRecordState>()).sorted { $0.recordName < $1.recordName }
        let accounts = try context.fetch(FetchDescriptor<V6.SyncAccountState>()).sorted { $0.key < $1.key }
        let labels = try context.fetch(FetchDescriptor<V6.VoiceGroupLabel>()).sorted { $0.id.uuidString < $1.id.uuidString }

        var stages: [String: Int] = [:]
        for r in recordings { stages[RecordingStage(rawValue: r.stageRaw).map { "\($0)" } ?? "\(r.stageRaw)", default: 0] += 1 }

        let base = V4FixtureWriter.Manifest(
            schemaVersion: "\(TranscribeSchemaV6.versionIdentifier)",
            modelKey: modelKey,
            counts: .init(recordings: recordings.count, speakers: speakers.count, profiles: profiles.count, samples: samples.count,
                          folders: folders.count, negatives: negatives.count, syncRecords: states.count, syncAccounts: accounts.count,
                          groupLabels: labels.count),
            stages: stages,
            profiles: profiles.map {
                .init(id: $0.id, name: $0.name, isMe: $0.isMe, colourSlot: $0.colourSlot, createdAt: $0.createdAt, namedAt: $0.namedAt,
                      autoLabel: $0.autoLabel, embeddingModelKey: $0.embeddingModelKey, needsResample: $0.needsResample,
                      sampleCount: $0.samples.count, negativeCount: $0.negatives.count)
            },
            samples: samples.map {
                .init(id: $0.id, profileID: $0.profile?.id, origin: $0.originRaw, speechSeconds: $0.speechSeconds,
                      embeddingModelKey: $0.embeddingModelKey, packed: $0.vectorData.base64EncodedString(), addedAt: $0.addedAt,
                      sourceRecordingID: $0.sourceRecordingID, sourceSpeakerID: $0.sourceSpeakerID, clipStart: $0.clipStart,
                      clipEnd: $0.clipEnd, quote: $0.quote, captureChannel: $0.captureChannel, captureInput: $0.captureInput)
            },
            negatives: negatives.map {
                .init(id: $0.id, profileID: $0.profile?.id, speechSeconds: $0.speechSeconds, embeddingModelKey: $0.embeddingModelKey,
                      packed: $0.vectorData.base64EncodedString(), addedAt: $0.addedAt, sourceRecordingID: $0.sourceRecordingID,
                      sourceSpeakerID: $0.sourceSpeakerID, captureChannel: $0.captureChannel, captureInput: $0.captureInput)
            },
            speakers: speakers.map {
                .init(id: $0.id, recordingID: $0.recording?.id, key: $0.key, ordinal: $0.ordinal, colourSlot: $0.colourSlot,
                      label: $0.labelRaw, profileID: $0.profile?.id, suggestedProfileID: $0.suggestedProfileID,
                      rejectedProfileIDs: $0.rejectedProfileIDs, nameSnapshot: $0.nameSnapshot, cleanSeconds: $0.cleanSeconds,
                      totalSeconds: $0.totalSeconds, turnCount: $0.turnCount, matchScore: $0.matchScore, matchMargin: $0.matchMargin,
                      vector: $0.vectorData?.base64EncodedString(), embeddingModelKey: $0.embeddingModelKey,
                      vectorCoherence: $0.vectorCoherence, matchTrace: $0.matchTraceData?.base64EncodedString())
            },
            recordings: recordings.map {
                .init(id: $0.id, createdAt: $0.createdAt, title: $0.title, duration: $0.duration, audioFileName: $0.audioFileName,
                      source: $0.sourceRaw, stage: $0.stageRaw, queueReason: $0.queueReasonRaw, failureMessage: $0.failureMessage,
                      attemptCount: $0.attemptCount, isFavourite: $0.isFavourite, hasUnseenResult: $0.hasUnseenResult,
                      noSpeech: $0.noSpeech, language: $0.languageRaw, marks: $0.marks, peakCount: $0.peaks.count,
                      previewText: $0.previewText, searchText: $0.searchText,
                      transcriptSHA256: $0.transcriptData.map(V2FixtureWriter.sha256Hex), asrModelID: $0.asrModelID,
                      embeddingModelKey: $0.embeddingModelKey, folderID: $0.folder?.id, folderName: $0.folder?.name,
                      speakerCount: $0.speakers.count, movedSpeakerTraces: $0.movedSpeakerTracesData?.base64EncodedString(),
                      captureChannel: $0.captureChannel, captureDetailJSON: $0.captureDetailJSON)
            },
            folders: folders.map { .init(id: $0.id, name: $0.name, createdAt: $0.createdAt, recordingCount: $0.recordings.count) },
            syncRecords: states.map {
                .init(recordName: $0.recordName, typeRaw: $0.typeRaw, entityID: $0.entityID,
                      systemFields: $0.systemFields?.base64EncodedString(), baseHashesJSON: String(decoding: $0.baseHashesJSON, as: UTF8.self),
                      pendingRaw: $0.pendingRaw, unresolvedLinksJSON: $0.unresolvedLinksJSON.map { String(decoding: $0, as: UTF8.self) },
                      updatedAt: $0.updatedAt)
            },
            syncAccounts: accounts.map {
                .init(key: $0.key, accountHash: $0.accountHash, engineState: $0.engineState?.base64EncodedString(),
                      zoneReady: $0.zoneReady, pausedReasonRaw: $0.pausedReasonRaw, lastFetchAt: $0.lastFetchAt,
                      lastSendAt: $0.lastSendAt)
            },
            groupLabels: labels.map {
                .init(id: $0.id, profileID: $0.profile?.id, text: $0.text, createdAt: $0.createdAt, editedAt: $0.editedAt,
                      embeddingModelKey: $0.embeddingModelKey, captureChannel: $0.captureChannel,
                      anchor: $0.anchorVectorData.base64EncodedString(), anchorDimension: $0.anchorDimension)
            }
        )
        var sources: [String: String] = [:]
        for s in speakers { if let source = s.captureSource { sources[s.id.uuidString] = source } }
        var tags: [String: [String]] = [:]
        for r in recordings { if let ids = r.tagIDs { tags[r.id.uuidString] = ids.map(\.uuidString) } }
        return Manifest(base: base, captureSources: sources, tagIDs: tags)
    }
}
