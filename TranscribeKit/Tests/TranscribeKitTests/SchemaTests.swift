import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

@Suite("WP3: schema")
@MainActor
struct SchemaTests {
    @Test func migrationPlanListsV1ToV13() {
        let schemas = TranscribeMigrationPlan.schemas
        #expect(schemas.count == 13)
        #expect(schemas[0] == TranscribeSchemaV1.self && schemas[1] == TranscribeSchemaV2.self && schemas[2] == TranscribeSchemaV3.self
                && schemas[3] == TranscribeSchemaV4.self && schemas[4] == TranscribeSchemaV5.self && schemas[5] == TranscribeSchemaV6.self
                && schemas[6] == TranscribeSchemaV7.self && schemas[7] == TranscribeSchemaV8.self && schemas[8] == TranscribeSchemaV9.self
                && schemas[9] == TranscribeSchemaV10.self && schemas[10] == TranscribeSchemaV11.self
                && schemas[11] == TranscribeSchemaV12.self && schemas[12] == TranscribeSchemaV13.self)
        #expect(TranscribeMigrationPlan.stages.count == 12)
        #expect(TranscribeSchemaV1.versionIdentifier == Schema.Version(1, 0, 0))
        #expect(TranscribeSchemaV1.models.count == 5)
        #expect(TranscribeSchemaV2.versionIdentifier == Schema.Version(2, 0, 0))
        #expect(TranscribeSchemaV2.models.count == 6)
        #expect(TranscribeSchemaV3.versionIdentifier == Schema.Version(3, 0, 0))
        #expect(TranscribeSchemaV3.models.count == 8)
        let v3Names = Set(TranscribeSchemaV3.models.map { String(describing: $0) })
        #expect(v3Names == ["Recording", "RecordingSpeaker", "VoiceProfile", "VoiceSample", "Folder", "VoiceNegative",
                            "SyncRecordState", "SyncAccountState"])
        #expect(TranscribeSchemaV4.versionIdentifier == Schema.Version(4, 0, 0))
        #expect(TranscribeSchemaV4.models.count == 9)
        let v4Names = Set(TranscribeSchemaV4.models.map { String(describing: $0) })
        #expect(v4Names == v3Names.union(["VoiceGroupLabel"]))
        #expect(TranscribeSchemaV5.versionIdentifier == Schema.Version(5, 0, 0))
        #expect(TranscribeSchemaV5.models.count == 9)
        #expect(Set(TranscribeSchemaV5.models.map { String(describing: $0) }) == v4Names)
        // V6 adds a field, no entity: a tag is the `Folder` entity, which keeps its name.
        #expect(TranscribeSchemaV6.versionIdentifier == Schema.Version(6, 0, 0))
        #expect(TranscribeSchemaV6.models.count == 9)
        #expect(Set(TranscribeSchemaV6.models.map { String(describing: $0) }) == v4Names)
        // V7 adds the dictation word list.
        #expect(TranscribeSchemaV7.versionIdentifier == Schema.Version(7, 0, 0))
        #expect(TranscribeSchemaV7.models.count == 10)
        #expect(Set(TranscribeSchemaV7.models.map { String(describing: $0) }) == v4Names.union(["DictationWord"]))
        // V8 adds the device list (and summary fields on existing models).
        #expect(TranscribeSchemaV8.versionIdentifier == Schema.Version(8, 0, 0))
        #expect(TranscribeSchemaV8.models.count == 11)
        #expect(Set(TranscribeSchemaV8.models.map { String(describing: $0) }) == v4Names.union(["DictationWord", "LibraryDevice"]))
        // V9 adds sharing: people, rules and the recipient's own summaries.
        #expect(TranscribeSchemaV9.versionIdentifier == Schema.Version(9, 0, 0))
        #expect(TranscribeSchemaV9.models.count == 14)
        #expect(Set(TranscribeSchemaV9.models.map { String(describing: $0) })
                == v4Names.union(["DictationWord", "LibraryDevice", "SharePerson", "ShareRule", "ReceivedSummary"]))
        // V10 adds fields to the device list (model providers), no entity.
        #expect(TranscribeSchemaV10.versionIdentifier == Schema.Version(10, 0, 0))
        #expect(TranscribeSchemaV10.models.count == 14)
        #expect(Set(TranscribeSchemaV10.models.map { String(describing: $0) })
                == Set(TranscribeSchemaV9.models.map { String(describing: $0) }))
        // V11 adds a field to saved voices (their tags), no entity.
        #expect(TranscribeSchemaV11.versionIdentifier == Schema.Version(11, 0, 0))
        #expect(TranscribeSchemaV11.models.count == 14)
        #expect(Set(TranscribeSchemaV11.models.map { String(describing: $0) })
                == Set(TranscribeSchemaV10.models.map { String(describing: $0) }))
        // V12 adds a field to saved voices (their contact's fingerprints, `contact-sync.md`), no entity.
        #expect(TranscribeSchemaV12.versionIdentifier == Schema.Version(12, 0, 0))
        #expect(TranscribeSchemaV12.models.count == 14)
        #expect(Set(TranscribeSchemaV12.models.map { String(describing: $0) })
                == Set(TranscribeSchemaV11.models.map { String(describing: $0) }))
        // V13 adds a recording's sections and a tag's description (`tag-sections.md`), no entity.
        #expect(TranscribeSchemaV13.versionIdentifier == Schema.Version(13, 0, 0))
        #expect(TranscribeSchemaV13.models.count == 14)
        #expect(Set(TranscribeSchemaV13.models.map { String(describing: $0) })
                == Set(TranscribeSchemaV12.models.map { String(describing: $0) }))
        // The aliases name the current schema.
        #expect(Recording.self == TranscribeSchemaV13.Recording.self && VoiceNegative.self == TranscribeSchemaV13.VoiceNegative.self)
        #expect(SyncRecordState.self == TranscribeSchemaV13.SyncRecordState.self)
        #expect(SyncAccountState.self == TranscribeSchemaV13.SyncAccountState.self)
        #expect(RecordingSpeaker.self == TranscribeSchemaV13.RecordingSpeaker.self && VoiceSample.self == TranscribeSchemaV13.VoiceSample.self)
        #expect(VoiceProfile.self == TranscribeSchemaV13.VoiceProfile.self && VoiceGroupLabel.self == TranscribeSchemaV13.VoiceGroupLabel.self)
        #expect(Folder.self == TranscribeSchemaV13.Folder.self && TranscribeKit.Tag.self == TranscribeSchemaV13.Folder.self)
        #expect(DictationWord.self == TranscribeSchemaV13.DictationWord.self && LibraryDevice.self == TranscribeSchemaV13.LibraryDevice.self)
        #expect(SharePerson.self == TranscribeSchemaV13.SharePerson.self && ShareRule.self == TranscribeSchemaV13.ShareRule.self)
        #expect(ReceivedSummary.self == TranscribeSchemaV13.ReceivedSummary.self)
    }

    /// V8's `summary` is a group of its own made only of an added field, so every recording without a summary (all of
    /// them right after the upgrade, and any record an older build wrote) has exactly the hash map a V7 build agreed:
    /// no `summary` entry, every other group unchanged. A summary adds the group and changes nothing else.
    @Test func aRecordingWithoutASummaryHashesAsBefore() throws {
        typealias G = SyncSchema.Group
        #expect(SyncSchema.groups(.recording)[G.summary] == ["summary"])
        #expect(SyncSchema.addedFields(.recording) == ["tagIDs", "summary", "spaceID", "spaceSetByHand", "sections"])   // V11, V13
        #expect(SyncSchema.groupNames(.recording) == ["fav", "folder", "meta", "result", "sections", "space", "summary", "tags", "title"])

        let v7: [String: SyncValue] = ["title": .string("Standup"), "isFavourite": .int(0), "folderID": .null,
                                       "tagIDs": .strings(["none"]), "sv": .int(1)]
        let before = SyncSchema.hashes(v7, type: .recording)
        #expect(before[G.summary] == nil)
        #expect(Set(before.keys) == ["meta", "title", "fav", "folder", "result", "tags"])
        #expect(SyncSchema.hashes(v7.merging(["summary": .null]) { $1 }, type: .recording) == before)

        let summary = SyncValue.bytes(Data(#"{"status":"ready","v":1}"#.utf8))
        let with = SyncSchema.hashes(v7.merging(["summary": summary]) { $1 }, type: .recording)
        #expect(with[G.summary] != nil)
        #expect(with.filter { $0.key != G.summary } == before)

        // A real recording with no summary projects `summary: .null` and so hashes without the group.
        let h = try WP3Harness()
        defer { h.cleanup() }
        let id = try h.readyRecording(turns: SeedContent.conversationB, drafts: [])
        let r = try h.recording(id)
        #expect(RecordProjector.fields(.recording(r))["summary"] == .null)
        #expect(RecordProjector.hashes(.recording(r))[G.summary] == nil)
        r.summaryData = Data(#"{"status":"ready","v":1}"#.utf8)
        #expect(RecordProjector.fields(.recording(r))["summary"]?.bytesValue == r.summaryData)
        #expect(RecordProjector.hashes(.recording(r))[G.summary] == with[G.summary])
    }

    /// V10's `models` and `choices` are added fields of the device's one group, so a device row without them (every row
    /// right after the upgrade, and any record a V9 build wrote) has exactly the hash a V9 build agreed. A value changes
    /// the group's hash as any field does.
    @Test func aDeviceWithoutModelsOrChoicesHashesAsBefore() throws {
        typealias G = SyncSchema.Group
        #expect(SyncSchema.groups(.device)[G.body] == ["kind", "appVersion", "summarizer", "summaryModel", "activeAt", "createdAt",
                                                       "models", "choices"])
        #expect(SyncSchema.addedFields(.device) == ["models", "choices"])
        #expect(SyncSchema.groupNames(.device) == [G.body])

        let v9: [String: SyncValue] = ["kind": .string("mac"), "appVersion": .string("0.5.0"), "summarizer": .string("ready"),
                                       "summaryModel": .string("apple.core3"), "activeAt": .dateMillis(1_000),
                                       "createdAt": .dateMillis(500), "sv": .int(1)]
        let before = SyncSchema.hashes(v9, type: .device)
        #expect(Set(before.keys) == [G.body])
        #expect(SyncSchema.hashes(v9.merging(["models": .null, "choices": .null]) { $1 }, type: .device) == before)
        let models = SyncSchema.hashes(v9.merging(["models": .bytes(Data(#"{"v":1}"#.utf8))]) { $1 }, type: .device)
        let choices = SyncSchema.hashes(v9.merging(["choices": .bytes(Data(#"{"v":1}"#.utf8))]) { $1 }, type: .device)
        #expect(models[G.body] != before[G.body] && choices[G.body] != before[G.body] && models[G.body] != choices[G.body])

        // A real row with neither projects both as `.null` and hashes as the V9 record.
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let d = LibraryDevice(id: UUID(), kind: "mac", appVersion: "0.5.0", summarizerRaw: "ready",
                              now: Date(timeIntervalSince1970: 0.5))
        container.mainContext.insert(d)
        d.summaryModel = "apple.core3"
        d.activeAt = Date(timeIntervalSince1970: 1)
        let fields = RecordProjector.fields(.device(d, isLocal: false))
        #expect(fields["models"] == .null && fields["choices"] == .null)
        #expect(RecordProjector.hashes(.device(d, isLocal: false)) == before)
    }

    /// Samples added at the same moment (a seed, a merge) keep one order on every draw: by id.
    @Test func sortedSamplesBreaksTiesByID() throws {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let context = container.mainContext
        let p = VoiceProfile(name: "Tom", colourSlot: 2, embeddingModelKey: EmbeddingModelID.fake.key, now: Seeds.Dates.a)
        context.insert(p)
        let ids = ["C0000000-0000-4000-8000-000000000003", "A0000000-0000-4000-8000-000000000002",
                   "B0000000-0000-4000-8000-000000000001"].map { UUID(uuidString: $0)! }
        for (i, id) in ids.enumerated() {
            let s = VoiceSample(id: id, vector: SyntheticVoices.vector(near: .karan, cosine: 0.9, variant: i),
                                embeddingModelKey: EmbeddingModelID.fake.key, origin: .confirmed, addedAt: Seeds.Dates.b, speechSeconds: 10)
            context.insert(s)
            s.profile = p
        }
        let earlier = VoiceSample(id: UUID(uuidString: "F0000000-0000-4000-8000-000000000009")!,
                                  vector: SyntheticVoices.base(.karan), embeddingModelKey: EmbeddingModelID.fake.key,
                                  origin: .named, addedAt: Seeds.Dates.c, speechSeconds: 12)
        context.insert(earlier)
        earlier.profile = p
        try context.save()
        #expect(p.sortedSamples.map(\.id) == [earlier.id] + ids.sorted { $0.uuidString < $1.uuidString })
    }

    @Test func v3StoreRoundTripsChannelsAndSyncState() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("v3-schema-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        let entity = UUID()
        let detail = CaptureDetail(hardwareModel: "Mac15,3", input: CaptureDetail.Input.usbAudio, inputName: "Desk mic",
                                   inputModelUID: "usb:1234", routeChanged: true)
        let id = Seeds.ID.recordingB
        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL)
            let store = LibraryStore(context: container.mainContext, paths: paths, deviceIdentity: FixedDeviceIdentity("d"),
                                     clock: .frozen(Seeds.Dates.d), localChannel: CaptureChannel.mac)
            try store.createRecording(id: id, createdAt: Seeds.Dates.b, audioFileName: "b.wav", source: .microphone)
            try store.finishCapture(id: id, audio: CapturedAudio(url: paths.audioURL(fileName: "b.wav"), duration: 24,
                                                                 marks: [], peaks: [], detail: detail), language: .automatic)
            let state = SyncRecordState(recordName: "\(SyncRecordType.recording.prefix).\(entity.uuidString)",
                                        type: .recording, entityID: entity, now: Seeds.Dates.d)
            state.pendingRaw = 1
            container.mainContext.insert(state)
            let account = SyncAccountState()
            account.zoneReady = true
            account.engineState = Data([1, 2, 3])
            container.mainContext.insert(account)
            try container.mainContext.save()
        }

        let container = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL)
        let context = container.mainContext
        let r = try #require(try context.fetch(FetchDescriptor<Recording>()).first)
        #expect(r.captureChannel == CaptureChannel.mac)
        #expect(CaptureDetail.decode(r.captureDetailJSON) == detail)
        let state = try #require(try context.fetch(FetchDescriptor<SyncRecordState>()).first)
        #expect(state.recordName == "rec.\(entity.uuidString)" && state.typeRaw == "Recording" && state.entityID == entity)
        #expect(state.baseHashesJSON == Data("{}".utf8) && state.systemFields == nil && state.pendingRaw == 1)
        #expect(state.unresolvedLinksJSON == nil && state.updatedAt == Seeds.Dates.d)
        let account = try #require(try context.fetch(FetchDescriptor<SyncAccountState>()).first)
        #expect(account.key == "default" && account.zoneReady && account.engineState == Data([1, 2, 3]))
        #expect(account.accountHash == nil && account.pausedReasonRaw == nil && account.lastFetchAt == nil)
    }

    @Test func syncRecordStateNamesAreUnique() throws {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let context = container.mainContext
        let entity = UUID()
        let name = "vs.\(entity.uuidString)"
        context.insert(SyncRecordState(recordName: name, type: .sample, entityID: entity, now: Seeds.Dates.a))
        try context.save()
        let again = SyncRecordState(recordName: name, type: .sample, entityID: entity, now: Seeds.Dates.b)
        again.pendingRaw = 2
        context.insert(again)
        try context.save()
        // `.unique` upserts: one row, with the later values.
        let rows = try context.fetch(FetchDescriptor<SyncRecordState>())
        #expect(rows.count == 1 && rows.first?.pendingRaw == 2)
    }

    @Test func v2StoreRoundTripsNegativesAndTraces() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("v2-schema-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        let d = Seeds.ID.recordingD
        var expectedTrace: MatchTrace?
        var expectedNegative: (vector: VoiceVector?, source: UUID?, recording: UUID?)?

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL)
            let h = try WP3Harness(container: container, paths: paths)
            try h.seed(.askKaran)
            // A trace from a pipeline-style match, then a reject that stores a negative.
            let id = try h.separatedRecording(turns: SeedContent.conversationB, drafts: [
                WP3Docs.draft("S1", 1, clean: 12, vector: SyntheticVoices.vector(near: .liam, cosine: 0.8, variant: 44))])
            try h.matchLikeThePipeline(id)
            let s1 = try #require(try h.recording(id).speaker("S1"))
            expectedTrace = try JSONDecoder().decode(MatchTrace.self, from: try #require(s1.matchTraceData))
            try h.store.rejectSuggestion(recordingID: d, key: "S2")
            let s2 = try #require(try h.recording(d).speaker("S2"))
            let karan = try #require(try h.profile(named: "Karan"))
            #expect(karan.negatives.count == 1)
            expectedNegative = (s2.vector, s2.id, d)
        }

        let container = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL)
        let context = container.mainContext
        let negatives = try context.fetch(FetchDescriptor<VoiceNegative>())
        #expect(negatives.count == 1)
        let n = try #require(negatives.first)
        #expect(n.vector == expectedNegative?.vector && n.vector != nil)
        #expect(n.embeddingModelKey == EmbeddingModelID.fake.key)
        #expect(n.sourceSpeakerID == expectedNegative?.source && n.sourceRecordingID == expectedNegative?.recording)
        #expect(n.profile?.id == Seeds.ID.karan && n.speechSeconds == 11.5)
        let speakers = try context.fetch(FetchDescriptor<RecordingSpeaker>())
        let traced = speakers.compactMap(\.matchTraceData)
        #expect(traced.count == 1)
        let trace = try JSONDecoder().decode(MatchTrace.self, from: try #require(traced.first))
        #expect(trace == expectedTrace && trace.kind == .auto && trace.profileID == Seeds.ID.liam)
    }

    @Test func onDiskStoreSurvivesCloseAndReopen() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wp3-schema-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.prepare()
        let vector = SyntheticVoices.vector(near: .karan, cosine: 0.9, variant: 2)

        do {
            let container = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL)
            let store = LibraryStore(context: container.mainContext, paths: paths,
                                     deviceIdentity: FixedDeviceIdentity("d"), clock: .frozen(Seeds.Dates.d),
                                     localChannel: CaptureChannel.iphone)
            let id = Seeds.ID.recordingB
            try store.createRecording(id: id, createdAt: Seeds.Dates.b, audioFileName: "b.wav", source: .imported)
            try store.finishCapture(id: id, audio: CapturedAudio(url: paths.audioURL(fileName: "b.wav"), duration: 24,
                                                                 marks: [14], peaks: [0.25, 1]), language: .language("en"))
            try store.checkpointTranscript(id: id, document: WP3Docs.paragraphs(SeedContent.conversationB))
            try store.checkpointSeparation(id: id, document: WP3Docs.speakers(SeedContent.conversationB), speakers: [
                WP3Docs.draft("S1", 1, clean: 11, vector: SyntheticVoices.vector(near: .liam, cosine: 0.9, variant: 1)),
                WP3Docs.draft("S2", 2, clean: 11.5, vector: vector),
            ])
            _ = try store.applyMatches(id: id, decisions: [:], policy: .default)
            _ = try store.nameSpeaker(recordingID: id, key: "S2", as: .newPerson(name: "Karan"), remember: true)
            _ = try store.createTag(name: "Work")
            _ = try store.stampCaptureChannels()
        }

        let container = try ModelContainerFactory.make(inMemory: false, url: paths.storeURL)
        let context = container.mainContext
        let r = try #require(try context.fetch(FetchDescriptor<Recording>()).first)
        #expect(r.id == Seeds.ID.recordingB && r.source == .imported && r.duration == 24 && r.marks == [14])
        #expect(r.peaks == [0.25, 1] && r.language == .language("en") && r.stage == .ready)
        #expect(r.transcript == WP3Docs.speakers(SeedContent.conversationB))
        #expect(r.sortedSpeakers.map(\.displayName) == ["Speaker 1", "Karan"])
        let karan = try #require(try context.fetch(FetchDescriptor<VoiceProfile>()).first)
        #expect(karan.name == "Karan" && karan.samples.count == 1 && karan.samples[0].vector == vector)
        #expect(karan.samples[0].origin == .named && karan.speakers.count == 1)
        #expect(try context.fetchCount(FetchDescriptor<Folder>()) == 1)
        #expect(r.captureChannel == CaptureChannel.iphone && karan.samples[0].captureChannel == CaptureChannel.iphone)
        let store = LibraryStore(context: context, paths: paths, deviceIdentity: FixedDeviceIdentity("d"), clock: .system,
                                 localChannel: CaptureChannel.iphone)
        #expect(try store.stampCaptureChannels() == 0)
    }
}
