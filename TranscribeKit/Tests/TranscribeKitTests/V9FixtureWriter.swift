import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Writes `Fixtures/V9Library`: a store made by the V9 schema, committed so that later schema versions can prove they
/// open a V9 library (sharing, schema V9) without losing anything, sync state, group labels, speakers' capture sources,
/// recordings' tags, the dictation word list, summaries, device rows and the sharing models included. The content is
/// `V8FixtureWriter`'s (with ids of its own: the Mac recording made from the microphone and Mac audio, the queued
/// recording saved from always-on listening, two tags, A tagged with both, B with its last tag removed, the queued
/// recording never tag-written, two dictation words, one with learned aliases, A's ready summary, B's
/// `summaryDeclinedHere`, this Mac's own device row (install id `"mac"`, as the migration tests' store) and the
/// iPhone's), plus what V9 adds: one person, two share rules (one on the tag Work, one on B), and one received summary,
/// each synced with agreed hashes; and the account row's `catchUpsDone` holding the V8 catch-ups and `"sharing.v9"`.
///
/// The writer runs only when `TRANSCRIBE_WRITE_V9_FIXTURE` names a folder:
///
///     cd TranscribeKit && TRANSCRIBE_WRITE_V9_FIXTURE=$PWD/Tests/TranscribeKitTests/Fixtures/V9Library \
///         swift test --filter V9FixtureWriter
///
/// It names every model as `TranscribeSchemaV9.X` and sets stored fields only (never the type aliases or the computed
/// accessors), so it keeps writing a true V9 store after the aliases move to a newer schema. Every id and date is
/// fixed. `manifest.json` is read back from the written store, not from the inputs.
///
/// One exception: the sync rows' base hashes are the record projector's, computed on a scratch copy of the store
/// opened by the current build (`ModelContainerFactory`), because the projector only reads the current types. The
/// fixture was written on unchanged V9 code (before schema V10 existed), so these are the hashes a V9 build agreed
/// with the server (A's base includes its `summary` group, the devices their `body`), and the committed fixture pins
/// them: `MigrationV10Tests.upgradeQueuesNothingToSync` fails if an upgrade would change one. Never regenerate this
/// fixture after a change to the projector's fields: it would no longer hold a V9 build's hashes.
@Suite("V9 fixture writer")
@MainActor
struct V9FixtureWriter {
    nonisolated static let envKey = "TRANSCRIBE_WRITE_V9_FIXTURE"
    nonisolated static var outputFolder: String? {
        ProcessInfo.processInfo.environment[envKey].flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: Fixed ids and dates

    enum ID {
        static func u(_ s: String) -> UUID { UUID(uuidString: s)! }
        static let recordingA = u("A9000000-0000-4000-8000-00000000000A")   // ready, iphone, tagged Work (primary) and Clients
        static let recordingB = u("A9000000-0000-4000-8000-00000000000B")   // ready, mac, microphone and Mac audio, favourite, no tags
        static let queued = u("A9000000-0000-4000-8000-000000000012")       // saved from always-on, queued (never synced)
        static let goneRecording = u("A9000000-0000-4000-8000-000000000099") // deleted: exists nowhere
        static let liam = u("B9000000-0000-4000-8000-000000000001")
        static let karan = u("B9000000-0000-4000-8000-000000000002")
        static let work = u("F9000000-0000-4000-8000-000000000001")
        static let clients = u("F9000000-0000-4000-8000-000000000002")
        static let speakerA1 = u("C9000000-0000-4000-8000-00000000A001")
        static let speakerA2 = u("C9000000-0000-4000-8000-00000000A002")
        static let speakerB1 = u("C9000000-0000-4000-8000-00000000B001")    // heard on the microphone ("mic")
        static let speakerB2 = u("C9000000-0000-4000-8000-00000000B002")    // heard through Mac audio ("system")
        static let liamNamed = u("59000000-0000-4000-8000-000000000001")       // iphone, clip
        static let karanNamed = u("59000000-0000-4000-8000-000000000002")      // iphone, no clip
        static let liamMac = u("59000000-0000-4000-8000-000000000003")         // mac, clip; its sync row must merge
        static let liamGoneSource = u("59000000-0000-4000-8000-000000000004")  // mac, its recording was deleted
        static let deletedSample = u("59000000-0000-4000-8000-000000000099")   // gone here; its delete not yet sent
        static let karanNegative = u("E9000000-0000-4000-8000-000000000001")   // mac
        static let unresolvedProfile = u("B9000000-0000-4000-8000-000000000077") // a link whose target has not arrived
        static let deskLabel = u("69000000-0000-4000-8000-000000000001")       // Liam's Mac group, "Desk", synced
        static let sam = u("D9000000-0000-4000-8000-000000000001")             // V9: the person the owner shares with
        static let workRule = u("D9000000-0000-4000-8000-000000000011")        // Sam gets the tag Work at transcript
        static let recordingRule = u("D9000000-0000-4000-8000-000000000012")   // Sam gets B at audio
        static let sharedRecording = u("D9000000-0000-4000-8000-0000000000AA") // someone else's recording shared with this user
    }

    /// Whole seconds, so ISO 8601 in the manifest round-trips exactly (`V4FixtureWriter.date`).
    static func date(day: Int, hour: Int, minute: Int) -> Date { V4FixtureWriter.date(day: day, hour: hour, minute: minute) }

    static let modelKey = EmbeddingModelID.fake.key
    static let asrModelID = "fake-parakeet"
    static let iphoneDetail = CaptureDetail(hardwareModel: "iPhone15,4", input: CaptureDetail.Input.builtInMic)
    static let macDetail = CaptureDetail(hardwareModel: "Mac16,5", input: CaptureDetail.Input.usbAudio, inputName: "Desk mic",
                                         inputModelUID: "usb:1234")
    static let accountHash = String(repeating: "9e", count: 32)
    static let engineState = Data((0..<64).map { UInt8(($0 * 13 + 7) % 256) })
    /// The capture source of each speaker that has one (raw values; the iPhone recording's speakers have none).
    static let captureSources: [UUID: String] = [ID.speakerB1: SpeakerSource.mic.rawValue, ID.speakerB2: SpeakerSource.system.rawValue]
    /// The tags each tag-written recording holds (sorted by `uuidString`, as V6 and later builds store them): A both tags, B none
    /// left. The queued recording was never tag-written (nil).
    static let tagIDs: [UUID: [UUID]] = [ID.recordingA: [ID.work, ID.clients].sorted { $0.uuidString < $1.uuidString },
                                         ID.recordingB: []]

    /// One dictation word as written: its derived id and key, its spelling, its aliases with when each was learned.
    struct Word {
        let text: String
        let aliases: [String]
        let learnedAt: [Date]
        let createdAt: Date
        let editedAt: Date
        var key: String { DictationWordRules.key(text) }
        var id: UUID { DictationWordRules.id(forKey: key) }
    }

    /// "Niamh" with two misheard forms learned from fixes (oldest first), "TestFlight" with none.
    static let words: [Word] = [
        Word(text: "Niamh", aliases: ["Neve", "Neeve"],
             learnedAt: [date(day: 29, hour: 10, minute: 0), date(day: 29, hour: 10, minute: 5)],
             createdAt: date(day: 29, hour: 9, minute: 0), editedAt: date(day: 29, hour: 9, minute: 30)),
        Word(text: "TestFlight", aliases: [], learnedAt: [],
             createdAt: date(day: 29, hour: 9, minute: 10), editedAt: date(day: 29, hour: 9, minute: 10)),
    ]

    /// This Mac's own device row (the migration tests' store uses install id "mac") and the iPhone's.
    static let macDeviceID = DeviceRecordID.id(installID: "mac")!
    static let phoneDeviceID = DeviceRecordID.id(installID: "iphone")!
    /// A's summary as stored: a ready summary with a title, made on this Mac.
    static var summaryA: Data {
        let by = RecordingSummary.Provenance(device: macDeviceID, channel: CaptureChannel.mac, provider: "apple",
                                             model: "apple.core3", inputs: "h1:00112233445566778899aabbccddeeff",
                                             promptVersion: 1, madeAt: date(day: 30, hour: 9, minute: 0), how: .auto)
        let summary = RecordingSummary.ready(title: "Testing the transcription app", overview: "Liam and Karan try the app.",
                                             keyPoints: ["It transcribes both voices."],
                                             actionItems: [.init(text: "Send the beta", owner: "Karan")],
                                             method: .structured, by: by)
        return try! summary.encode()
    }
    static let autoTitleA = "Testing the transcription app"
    static let declinedHereB = "h1:ffeeddccbbaa99887766554433221100"
    static let catchUpsDone = ["devices", "recordingFields.v8", "sharing.v9"]

    /// V9: the owner key of the person who shared `ID.sharedRecording` with this user, and this user's summary of it.
    static let ownerKey = String(repeating: "ab", count: 32)
    static var receivedID: UUID { ReceivedSummaryID.id(ownerKey: ownerKey, recordingID: ID.sharedRecording) }
    static var receivedSummary: Data {
        let by = RecordingSummary.Provenance(device: phoneDeviceID, channel: CaptureChannel.iphone, provider: "apple",
                                             model: "apple.core3", inputs: "h1:0123456789abcdef0123456789abcdef",
                                             promptVersion: 1, madeAt: date(day: 30, hour: 10, minute: 0), how: .asked)
        let summary = RecordingSummary.ready(title: "Their plan", overview: "What they agreed.", method: .structured, by: by)
        return try! summary.encode()
    }

    // MARK: Writer (gated)

    @Test(.enabled(if: V9FixtureWriter.outputFolder != nil, "set TRANSCRIBE_WRITE_V9_FIXTURE to a folder to write the fixture"))
    func writeV9Fixture() throws {
        let fm = FileManager.default
        let output = URL(fileURLWithPath: try #require(Self.outputFolder), isDirectory: true)
        let work = fm.temporaryDirectory.appendingPathComponent("v9-fixture-\(UUID().uuidString)", isDirectory: true)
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

        #expect(manifest.base.schemaVersion == "9.0.0")
        #expect(try MigrationTests.versionHashes(at: output.appendingPathComponent("Library.store")) == (try Self.v9VersionHashes()))
    }

    // MARK: Committed fixture check (always runs, except while the writer is replacing it)

    @Test(.enabled(if: V9FixtureWriter.outputFolder == nil))
    func committedFixtureIsV9() throws {
        let fm = FileManager.default
        let source = try Self.fixtureDirectory
        let manifest = try V4FixtureWriter.decoder.decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        let root = fm.temporaryDirectory.appendingPathComponent("v9-fixture-check-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let storeURL = root.appendingPathComponent("Library.store")

        // The store's own metadata says V9 (the manifest cannot: it is written by the generator).
        let hashes = try MigrationTests.versionHashes(at: storeURL)
        #expect(hashes == (try Self.v9VersionHashes()))
        #expect(Set(hashes.keys) == ["Folder", "Recording", "RecordingSpeaker", "SyncAccountState", "SyncRecordState",
                                     "VoiceGroupLabel", "VoiceNegative", "VoiceProfile", "VoiceSample", "DictationWord",
                                     "LibraryDevice", "SharePerson", "ShareRule", "ReceivedSummary"])
        let base = manifest.base
        #expect(base.schemaVersion == "9.0.0" && base.modelKey == Self.modelKey)

        // Reading it back gives the manifest exactly, and the manifest covers every case the spec lists.
        let readBack = try autoreleasepool { try Self.readManifest(at: storeURL) }
        #expect(readBack == manifest)
        #expect(base.counts == .init(recordings: 3, speakers: 4, profiles: 2, samples: 4, folders: 2, negatives: 1,
                                     syncRecords: 25, syncAccounts: 1, groupLabels: 1))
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
        // The tag-written recordings carry their tags in their agreed hashes (V6 and later builds sync them in the tags group).
        for id in [ID.recordingA, ID.recordingB] {
            let row = try #require(base.syncRecords.first { $0.entityID == id })
            let hashes = try JSONDecoder().decode([String: String].self, from: Data(row.baseHashesJSON.utf8))
            #expect(hashes[SyncSchema.Group.tags] != nil, "\(id)")
        }
        #expect(base.syncAccounts == [.init(key: "default", accountHash: Self.accountHash,
                                            engineState: Self.engineState.base64EncodedString(), zoneReady: true,
                                            pausedReasonRaw: nil, lastFetchAt: Self.date(day: 28, hour: 9, minute: 0),
                                            lastSendAt: Self.date(day: 28, hour: 8, minute: 59))])
        // The word list: both words, their aliases in learned order, each synced with agreed hashes; the account's
        // tokens include word records.
        #expect(manifest.words == Self.expectedWords)
        #expect(manifest.words.contains { !$0.aliases.isEmpty } && manifest.words.contains { $0.aliases.isEmpty })
        for w in Self.words {
            let row = try #require(base.syncRecords.first { $0.entityID == w.id })
            #expect(row.typeRaw == SyncRecordType.dictationWord.rawValue && row.pendingRaw == SyncPending.none.rawValue, "\(w.text)")
        }
        #expect(manifest.dictationWordsReplayed == true)

        // A's ready summary, its title cached and searchable, synced in its base hashes; B declined here only.
        #expect(manifest.summaries == Self.expectedSummaries)
        let aSummary = try #require(manifest.summaries[ID.recordingA.uuidString])
        #expect(RecordingSummary.read(Data(base64Encoded: try #require(aSummary.summaryData))).autoTitle == Self.autoTitleA)
        #expect(base.recordings.first { $0.id == ID.recordingA }?.searchText.contains(Self.autoTitleA.lowercased()) == true)
        let aRow = try #require(base.syncRecords.first { $0.entityID == ID.recordingA })
        let aHashes = try JSONDecoder().decode([String: String].self, from: Data(aRow.baseHashesJSON.utf8))
        #expect(aHashes[SyncSchema.Group.summary] != nil)
        let bRow = try #require(base.syncRecords.first { $0.entityID == ID.recordingB })
        let bHashes = try JSONDecoder().decode([String: String].self, from: Data(bRow.baseHashesJSON.utf8))
        #expect(bHashes[SyncSchema.Group.summary] == nil)
        // Both device rows, each synced; all three catch-ups done.
        #expect(manifest.devices.map(\.id) == [Self.macDeviceID, Self.phoneDeviceID].sorted { $0.uuidString < $1.uuidString })
        for id in [Self.macDeviceID, Self.phoneDeviceID] {
            let row = try #require(base.syncRecords.first { $0.entityID == id })
            #expect(row.typeRaw == SyncRecordType.device.rawValue && row.pendingRaw == SyncPending.none.rawValue)
        }
        #expect(manifest.catchUpsDone == Self.catchUpsDone)

        // V9: the person, both rules and the received summary, each synced with agreed hashes.
        #expect(manifest.people == [.init(id: ID.sam, label: "Sam", senderName: "Liam", createdAt: Self.date(day: 30, hour: 11, minute: 0))])
        #expect(manifest.rules.map(\.id) == [ID.workRule, ID.recordingRule])
        #expect(manifest.rules.first { $0.id == ID.workRule }?.tagNameKey == "work")
        #expect(manifest.rules.first { $0.id == ID.recordingRule }?.tagNameKey == nil)
        #expect(manifest.received.map(\.id) == [Self.receivedID])
        #expect(manifest.received.first.flatMap { Data(base64Encoded: $0.summaryData) } == Self.receivedSummary)
        for (id, type) in [(ID.sam, SyncRecordType.sharePerson), (ID.workRule, .shareRule), (ID.recordingRule, .shareRule),
                           (Self.receivedID, .receivedSummary)] {
            let row = try #require(base.syncRecords.first { $0.entityID == id })
            #expect(row.typeRaw == type.rawValue && row.pendingRaw == SyncPending.none.rawValue, "\(type)")
        }
    }

    static var expectedSummaries: [String: Manifest.SummaryRow] {
        [ID.recordingA.uuidString: .init(summaryData: summaryA.base64EncodedString(), autoTitle: autoTitleA, summaryDeclinedHere: nil),
         ID.recordingB.uuidString: .init(summaryData: nil, autoTitle: nil, summaryDeclinedHere: declinedHereB)]
    }

    static var expectedWords: [Manifest.WordRow] {
        words.map { .init(id: $0.id, key: $0.key, text: $0.text, aliases: $0.aliases, aliasLearnedAt: $0.learnedAt,
                          createdAt: $0.createdAt, editedAt: $0.editedAt) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    static var fixtureDirectory: URL {
        get throws { try #require(Bundle.module.url(forResource: "V9Library", withExtension: nil, subdirectory: "Fixtures")) }
    }

    // MARK: Writing the store (V9 types, stored fields only)

    typealias V9 = TranscribeSchemaV9

    static func v9Container(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: TranscribeSchemaV9.self)
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
    }

    static func v9VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV9.self))
    }

    /// Everything but the sync state: a phone-and-Mac library after stamping, with sync on.
    static func writeLibrary(at url: URL) throws {
        let container = try v9Container(at: url)
        let context = ModelContext(container)

        let work = V9.Folder(id: ID.work, name: "Work", createdAt: date(day: 24, hour: 8, minute: 0))
        let clients = V9.Folder(id: ID.clients, name: "Clients", createdAt: date(day: 24, hour: 8, minute: 5))
        for f in [work, clients] { context.insert(f) }

        let liam = V9.VoiceProfile(id: ID.liam, name: "Liam", colourSlot: 0, embeddingModelKey: modelKey,
                                   now: date(day: 24, hour: 9, minute: 20))
        liam.isMe = true
        let karan = V9.VoiceProfile(id: ID.karan, name: "Karan", colourSlot: 1, embeddingModelKey: modelKey,
                                    now: date(day: 24, hour: 9, minute: 25))
        context.insert(liam)
        context.insert(karan)

        // A (Tue 24 Nov 09:02, on the iPhone, in "Work"): Liam and Karan named; no capture source.
        let a = recording(context, id: ID.recordingA, createdAt: date(day: 24, hour: 9, minute: 2), channel: CaptureChannel.iphone,
                          detail: iphoneDetail, turns: SeedContent.conversationA, duration: SeedContent.conversationADuration)
        a.folder = work
        a.tagIDs = tagIDs[ID.recordingA]
        // A ready summary, its automatic title cached as every V8 and later writer caches it (in the same save).
        a.summaryData = summaryA
        a.autoTitle = autoTitleA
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
        b.summaryDeclinedHere = declinedHereB   // local only: this device's model declined B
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
        let queued = V9.Recording(id: ID.queued, createdAt: date(day: 27, hour: 9, minute: 30),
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
               speakerID: UUID(uuidString: "C9000000-0000-4000-8000-00000000F001")!, clip: (10.8, 14.8), quote: nil,
               channel: CaptureChannel.mac, input: macDetail.input)

        // A negative: the stranger in B is not Karan.
        let n = V9.VoiceNegative(id: ID.karanNegative, vector: SyntheticVoices.vector(near: .stranger, cosine: 0.9, variant: 20),
                                 embeddingModelKey: modelKey, addedAt: date(day: 25, hour: 15, minute: 0), speechSeconds: 11.5)
        context.insert(n)
        n.profile = karan
        n.sourceRecordingID = ID.recordingB
        n.sourceSpeakerID = b2.id
        n.captureChannel = CaptureChannel.mac
        n.captureInput = macDetail.input

        // A label on Liam's Mac group, anchored on its two members in canonical order, decoded the way grouping
        // decodes them (`VoiceVector(packed:)`).
        let label = V9.VoiceGroupLabel(id: ID.deskLabel, text: "Desk", createdAt: date(day: 26, hour: 11, minute: 0),
                                       embeddingModelKey: modelKey, captureChannel: CaptureChannel.mac, anchors: deskAnchors)
        context.insert(label)
        label.editedAt = date(day: 26, hour: 11, minute: 5)
        label.profile = liam

        // The dictation word list: two words, one with learned aliases.
        for w in words {
            let word = V9.DictationWord(id: w.id, key: w.key, text: w.text, now: w.createdAt)
            context.insert(word)
            word.aliases = w.aliases
            word.aliasLearnedAt = w.learnedAt
            word.editedAt = w.editedAt
        }

        // This Mac's own device row and the iPhone's, both synced.
        let mac = V9.LibraryDevice(id: macDeviceID, kind: CaptureChannel.mac, appVersion: "0.5.0", summarizerRaw: "ready",
                                   now: date(day: 30, hour: 8, minute: 0))
        mac.summaryModel = "apple.core3"
        mac.activeAt = date(day: 30, hour: 9, minute: 30)
        let phone = V9.LibraryDevice(id: phoneDeviceID, kind: CaptureChannel.iphone, appVersion: "0.5.0",
                                     summarizerRaw: "unsupported", now: date(day: 30, hour: 8, minute: 10))
        phone.activeAt = date(day: 30, hour: 9, minute: 20)
        for d in [mac, phone] { context.insert(d) }

        // V9: Sam, who gets the tag Work at transcript and B at audio, and this user's summary of a recording
        // someone else shared with them.
        let sam = V9.SharePerson(id: ID.sam, label: "Sam", senderName: "Liam", createdAt: date(day: 30, hour: 11, minute: 0))
        context.insert(sam)
        context.insert(V9.ShareRule(id: ID.workRule, personID: ID.sam, targetKindRaw: ShareTarget.Kind.tag.rawValue,
                                    targetID: ID.work, tagNameKey: "work", levelRaw: ShareLevel.transcript.rawValue,
                                    createdAt: date(day: 30, hour: 11, minute: 1)))
        context.insert(V9.ShareRule(id: ID.recordingRule, personID: ID.sam, targetKindRaw: ShareTarget.Kind.recording.rawValue,
                                    targetID: ID.recordingB, tagNameKey: nil, levelRaw: ShareLevel.audio.rawValue,
                                    createdAt: date(day: 30, hour: 11, minute: 2)))
        context.insert(V9.ReceivedSummary(id: receivedID, ownerKey: ownerKey, recordingID: ID.sharedRecording,
                                          summaryData: receivedSummary, madeAt: date(day: 30, hour: 10, minute: 0)))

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
    /// scratch copy of the V9 store opened by the current build (see the type's doc comment).
    static func agreedHashes(of v9Store: URL) throws -> [String: [String: String]] {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent("v9-fixture-hashes-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }
        let dir = v9Store.deletingLastPathComponent()
        for name in try fm.contentsOfDirectory(atPath: dir.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: dir.appendingPathComponent(name), to: scratch.appendingPathComponent(name))
        }
        let container = try ModelContainerFactory.make(inMemory: false, url: scratch.appendingPathComponent("Library.store"))
        let projector = RecordProjector(context: container.mainContext)
        var out: [String: [String: String]] = [:]
        for type in SyncRecordType.allCases {
            // Every device row counts (V8): each device agreed its own record, and every other device's arrived by fetch.
            for e in try projector.all(type) where e.isSyncable || type == .device {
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
        let container = try v9Container(at: url)
        let context = ModelContext(container)
        let updatedAt = date(day: 28, hour: 8, minute: 30)
        for (name, base) in hashes.sorted(by: { $0.key < $1.key }) {
            let id = try #require(SyncRecordID(recordName: name))
            let row = V9.SyncRecordState(recordName: name, type: id.type, entityID: id.entityID, now: updatedAt)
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
        let deleted = V9.SyncRecordState(recordName: gone.recordName, type: .sample, entityID: ID.deletedSample,
                                         now: date(day: 28, hour: 8, minute: 50))
        context.insert(deleted)
        deleted.systemFields = Data("system-fields:\(gone.recordName)".utf8)
        deleted.baseHashesJSON = SyncSchema.sortedJSON(try #require(hashes[SyncRecordID(type: .sample, entityID: ID.liamNamed).recordName]))
        deleted.pendingRaw = SyncPending.delete.rawValue

        let account = V9.SyncAccountState()
        context.insert(account)
        account.accountHash = accountHash
        account.engineState = engineState
        account.zoneReady = true
        account.lastFetchAt = date(day: 28, hour: 9, minute: 0)
        account.lastSendAt = date(day: 28, hour: 8, minute: 59)
        account.dictationWordsReplayed = true
        account.catchUpsDone = catchUpsDone
        try context.save()
    }

    static func recording(_ context: ModelContext, id: UUID, createdAt: Date, channel: String, detail: CaptureDetail,
                          turns: [ScriptTurn], duration: TimeInterval) -> V9.Recording {
        let r = V9.Recording(id: id, createdAt: createdAt, audioFileName: "\(id.uuidString).wav", source: .microphone)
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
    static func speaker(_ context: ModelContext, _ r: V9.Recording, id: UUID, key: SpeakerKey, ordinal: Int, slot: Int,
                        clean: Double, total: Double, vector: VoiceVector, label: SpeakerLabelState, profile: V9.VoiceProfile? = nil,
                        score: Double? = nil, margin: Double? = nil, coherence: Double, trace: Data) -> V9.RecordingSpeaker {
        let s = V9.RecordingSpeaker(id: id, key: key, ordinal: ordinal, colourSlot: slot)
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

    static func sample(_ context: ModelContext, _ p: V9.VoiceProfile, id: UUID, vector: VoiceVector, origin: SampleOrigin, added: Date,
                       seconds: Double, recordingID: UUID, speakerID: UUID, clip: (Double, Double)?, quote: String?,
                       channel: String, input: String?) {
        let s = V9.VoiceSample(id: id, vector: vector, embeddingModelKey: modelKey, origin: origin, addedAt: added, speechSeconds: seconds)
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

    /// searchText = lowercased effective title (the typed title, else the automatic one) + transcript + speaker names
    /// (as the V8 and V9 stores build it).
    static func finish(_ r: V9.Recording) {
        var parts: [String] = []
        if let title = r.title ?? r.autoTitle { parts.append(title) }
        if let doc = r.transcriptData.flatMap({ try? TranscriptDocument.decode($0) }) { parts.append(doc.plainText) }
        parts.append(contentsOf: r.speakers.sorted { $0.ordinal < $1.ordinal }.compactMap { $0.profile?.name ?? $0.nameSnapshot })
        r.searchText = parts.joined(separator: "\n").lowercased()
    }

    /// A version 3 trace (the format V5 to V9 stores hold), with the probe's channel and, on the Mac recording, the
    /// speaker's source and Mac audio share.
    static func trace(key: SpeakerKey, clean: Double, kind: TraceKind, profile: UUID?, reason: String, score: Float?,
                      evidence: [ProfileEvidence], channel: String, source: SpeakerSource? = nil, systemShare: Float? = nil) -> Data {
        try! JSONEncoder().encode(MatchTrace(version: MatchTrace.groupsVersion, key: key, cleanSeconds: clean, kind: kind,
                                             profileID: profile, reason: reason, score: score, runnerUp: nil, margin: nil,
                                             profiles: evidence, cohortSize: 0, cohortTopMean: nil, cohortTopStd: nil,
                                             autoLabelMin: 0.55, autoLabelMargin: 0.10, askMin: 0.40, probeChannel: channel,
                                             speakerSource: source?.rawValue, systemShare: systemShare))
    }

    // MARK: Manifest (read back from a store with the V9 schema)

    /// V8's manifest (every row V8 had, read with the V9 types: V4's rows, capture sources, written tags, dictation
    /// words, the replay marker, summary fields, device rows and catch-ups) plus V9's sharing models.
    struct Manifest: Codable, Equatable {
        typealias GroupLabelRow = V4FixtureWriter.Manifest.GroupLabelRow
        typealias SummaryRow = V8FixtureWriter.Manifest.SummaryRow
        typealias DeviceRow = V8FixtureWriter.Manifest.DeviceRow
        typealias WordRow = V8FixtureWriter.Manifest.WordRow

        var base: V4FixtureWriter.Manifest
        /// [speaker id uuidString: captureSource] for every speaker that has one.
        var captureSources: [String: String]
        /// [recording id uuidString: tag id uuidStrings, as stored] for every recording whose tags were written.
        var tagIDs: [String: [String]]
        /// Every dictation word, by `id.uuidString`.
        var words: [WordRow]
        /// The account row's `dictationWordsReplayed` (one account row).
        var dictationWordsReplayed: Bool?
        /// [recording id uuidString: its V8 fields] for every recording with any of them set.
        var summaries: [String: SummaryRow]
        /// Every `LibraryDevice` row, by `id.uuidString`.
        var devices: [DeviceRow]
        /// The account row's `catchUpsDone`.
        var catchUpsDone: [String]?
        /// V9: every `SharePerson`, `ShareRule` and `ReceivedSummary` row, by `id.uuidString`.
        var people: [PersonRow]
        var rules: [RuleRow]
        var received: [ReceivedRow]

        struct PersonRow: Codable, Equatable {
            var id: UUID
            var label: String
            var senderName: String
            var createdAt: Date
        }

        struct RuleRow: Codable, Equatable {
            var id: UUID
            var personID: UUID
            var targetKindRaw: String
            var targetID: UUID
            var tagNameKey: String?
            var levelRaw: String
            var createdAt: Date
        }

        struct ReceivedRow: Codable, Equatable {
            var id: UUID
            var ownerKey: String
            var recordingID: UUID
            var summaryData: String   // base64
            var madeAt: Date
        }

        /// V8's part (as `MigrationV9Tests.manifest` reads it with the current types) and the V9 rows.
        init(v8: V8FixtureWriter.Manifest, people: [PersonRow], rules: [RuleRow], received: [ReceivedRow]) {
            self.base = v8.base
            self.captureSources = v8.captureSources
            self.tagIDs = v8.tagIDs
            self.words = v8.words
            self.dictationWordsReplayed = v8.dictationWordsReplayed
            self.summaries = v8.summaries
            self.devices = v8.devices
            self.catchUpsDone = v8.catchUpsDone
            self.people = people
            self.rules = rules
            self.received = received
        }
    }

    static func readManifest(at url: URL) throws -> Manifest {
        let container = try v9Container(at: url)
        let context = ModelContext(container)
        let recordings = try context.fetch(FetchDescriptor<V9.Recording>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let speakers = try context.fetch(FetchDescriptor<V9.RecordingSpeaker>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let profiles = try context.fetch(FetchDescriptor<V9.VoiceProfile>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let samples = try context.fetch(FetchDescriptor<V9.VoiceSample>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let negatives = try context.fetch(FetchDescriptor<V9.VoiceNegative>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let folders = try context.fetch(FetchDescriptor<V9.Folder>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let states = try context.fetch(FetchDescriptor<V9.SyncRecordState>()).sorted { $0.recordName < $1.recordName }
        let accounts = try context.fetch(FetchDescriptor<V9.SyncAccountState>()).sorted { $0.key < $1.key }
        let labels = try context.fetch(FetchDescriptor<V9.VoiceGroupLabel>()).sorted { $0.id.uuidString < $1.id.uuidString }

        var stages: [String: Int] = [:]
        for r in recordings { stages[RecordingStage(rawValue: r.stageRaw).map { "\($0)" } ?? "\(r.stageRaw)", default: 0] += 1 }

        let base = V4FixtureWriter.Manifest(
            schemaVersion: "\(TranscribeSchemaV9.versionIdentifier)",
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
        let words = try context.fetch(FetchDescriptor<V9.DictationWord>()).sorted { $0.id.uuidString < $1.id.uuidString }
        var summaries: [String: Manifest.SummaryRow] = [:]
        for r in recordings where r.summaryData != nil || r.autoTitle != nil || r.summaryDeclinedHere != nil {
            summaries[r.id.uuidString] = .init(summaryData: r.summaryData?.base64EncodedString(), autoTitle: r.autoTitle,
                                               summaryDeclinedHere: r.summaryDeclinedHere)
        }
        let devices = try context.fetch(FetchDescriptor<V9.LibraryDevice>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let v8 = V8FixtureWriter.Manifest(
            base: base, captureSources: sources, tagIDs: tags,
            words: words.map { .init(id: $0.id, key: $0.key, text: $0.text, aliases: $0.aliases,
                                     aliasLearnedAt: $0.aliasLearnedAt, createdAt: $0.createdAt, editedAt: $0.editedAt) },
            dictationWordsReplayed: accounts.first?.dictationWordsReplayed,
            summaries: summaries,
            devices: devices.map { .init(id: $0.id, kind: $0.kind, appVersion: $0.appVersion,
                                         summarizerRaw: $0.summarizerRaw, summaryModel: $0.summaryModel,
                                         activeAt: $0.activeAt, createdAt: $0.createdAt) },
            catchUpsDone: accounts.first?.catchUpsDone)
        return Manifest(v8: v8, people: try sharingPeople(context), rules: try sharingRules(context),
                        received: try sharingReceived(context))
    }

    /// The V9 rows, read with the V9 types.
    static func sharingPeople(_ context: ModelContext) throws -> [Manifest.PersonRow] {
        try context.fetch(FetchDescriptor<V9.SharePerson>()).sorted { $0.id.uuidString < $1.id.uuidString }
            .map { .init(id: $0.id, label: $0.label, senderName: $0.senderName, createdAt: $0.createdAt) }
    }

    static func sharingRules(_ context: ModelContext) throws -> [Manifest.RuleRow] {
        try context.fetch(FetchDescriptor<V9.ShareRule>()).sorted { $0.id.uuidString < $1.id.uuidString }
            .map { .init(id: $0.id, personID: $0.personID, targetKindRaw: $0.targetKindRaw, targetID: $0.targetID,
                         tagNameKey: $0.tagNameKey, levelRaw: $0.levelRaw, createdAt: $0.createdAt) }
    }

    static func sharingReceived(_ context: ModelContext) throws -> [Manifest.ReceivedRow] {
        try context.fetch(FetchDescriptor<V9.ReceivedSummary>()).sorted { $0.id.uuidString < $1.id.uuidString }
            .map { .init(id: $0.id, ownerKey: $0.ownerKey, recordingID: $0.recordingID,
                         summaryData: $0.summaryData.base64EncodedString(), madeAt: $0.madeAt) }
    }
}
