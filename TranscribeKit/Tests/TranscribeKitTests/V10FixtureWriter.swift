import CoreData
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Writes `Fixtures/V10Library`: a store made by the V10 schema (model providers, 0.7.0), committed so that later schema
/// versions can prove they open a V10 library without losing anything. The content is `V9FixtureWriter`'s, with the same
/// ids and dates (its constants are reused, not copied), plus what V10 adds: both device rows carry a model report
/// (`modelsData`) and a copy of the shared choices (`choicesData`), this Mac's own copy marked as the account's
/// (`choicesAccount`), and the account row's `catchUpsDone` holds `"devices.v10"` too. Both saved voices (Liam and Karan)
/// are synced with agreed hashes, which is what the V11 upgrade (tags on voices) must leave untouched.
///
/// The writer runs only when `TRANSCRIBE_WRITE_V10_FIXTURE` names a folder:
///
///     cd TranscribeKit && TRANSCRIBE_WRITE_V10_FIXTURE=$PWD/Tests/TranscribeKitTests/Fixtures/V10Library \
///         swift test --filter V10FixtureWriter
///
/// It names every model as `TranscribeSchemaV10.X` and sets stored fields only (never the type aliases or the computed
/// accessors), so it keeps writing a true V10 store after the aliases move to a newer schema. Every id and date is
/// fixed. `manifest.json` is read back from the written store, not from the inputs.
///
/// One exception: the sync rows' base hashes are the record projector's, computed on a scratch copy of the store
/// opened by the current build (`ModelContainerFactory`), because the projector only reads the current types. The
/// fixture was written on unchanged V10 code (before schema V11 existed), so these are the hashes a V10 build agreed
/// with the server (the devices' `body` includes `models` and `choices`; the voices have no `tags` group), and the
/// committed fixture pins them: `MigrationV11Tests.upgradeQueuesNothingToSync` fails if an upgrade would change one.
/// Never regenerate this fixture after a change to the projector's fields: it would no longer hold a V10 build's hashes.
@Suite("V10 fixture writer")
@MainActor
struct V10FixtureWriter {
    nonisolated static let envKey = "TRANSCRIBE_WRITE_V10_FIXTURE"
    nonisolated static var outputFolder: String? {
        ProcessInfo.processInfo.environment[envKey].flatMap { $0.isEmpty ? nil : $0 }
    }

    typealias ID = V9FixtureWriter.ID
    typealias Base = V9FixtureWriter

    static func date(day: Int, hour: Int, minute: Int) -> Date { V4FixtureWriter.date(day: day, hour: hour, minute: minute) }

    /// V10: every catch-up up to the model list's device refetch.
    static let catchUpsDone = Base.catchUpsDone + ["devices.v10"]

    /// V10 device fields. The Mac's report and its copy of the choices (marked as the account's), the iPhone's report
    /// and its copy as fetched (another device's row never holds an account).
    static let macModels = Data(#"{"auto":true,"away":false,"rows":[{"f":1,"k":"apple","s":"r"}],"v":1}"#.utf8)
    static let macChoices = Data(#"{"marks":{},"v":1}"#.utf8)
    static let phoneModels = Data(#"{"auto":false,"away":true,"rows":[],"v":1}"#.utf8)
    static let phoneChoices = Data(#"{"marks":{},"v":1}"#.utf8)

    // MARK: Writer (gated)

    @Test(.enabled(if: V10FixtureWriter.outputFolder != nil, "set TRANSCRIBE_WRITE_V10_FIXTURE to a folder to write the fixture"))
    func writeV10Fixture() throws {
        let fm = FileManager.default
        let output = URL(fileURLWithPath: try #require(Self.outputFolder), isDirectory: true)
        let work = fm.temporaryDirectory.appendingPathComponent("v10-fixture-\(UUID().uuidString)", isDirectory: true)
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

        #expect(manifest.v9.base.schemaVersion == "10.0.0")
        #expect(try MigrationTests.versionHashes(at: output.appendingPathComponent("Library.store")) == (try Self.v10VersionHashes()))
    }

    // MARK: Committed fixture check (always runs, except while the writer is replacing it)

    @Test(.enabled(if: V10FixtureWriter.outputFolder == nil))
    func committedFixtureIsV10() throws {
        let fm = FileManager.default
        let source = try Self.fixtureDirectory
        let manifest = try V4FixtureWriter.decoder.decode(Manifest.self, from: Data(contentsOf: source.appendingPathComponent("manifest.json")))
        let root = fm.temporaryDirectory.appendingPathComponent("v10-fixture-check-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for name in try fm.contentsOfDirectory(atPath: source.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let storeURL = root.appendingPathComponent("Library.store")

        // The store's own metadata says V10 (the manifest cannot: it is written by the generator).
        let hashes = try MigrationTests.versionHashes(at: storeURL)
        #expect(hashes == (try Self.v10VersionHashes()))
        let base = manifest.v9.base
        #expect(base.schemaVersion == "10.0.0" && base.modelKey == Base.modelKey)

        // Reading it back gives the manifest exactly.
        let readBack = try autoreleasepool { try Self.readManifest(at: storeURL) }
        #expect(readBack == manifest)

        // V9's content, as `V9FixtureWriter` describes it, with the same ids.
        #expect(base.counts == .init(recordings: 3, speakers: 4, profiles: 2, samples: 4, folders: 2, negatives: 1,
                                     syncRecords: 25, syncAccounts: 1, groupLabels: 1))
        #expect(base.groupLabels == [Base.expectedLabel])
        #expect(manifest.v9.words == Base.expectedWords)
        #expect(manifest.v9.summaries == Base.expectedSummaries)
        #expect(manifest.v9.tagIDs == Dictionary(uniqueKeysWithValues: Base.tagIDs.map { ($0.key.uuidString, $0.value.map(\.uuidString)) }))
        #expect(manifest.v9.people.map(\.id) == [ID.sam] && manifest.v9.rules.map(\.id) == [ID.workRule, ID.recordingRule])
        #expect(manifest.v9.received.map(\.id) == [Base.receivedID])
        #expect(manifest.v9.catchUpsDone == Self.catchUpsDone)

        // Both saved voices are synced with agreed hashes and no `tags` group (a V10 build knows none).
        for id in [ID.liam, ID.karan] {
            let row = try #require(base.syncRecords.first { $0.entityID == id })
            #expect(row.typeRaw == SyncRecordType.profile.rawValue && row.pendingRaw == SyncPending.none.rawValue)
            let profileHashes = try JSONDecoder().decode([String: String].self, from: Data(row.baseHashesJSON.utf8))
            #expect(Set(profileHashes.keys) == ["name", "me", "auto", "colour", "meta", "model"], "\(id)")
        }

        // V10: both device rows carry their report and choices; only this Mac's copy names the account.
        #expect(manifest.deviceModels == Self.expectedDeviceModels)
        for id in [Base.macDeviceID, Base.phoneDeviceID] {
            let row = try #require(base.syncRecords.first { $0.entityID == id })
            let deviceHashes = try JSONDecoder().decode([String: String].self, from: Data(row.baseHashesJSON.utf8))
            #expect(row.typeRaw == SyncRecordType.device.rawValue && deviceHashes["body"] != nil)
        }
    }

    static var fixtureDirectory: URL {
        get throws { try #require(Bundle.module.url(forResource: "V10Library", withExtension: nil, subdirectory: "Fixtures")) }
    }

    static var expectedDeviceModels: [Manifest.DeviceModelsRow] {
        [Manifest.DeviceModelsRow(id: Base.macDeviceID, modelsData: macModels.base64EncodedString(),
                                  choicesData: macChoices.base64EncodedString(), choicesAccount: Base.accountHash),
         Manifest.DeviceModelsRow(id: Base.phoneDeviceID, modelsData: phoneModels.base64EncodedString(),
                                  choicesData: phoneChoices.base64EncodedString(), choicesAccount: nil)]
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    // MARK: Writing the store (V10 types, stored fields only)

    typealias V10 = TranscribeSchemaV10

    static func v10Container(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: TranscribeSchemaV10.self)
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
    }

    static func v10VersionHashes() throws -> [String: Data] {
        try MigrationTests.versionHashes(of: Schema(versionedSchema: TranscribeSchemaV10.self))
    }

    /// Everything but the sync state: `V9FixtureWriter.writeLibrary`'s library, written with the V10 types, plus the
    /// devices' V10 fields.
    static func writeLibrary(at url: URL) throws {
        let container = try v10Container(at: url)
        let context = ModelContext(container)

        let work = V10.Folder(id: ID.work, name: "Work", createdAt: date(day: 24, hour: 8, minute: 0))
        let clients = V10.Folder(id: ID.clients, name: "Clients", createdAt: date(day: 24, hour: 8, minute: 5))
        for f in [work, clients] { context.insert(f) }

        let liam = V10.VoiceProfile(id: ID.liam, name: "Liam", colourSlot: 0, embeddingModelKey: Base.modelKey,
                                    now: date(day: 24, hour: 9, minute: 20))
        liam.isMe = true
        let karan = V10.VoiceProfile(id: ID.karan, name: "Karan", colourSlot: 1, embeddingModelKey: Base.modelKey,
                                     now: date(day: 24, hour: 9, minute: 25))
        context.insert(liam)
        context.insert(karan)

        // A (on the iPhone, tagged Work (primary) and Clients): Liam and Karan named; a ready summary.
        let a = recording(context, id: ID.recordingA, createdAt: date(day: 24, hour: 9, minute: 2), channel: CaptureChannel.iphone,
                          detail: Base.iphoneDetail, turns: SeedContent.conversationA, duration: SeedContent.conversationADuration)
        a.folder = work
        a.tagIDs = Base.tagIDs[ID.recordingA]
        a.summaryData = Base.summaryA
        a.autoTitle = Base.autoTitleA
        let a1 = speaker(context, a, id: ID.speakerA1, key: "S1", ordinal: 1, slot: 0, clean: 14.0, total: 15.2,
                         vector: SyntheticVoices.vector(near: .liam, cosine: 0.88, variant: 21), label: .named, profile: liam,
                         coherence: 0.93, trace: Base.trace(key: "S1", clean: 14.0, kind: .unknown, profile: nil,
                                                            reason: "noEligibleProfiles", score: nil, evidence: [],
                                                            channel: CaptureChannel.iphone))
        let a2 = speaker(context, a, id: ID.speakerA2, key: "S2", ordinal: 2, slot: 1, clean: 12.5, total: 13.0,
                         vector: SyntheticVoices.vector(near: .karan, cosine: 0.9, variant: 2), label: .named, profile: karan,
                         coherence: 0.88, trace: Base.trace(key: "S2", clean: 12.5, kind: .unknown, profile: nil, reason: "lowScore",
                                                            score: 0.05, evidence: [V4FixtureWriter.evidence(ID.liam, 0.05)],
                                                            channel: CaptureChannel.iphone))
        finish(a)

        // B (on the Mac, microphone and Mac audio, favourite, its last tag removed, declined here).
        let b = recording(context, id: ID.recordingB, createdAt: date(day: 25, hour: 14, minute: 24), channel: CaptureChannel.mac,
                          detail: Base.macDetail, turns: SeedContent.conversationB, duration: SeedContent.conversationBDuration)
        b.isFavourite = true
        b.hasUnseenResult = true
        b.tagIDs = Base.tagIDs[ID.recordingB]
        b.summaryDeclinedHere = Base.declinedHereB
        let b1 = speaker(context, b, id: ID.speakerB1, key: "S1", ordinal: 1, slot: 0, clean: 11.0, total: 11.4,
                         vector: SyntheticVoices.vector(near: .liam, cosine: 0.86, variant: 5), label: .autoLabelled, profile: liam,
                         score: 0.86, margin: 0.8, coherence: 0.92,
                         trace: Base.trace(key: "S1", clean: 11.0, kind: .auto, profile: ID.liam, reason: "auto", score: 0.86,
                                           evidence: [V4FixtureWriter.evidence(ID.liam, 0.86), V4FixtureWriter.evidence(ID.karan, 0.06)],
                                           channel: CaptureChannel.mac, source: .mic, systemShare: 0.02))
        let b2 = speaker(context, b, id: ID.speakerB2, key: "S2", ordinal: 2, slot: 1, clean: 11.5, total: 13.0,
                         vector: SyntheticVoices.vector(near: .stranger, cosine: 0.9, variant: 20), label: .unnamed,
                         coherence: 0.7, trace: Base.trace(key: "S2", clean: 11.5, kind: .ask, profile: ID.karan, reason: "belowAuto",
                                                           score: 0.44, evidence: [V4FixtureWriter.evidence(ID.karan, 0.44)],
                                                           channel: CaptureChannel.mac, source: .system, systemShare: 0.97))
        b2.rejectedProfileIDs = [ID.karan]
        for s in [b1, b2] { s.captureSource = Base.captureSources[s.id] }
        finish(b)

        // Queued (on the iPhone): saved from always-on while the models were not ready; never synced.
        let queued = V10.Recording(id: ID.queued, createdAt: date(day: 27, hour: 9, minute: 30),
                                   audioFileName: "\(ID.queued.uuidString).wav", source: .alwaysOn)
        context.insert(queued)
        queued.duration = 300
        queued.peaks = V4FixtureWriter.peaks(count: 60)
        queued.marks = [12.0]
        queued.stageRaw = RecordingStage.queued.rawValue
        queued.queueReasonRaw = QueueReason.modelsNotReady.rawValue
        queued.languageRaw = "en"
        queued.captureChannel = CaptureChannel.iphone
        queued.captureDetailJSON = Base.iphoneDetail.json()

        // Samples on both channels: one with no clip, one whose recording was deleted since.
        sample(context, liam, id: ID.liamNamed, vector: SyntheticVoices.base(.liam), origin: .named,
               added: date(day: 24, hour: 9, minute: 20), seconds: 14.0, recordingID: ID.recordingA, speakerID: a1.id,
               clip: (1.0, 5.8), quote: "Hey, Karan. Um, I just want to test out if this transcription app works.",
               channel: CaptureChannel.iphone, input: Base.iphoneDetail.input)
        sample(context, karan, id: ID.karanNamed, vector: SyntheticVoices.base(.karan), origin: .named,
               added: date(day: 24, hour: 9, minute: 25), seconds: 12.5, recordingID: ID.recordingA, speakerID: a2.id,
               clip: nil, quote: nil, channel: CaptureChannel.iphone, input: Base.iphoneDetail.input)
        sample(context, liam, id: ID.liamMac, vector: SyntheticVoices.vector(near: .liam, cosine: 0.86, variant: 5), origin: .confirmed,
               added: date(day: 25, hour: 14, minute: 26), seconds: 11.0, recordingID: ID.recordingB, speakerID: b1.id,
               clip: (0.6, 4.9), quote: "Uh yes, testing the transcription app.", channel: CaptureChannel.mac,
               input: Base.macDetail.input)
        sample(context, liam, id: ID.liamGoneSource, vector: SyntheticVoices.vector(near: .liam, cosine: 0.9, variant: 1),
               origin: .corrected, added: date(day: 26, hour: 10, minute: 6), seconds: 10.4, recordingID: ID.goneRecording,
               speakerID: UUID(uuidString: "C9000000-0000-4000-8000-00000000F001")!, clip: (10.8, 14.8), quote: nil,
               channel: CaptureChannel.mac, input: Base.macDetail.input)

        // A negative: the stranger in B is not Karan.
        let n = V10.VoiceNegative(id: ID.karanNegative, vector: SyntheticVoices.vector(near: .stranger, cosine: 0.9, variant: 20),
                                  embeddingModelKey: Base.modelKey, addedAt: date(day: 25, hour: 15, minute: 0), speechSeconds: 11.5)
        context.insert(n)
        n.profile = karan
        n.sourceRecordingID = ID.recordingB
        n.sourceSpeakerID = b2.id
        n.captureChannel = CaptureChannel.mac
        n.captureInput = Base.macDetail.input

        // A label on Liam's Mac group, anchored on its two members in canonical order.
        let label = V10.VoiceGroupLabel(id: ID.deskLabel, text: "Desk", createdAt: date(day: 26, hour: 11, minute: 0),
                                        embeddingModelKey: Base.modelKey, captureChannel: CaptureChannel.mac,
                                        anchors: Base.deskAnchors)
        context.insert(label)
        label.editedAt = date(day: 26, hour: 11, minute: 5)
        label.profile = liam

        // The dictation word list: two words, one with learned aliases.
        for w in Base.words {
            let word = V10.DictationWord(id: w.id, key: w.key, text: w.text, now: w.createdAt)
            context.insert(word)
            word.aliases = w.aliases
            word.aliasLearnedAt = w.learnedAt
            word.editedAt = w.editedAt
        }

        // This Mac's own device row and the iPhone's, both synced, with V10's report and choices.
        let mac = V10.LibraryDevice(id: Base.macDeviceID, kind: CaptureChannel.mac, appVersion: "0.7.0", summarizerRaw: "ready",
                                    now: date(day: 30, hour: 8, minute: 0))
        mac.summaryModel = "apple.core3"
        mac.activeAt = date(day: 30, hour: 9, minute: 30)
        mac.modelsData = macModels
        mac.choicesData = macChoices
        mac.choicesAccount = Base.accountHash
        let phone = V10.LibraryDevice(id: Base.phoneDeviceID, kind: CaptureChannel.iphone, appVersion: "0.7.0",
                                      summarizerRaw: "unsupported", now: date(day: 30, hour: 8, minute: 10))
        phone.activeAt = date(day: 30, hour: 9, minute: 20)
        phone.modelsData = phoneModels
        phone.choicesData = phoneChoices
        for d in [mac, phone] { context.insert(d) }

        // Sharing: Sam, who gets the tag Work at transcript and B at audio, and this user's summary of a recording
        // someone else shared with them.
        let sam = V10.SharePerson(id: ID.sam, label: "Sam", senderName: "Liam", createdAt: date(day: 30, hour: 11, minute: 0))
        context.insert(sam)
        context.insert(V10.ShareRule(id: ID.workRule, personID: ID.sam, targetKindRaw: ShareTarget.Kind.tag.rawValue,
                                     targetID: ID.work, tagNameKey: "work", levelRaw: ShareLevel.transcript.rawValue,
                                     createdAt: date(day: 30, hour: 11, minute: 1)))
        context.insert(V10.ShareRule(id: ID.recordingRule, personID: ID.sam, targetKindRaw: ShareTarget.Kind.recording.rawValue,
                                     targetID: ID.recordingB, tagNameKey: nil, levelRaw: ShareLevel.audio.rawValue,
                                     createdAt: date(day: 30, hour: 11, minute: 2)))
        context.insert(V10.ReceivedSummary(id: Base.receivedID, ownerKey: Base.ownerKey, recordingID: ID.sharedRecording,
                                           summaryData: Base.receivedSummary, madeAt: date(day: 30, hour: 10, minute: 0)))

        try context.save()
    }

    /// [recordName: base hashes] for every syncable entity, as the record projector computes them, read from a
    /// scratch copy of the V10 store opened by the current build (see the type's doc comment).
    static func agreedHashes(of v10Store: URL) throws -> [String: [String: String]] {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent("v10-fixture-hashes-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }
        let dir = v10Store.deletingLastPathComponent()
        for name in try fm.contentsOfDirectory(atPath: dir.path) where name.hasPrefix("Library.store") {
            try fm.copyItem(at: dir.appendingPathComponent(name), to: scratch.appendingPathComponent(name))
        }
        let container = try ModelContainerFactory.make(inMemory: false, url: scratch.appendingPathComponent("Library.store"))
        // This Mac is the device the migration tests' store runs as (install id "mac"), so its own row projects its
        // choices as the account's; no account row exists yet, so the projector is told the account it joins.
        let projector = RecordProjector(context: container.mainContext, localDeviceID: Base.macDeviceID,
                                        joiningAccount: Base.accountHash)
        var out: [String: [String: String]] = [:]
        for type in SyncRecordType.allCases {
            // Every device row counts (V8): each device agreed its own record, and every other device's arrived by fetch.
            for e in try projector.all(type) where e.isSyncable || type == .device {
                let name = e.recordID.recordName
                out[name] = RecordProjector.hashes(e, unresolved: Base.unresolvedLinks[name] ?? [:])
            }
        }
        return out
    }

    /// `V9FixtureWriter.writeSyncState` with the V10 types: one row per syncable entity, all acknowledged with agreed
    /// hashes, plus Liam's Mac sample that must merge, a sample delete waiting to be sent and B2's unresolved link. The
    /// account row holds engine state and every catch-up up to `"devices.v10"`.
    static func writeSyncState(at url: URL, hashes: [String: [String: String]]) throws {
        let container = try v10Container(at: url)
        let context = ModelContext(container)
        let updatedAt = date(day: 28, hour: 8, minute: 30)
        for (name, base) in hashes.sorted(by: { $0.key < $1.key }) {
            let id = try #require(SyncRecordID(recordName: name))
            let row = V10.SyncRecordState(recordName: name, type: id.type, entityID: id.entityID, now: updatedAt)
            context.insert(row)
            row.systemFields = Data("system-fields:\(name)".utf8)
            row.baseHashesJSON = SyncSchema.sortedJSON(base)
            if let links = Base.unresolvedLinks[name] { row.unresolvedLinksJSON = SyncSchema.sortedJSON(links) }
            if id.entityID == ID.liamMac {
                row.baseHashesJSON = SyncSchema.sortedJSON(base.merging(["~mustMerge": "1"]) { a, _ in a })
                row.pendingRaw = SyncPending.save.rawValue
                row.updatedAt = date(day: 28, hour: 8, minute: 45)
            }
        }
        let gone = SyncRecordID(type: .sample, entityID: ID.deletedSample)
        let deleted = V10.SyncRecordState(recordName: gone.recordName, type: .sample, entityID: ID.deletedSample,
                                          now: date(day: 28, hour: 8, minute: 50))
        context.insert(deleted)
        deleted.systemFields = Data("system-fields:\(gone.recordName)".utf8)
        deleted.baseHashesJSON = SyncSchema.sortedJSON(try #require(hashes[SyncRecordID(type: .sample, entityID: ID.liamNamed).recordName]))
        deleted.pendingRaw = SyncPending.delete.rawValue

        let account = V10.SyncAccountState()
        context.insert(account)
        account.accountHash = Base.accountHash
        account.engineState = Base.engineState
        account.zoneReady = true
        account.lastFetchAt = date(day: 28, hour: 9, minute: 0)
        account.lastSendAt = date(day: 28, hour: 8, minute: 59)
        account.dictationWordsReplayed = true
        account.catchUpsDone = catchUpsDone
        try context.save()
    }

    static func recording(_ context: ModelContext, id: UUID, createdAt: Date, channel: String, detail: CaptureDetail,
                          turns: [ScriptTurn], duration: TimeInterval) -> V10.Recording {
        let r = V10.Recording(id: id, createdAt: createdAt, audioFileName: "\(id.uuidString).wav", source: .microphone)
        context.insert(r)
        let doc = TranscriptDocument(words: SeedContent.allWords(turns), turns: SeedContent.speakerTurns(turns),
                                     asrModelID: Base.asrModelID)
        r.duration = duration
        r.peaks = V4FixtureWriter.peaks(count: 40)
        r.stageRaw = RecordingStage.ready.rawValue
        r.transcriptData = try? doc.encoded()
        r.asrModelID = Base.asrModelID
        r.embeddingModelKey = Base.modelKey
        r.previewText = String(doc.plainText.replacingOccurrences(of: "\n", with: " ").prefix(200))
        r.captureChannel = channel
        r.captureDetailJSON = detail.json()
        return r
    }

    @discardableResult
    static func speaker(_ context: ModelContext, _ r: V10.Recording, id: UUID, key: SpeakerKey, ordinal: Int, slot: Int,
                        clean: Double, total: Double, vector: VoiceVector, label: SpeakerLabelState,
                        profile: V10.VoiceProfile? = nil, score: Double? = nil, margin: Double? = nil, coherence: Double,
                        trace: Data) -> V10.RecordingSpeaker {
        let s = V10.RecordingSpeaker(id: id, key: key, ordinal: ordinal, colourSlot: slot)
        context.insert(s)
        s.recording = r
        s.cleanSeconds = clean
        s.totalSeconds = total
        s.turnCount = r.transcriptData.flatMap { try? TranscriptDocument.decode($0) }?.turns.filter { $0.speakerKey == key }.count ?? 0
        s.vectorData = vector.packed
        s.embeddingModelKey = Base.modelKey
        s.labelRaw = label.rawValue
        s.profile = profile
        s.matchScore = score
        s.matchMargin = margin
        s.vectorCoherence = coherence
        s.matchTraceData = trace
        return s
    }

    static func sample(_ context: ModelContext, _ p: V10.VoiceProfile, id: UUID, vector: VoiceVector, origin: SampleOrigin,
                       added: Date, seconds: Double, recordingID: UUID, speakerID: UUID, clip: (Double, Double)?, quote: String?,
                       channel: String, input: String?) {
        let s = V10.VoiceSample(id: id, vector: vector, embeddingModelKey: Base.modelKey, origin: origin, addedAt: added,
                                speechSeconds: seconds)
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

    /// searchText = lowercased effective title (the typed title, else the automatic one) + transcript + speaker names.
    static func finish(_ r: V10.Recording) {
        var parts: [String] = []
        if let title = r.title ?? r.autoTitle { parts.append(title) }
        if let doc = r.transcriptData.flatMap({ try? TranscriptDocument.decode($0) }) { parts.append(doc.plainText) }
        parts.append(contentsOf: r.speakers.sorted { $0.ordinal < $1.ordinal }.compactMap { $0.profile?.name ?? $0.nameSnapshot })
        r.searchText = parts.joined(separator: "\n").lowercased()
    }

    // MARK: Manifest (read back from a store with the V10 schema)

    /// V9's manifest (every row V9 had, read with the V10 types) plus V10's device fields.
    struct Manifest: Codable, Equatable {
        var v9: V9FixtureWriter.Manifest
        /// V10: every device row's report, choices and the account its choices belong to, by `id.uuidString`.
        var deviceModels: [DeviceModelsRow]

        struct DeviceModelsRow: Codable, Equatable {
            var id: UUID
            var modelsData: String?    // base64
            var choicesData: String?   // base64
            var choicesAccount: String?
        }
    }

    static func readManifest(at url: URL) throws -> Manifest {
        let container = try v10Container(at: url)
        let context = ModelContext(container)
        let recordings = try context.fetch(FetchDescriptor<V10.Recording>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let speakers = try context.fetch(FetchDescriptor<V10.RecordingSpeaker>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let profiles = try context.fetch(FetchDescriptor<V10.VoiceProfile>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let samples = try context.fetch(FetchDescriptor<V10.VoiceSample>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let negatives = try context.fetch(FetchDescriptor<V10.VoiceNegative>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let folders = try context.fetch(FetchDescriptor<V10.Folder>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let states = try context.fetch(FetchDescriptor<V10.SyncRecordState>()).sorted { $0.recordName < $1.recordName }
        let accounts = try context.fetch(FetchDescriptor<V10.SyncAccountState>()).sorted { $0.key < $1.key }
        let labels = try context.fetch(FetchDescriptor<V10.VoiceGroupLabel>()).sorted { $0.id.uuidString < $1.id.uuidString }

        var stages: [String: Int] = [:]
        for r in recordings { stages[RecordingStage(rawValue: r.stageRaw).map { "\($0)" } ?? "\(r.stageRaw)", default: 0] += 1 }

        let base = V4FixtureWriter.Manifest(
            schemaVersion: "\(TranscribeSchemaV10.versionIdentifier)",
            modelKey: Base.modelKey,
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
        let words = try context.fetch(FetchDescriptor<V10.DictationWord>()).sorted { $0.id.uuidString < $1.id.uuidString }
        var summaries: [String: V9FixtureWriter.Manifest.SummaryRow] = [:]
        for r in recordings where r.summaryData != nil || r.autoTitle != nil || r.summaryDeclinedHere != nil {
            summaries[r.id.uuidString] = .init(summaryData: r.summaryData?.base64EncodedString(), autoTitle: r.autoTitle,
                                               summaryDeclinedHere: r.summaryDeclinedHere)
        }
        let devices = try context.fetch(FetchDescriptor<V10.LibraryDevice>()).sorted { $0.id.uuidString < $1.id.uuidString }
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
        let people = try context.fetch(FetchDescriptor<V10.SharePerson>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let rules = try context.fetch(FetchDescriptor<V10.ShareRule>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let received = try context.fetch(FetchDescriptor<V10.ReceivedSummary>()).sorted { $0.id.uuidString < $1.id.uuidString }
        let v9 = V9FixtureWriter.Manifest(
            v8: v8,
            people: people.map { .init(id: $0.id, label: $0.label, senderName: $0.senderName, createdAt: $0.createdAt) },
            rules: rules.map { .init(id: $0.id, personID: $0.personID, targetKindRaw: $0.targetKindRaw, targetID: $0.targetID,
                                     tagNameKey: $0.tagNameKey, levelRaw: $0.levelRaw, createdAt: $0.createdAt) },
            received: received.map { .init(id: $0.id, ownerKey: $0.ownerKey, recordingID: $0.recordingID,
                                           summaryData: $0.summaryData.base64EncodedString(), madeAt: $0.madeAt) })
        return Manifest(v9: v9, deviceModels: devices.map {
            .init(id: $0.id, modelsData: $0.modelsData?.base64EncodedString(), choicesData: $0.choicesData?.base64EncodedString(),
                  choicesAccount: $0.choicesAccount)
        })
    }
}
