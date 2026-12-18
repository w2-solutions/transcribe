import CloudKit
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeCloudKit
@testable import TranscribeFakes
@testable import TranscribeKit

/// The CloudKit codec (stage 8a): `SyncRecord` → `CKRecord` (encrypted values, a compressed asset) → archived as if
/// it had crossed the network → `SyncRecord` gives identical fields, for every record type of a real library.
@Suite("CloudKit: record codec")
@MainActor
struct CKRecordCodecTests {
    let outgoing = FileManager.default.temporaryDirectory.appendingPathComponent("ckcodec-\(UUID().uuidString)", isDirectory: true)
    var codec: CKRecordCodec { CKRecordCodec(outgoingDirectory: outgoing) }

    /// The seeded library plus a folder, a negative, a group label, two dictation words (one with aliases, one
    /// without), two devices (one with a summary model, one without), an audio marker, odd floats and empty lists: every
    /// record type and field kind.
    func library() throws -> (ModelContainer, [SyncRecord]) {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let context = container.mainContext
        let paths = AppPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent("ckcodec-lib-\(UUID().uuidString)"))
        try paths.prepare()
        try Seeds.apply(.library, context: context, paths: paths, clock: .frozen(Seeds.Dates.d))
        let profile = try #require(try context.fetch(FetchDescriptor<VoiceProfile>()).first)
        let recording = try #require(try context.fetch(FetchDescriptor<Recording>()).first)
        let folder = Folder(name: "Work ✓", createdAt: Date(timeIntervalSince1970: 1_763_500_000.123_4))
        context.insert(folder)
        recording.folder = folder
        profile.tagIDs = [folder.id]                           // V11: a voice's tags
        recording.marks = []                                   // an empty list of doubles
        recording.peaks = [0, 0.333_333_34, 1, -0.0]
        recording.summaryData = Data(#"{"by":{"inputs":"h1:ab"},"status":"ready","title":"Plan ✓","v":1}"#.utf8)   // V8
        let negative = VoiceNegative(vector: try #require(VoiceVector(raw: [0.1, -0.2, 0.3])), embeddingModelKey: "k",
                                     addedAt: Date(timeIntervalSince1970: 1_763_500_001.000_9), speechSeconds: 6.5)
        negative.profile = profile
        negative.captureChannel = CaptureChannel.mac
        context.insert(negative)
        let anchor = try #require(VoiceVector(raw: [0.6, -0.8, 0.333_333_34]))
        let label = VoiceGroupLabel(text: "Speakerphone ✓", createdAt: Date(timeIntervalSince1970: 1_763_500_002.000_4),
                                    embeddingModelKey: "k", captureChannel: CaptureChannel.mac, anchors: [anchor, anchor])
        context.insert(label)
        label.editedAt = Date(timeIntervalSince1970: 1_763_500_062.999_6)
        label.profile = profile
        let niamh = DictationWord(id: DictationWordRules.id(forKey: "niamh"), key: "niamh", text: "Niamh",
                                  now: Date(timeIntervalSince1970: 1_763_500_003.000_7))
        niamh.learnedAliases = [LearnedAlias(text: "Neve", learnedAt: Date(timeIntervalSince1970: 1_763_500_004.000_2)),
                                LearnedAlias(text: "Nieve", learnedAt: Date(timeIntervalSince1970: 1_763_500_005.999_9))]
        context.insert(niamh)
        context.insert(DictationWord(id: DictationWordRules.id(forKey: "sinéad"), key: "sinéad", text: "Sinéad",
                                     now: Date(timeIntervalSince1970: 1_763_500_006.5)))   // empty alias lists
        let mac = LibraryDevice(id: try #require(DeviceRecordID.id(installID: "mac")), kind: CaptureChannel.mac,
                                appVersion: "0.5.0", summarizerRaw: "ready", now: Date(timeIntervalSince1970: 1_763_500_007.000_3))
        mac.summaryModel = "apple.core3"
        mac.activeAt = Date(timeIntervalSince1970: 1_763_503_607.999_7)
        context.insert(mac)                                    // V8
        context.insert(LibraryDevice(id: try #require(DeviceRecordID.id(installID: "phone")), kind: CaptureChannel.iphone,
                                     appVersion: "0.5.0", summarizerRaw: "unsupported",
                                     now: Date(timeIntervalSince1970: 1_763_500_008.5)))   // no summary model
        // V9: a person, a rule on a tag (with its name key) and one on a recording (without), a received summary.
        let sam = SharePerson(label: "Sam ✓", senderName: "Liam", createdAt: Date(timeIntervalSince1970: 1_763_500_009.000_4))
        context.insert(sam)
        context.insert(ShareRule(personID: sam.id, targetKindRaw: ShareTarget.Kind.tag.rawValue, targetID: folder.id,
                                 tagNameKey: Folder.nameKey(folder.name), levelRaw: ShareLevel.transcript.rawValue,
                                 createdAt: Date(timeIntervalSince1970: 1_763_500_010.000_6)))
        context.insert(ShareRule(personID: sam.id, targetKindRaw: ShareTarget.Kind.recording.rawValue, targetID: recording.id,
                                 tagNameKey: nil, levelRaw: ShareLevel.audio.rawValue,
                                 createdAt: Date(timeIntervalSince1970: 1_763_500_011.5)))
        let ownerKey = String(repeating: "cd", count: 32), shared = UUID()
        context.insert(ReceivedSummary(id: ReceivedSummaryID.id(ownerKey: ownerKey, recordingID: shared), ownerKey: ownerKey,
                                       recordingID: shared,
                                       summaryData: Data(#"{"by":{"inputs":"h1:cd"},"status":"ready","title":"Theirs ✓","v":1}"#.utf8),
                                       madeAt: Date(timeIntervalSince1970: 1_763_500_012.000_1)))
        let speakers = try context.fetch(FetchDescriptor<RecordingSpeaker>())
        speakers.first?.rejectedProfileIDs = [UUID(), UUID()]
        speakers.last?.rejectedProfileIDs = []                 // an empty list of strings
        speakers.first?.matchScore = 0.123_456_789
        speakers.first?.captureSource = SpeakerSource.system.rawValue   // V5; the other speakers keep nil (the mic)
        try context.save()

        let projector = RecordProjector(context: context)
        var records: [SyncRecord] = []
        for type in SyncRecordType.libraryCases {
            for e in try projector.all(type) { records.append(RecordProjector.record(e)) }
        }
        // A marker has no entity: it comes from AudioSync's descriptor.
        records.append(AudioMarker.record(AudioDescriptor(recordingID: recording.id, format: .aac16kMono, bytes: 14_400_123,
                                                          sha256: String(repeating: "ab", count: 32),
                                                          duration: 3_600.016_5)))
        return (container, records)
    }

    /// What arrives from the server: the whole record archived and decoded again (values, encrypted values, assets).
    func overTheWire(_ record: CKRecord) throws -> CKRecord {
        let data = try NSKeyedArchiver.archivedData(withRootObject: record, requiringSecureCoding: true)
        return try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: CKRecord.self, from: data))
    }

    @Test func everyProjectedFieldHasAKind() throws {
        let (_, records) = try library()
        #expect(Set(records.map(\.id.type)) == Set(SyncRecordType.allCases))
        for record in records {
            #expect(Set(record.fields.keys) == Set(CKRecordCodec.kinds(record.id.type).keys), "\(record.id.type)")
            for (name, value) in record.fields where value != .null {
                let kind = try #require(CKRecordCodec.kinds(record.id.type)[name])
                #expect(Self.kind(of: value) == kind, "\(record.id.type).\(name)")
            }
        }
    }

    @Test func roundTripsEveryTypeThroughEncryptedValuesAndAssets() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let (_, records) = try library()
        var sawAsset = false
        for record in records {
            let ck = try codec.encode(record)
            #expect(ck.recordType == record.id.type.rawValue)
            #expect(ck.recordID.zoneID.zoneName == "Library")
            #expect(ck.recordID.recordName == record.id.recordName)
            // Only sv (and an asset) are plain values; every other field is encrypted.
            let encrypted = Set(ck.encryptedValues.allKeys())
            for key in Set(ck.allKeys()).subtracting(encrypted) {
                #expect(key == SyncSchema.versionField || ck[key] is CKAsset, "\(record.id.recordName).\(key) is not encrypted")
            }
            #expect(!encrypted.contains(SyncSchema.versionField))
            #expect(!encrypted.isEmpty)
            if record.id.type == .audio {
                // The marker: its four fields encrypted, sv plain, no asset.
                #expect(encrypted == ["bytes", "sha256", "format", "duration"])
                #expect(Set(ck.allKeys()).subtracting(encrypted) == [SyncSchema.versionField])
                #expect(ck.recordType == "RecordingAudio")
                #expect(ck.recordID.recordName.hasPrefix("au."))
            }
            if record.id.type == .device {
                // A device: every field encrypted (a missing summary model is simply absent), sv plain.
                let expected: Set<String> = record.fields["summaryModel"] == .null
                    ? ["kind", "appVersion", "summarizer", "activeAt", "createdAt"]
                    : ["kind", "appVersion", "summarizer", "summaryModel", "activeAt", "createdAt"]
                #expect(encrypted == expected)
                #expect(ck.recordType == "Device")
                #expect(ck.recordID.recordName.hasPrefix("dv."))
            }
            if record.id.type == .dictationWord, record.fields["aliases"] != .strings([]) {
                // A word with aliases: every field encrypted, sv plain; the name is derived from the key.
                #expect(encrypted == ["key", "text", "createdAt", "editedAt", "aliases", "aliasLearnedAt"])
                #expect(ck.recordType == "DictationWord")
                #expect(ck.recordID.recordName == "dw.\(DictationWordRules.id(forKey: "niamh").uuidString)")
            }
            if case .asset? = record.fields["transcript"] {
                sawAsset = true
                let asset = try #require(ck["transcript"] as? CKAsset)
                #expect(asset.fileURL?.pathExtension == "lzfse")
            }
            let back = try #require(try codec.decode(try overTheWire(ck)))
            #expect(back.id == record.id)
            // A recording or voice whose tags were never written here (V6 or V11 `tagIDs` nil) sends nothing for them,
            // and an absent list reads back empty; both hash the same, as missing (`SyncSchema.values`).
            var expected = record.fields
            if record.id.type == .recording || record.id.type == .profile, expected["tagIDs"] == .null {
                expected["tagIDs"] = .strings([])
            }
            // The same for a voice's contact fingerprints never written here (V12 `contactKeys` nil).
            if record.id.type == .profile, expected["contactKeys"] == .null {
                expected["contactKeys"] = .strings([])
            }
            #expect(back.fields == expected, "\(record.id.recordName)")
            #expect(SyncSchema.hashes(back) == SyncSchema.hashes(record))
            #expect(back.systemFields != nil)
        }
        #expect(sawAsset, "the seeded library has a transcript")
    }

    @Test func assetsAreCompressedAndRemovedAfterSending() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .recording, entityID: UUID())
        let transcript = Data(String(repeating: "hello transcript ", count: 500).utf8)
        let ck = try codec.encode(SyncRecord(id: id, fields: ["transcript": .asset(transcript), "sv": .int(1)]))
        let url = try #require((ck["transcript"] as? CKAsset)?.fileURL)
        #expect(url.deletingLastPathComponent().standardizedFileURL == outgoing.standardizedFileURL)
        #expect(url.lastPathComponent.hasPrefix(id.recordName + "-"))
        #expect(try Data(contentsOf: url).count < transcript.count / 4)
        #expect(try codec.decode(ck)?.fields["transcript"] == .asset(transcript))
        codec.removeOutgoingAssets(recordNames: ["rec.someone-else"])
        #expect(FileManager.default.fileExists(atPath: url.path))
        codec.removeOutgoingAssets(recordNames: [id.recordName])
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func systemFieldsMakeAnUpdateAndNilMakesANewRecord() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .folder, entityID: UUID())
        let fields: [String: SyncValue] = ["name": .string("Work"), "createdAt": .dateMillis(1_763_500_000_123), "sv": .int(1)]
        let first = try codec.encode(SyncRecord(id: id, fields: fields))
        let system = CKRecordCodec.systemFields(first)
        // Rebuilt from system fields: same record, carrying the new values.
        let update = try codec.encode(SyncRecord(id: id, fields: fields.merging(["name": .string("Home")]) { $1 }, systemFields: system))
        #expect(update.recordID == first.recordID)
        #expect(update.encryptedValues.object(forKey: "name") as? String == "Home")
        #expect(CKRecordCodec.systemFields(update) == system)
        // System fields of another record, or garbage, say nothing about this one: it goes out as new.
        let other = try codec.encode(SyncRecord(id: SyncRecordID(type: .folder, entityID: UUID()), fields: fields))
        let wrong = try codec.encode(SyncRecord(id: id, fields: fields, systemFields: CKRecordCodec.systemFields(other)))
        #expect(wrong.recordID == first.recordID)
        let junk = try codec.encode(SyncRecord(id: id, fields: fields, systemFields: Data("x".utf8)))
        #expect(junk.recordID == first.recordID)
    }

    @Test func nullClearsAValueOnUpdateAndEmptyListsReadBackEmpty() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .speaker, entityID: UUID())
        let named = try codec.encode(SyncRecord(id: id, fields: ["nameSnapshot": .string("Karan"),
                                                                 "rejectedProfileIDs": .strings([UUID().uuidString])]))
        let cleared = try codec.encode(SyncRecord(id: id, fields: ["nameSnapshot": .null, "rejectedProfileIDs": .strings([])],
                                                  systemFields: CKRecordCodec.systemFields(named)))
        #expect(cleared.encryptedValues.object(forKey: "nameSnapshot") == nil)
        let back = try #require(try codec.decode(try overTheWire(cleared)))
        #expect(back.fields["nameSnapshot"] == .null)
        #expect(back.fields["rejectedProfileIDs"] == .strings([]))
        #expect(back.fields["marks"] == nil)                  // not a speaker field
        #expect(back.fields["sv"] == .int(1))                 // absent sv reads as 1
    }

    @Test func numbersKeepTheirKindAndUnknownFieldsAreKept() throws {
        let id = SyncRecordID(type: .speaker, entityID: UUID())
        let ck = CKRecord(recordType: "Speaker", recordID: codec.recordID(id))
        ck.encryptedValues.setObject(NSNumber(value: 3), forKey: "matchScore")      // a whole double sent as an int
        ck.encryptedValues.setObject(NSNumber(value: 2.0), forKey: "ordinal")       // and the reverse
        ck.encryptedValues.setObject("x" as NSString, forKey: "futureField")
        ck["sv"] = NSNumber(value: 2)
        let back = try #require(try codec.decode(ck))
        #expect(back.fields["matchScore"] == .double(3))
        #expect(back.fields["ordinal"] == .int(2))
        #expect(back.fields["futureField"] == .string("x"))
        #expect(SyncSchema.recordVersion(back) == 2)
    }

    /// `captureSource` (V5) is an encrypted string in the speaker record; nil is absent and reads back as `.null`.
    /// An update from an older build, which does not know the field, rebuilds the record from its system fields and
    /// sets only the fields it knows: `captureSource` is neither sent nor cleared, so CloudKit keeps the server's value.
    @Test func captureSourceRoundTripsAndAnOlderBuildsUpdateNeverTouchesIt() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        #expect(CKRecordCodec.kinds(.speaker)["captureSource"] == .string)
        let id = SyncRecordID(type: .speaker, entityID: UUID())
        let fields: [String: SyncValue] = ["key": .string("S2"), "turnCount": .int(2), "captureSource": .string("system"),
                                           "sv": .int(1)]
        let saved = try codec.encode(SyncRecord(id: id, fields: fields))
        #expect(saved.encryptedValues.object(forKey: "captureSource") as? String == "system")
        #expect(saved["captureSource"] == nil)   // never a plain value
        let back = try #require(try codec.decode(try overTheWire(saved)))
        #expect(back.fields["captureSource"] == .string("system"))
        let none = try #require(try codec.decode(try overTheWire(try codec.encode(SyncRecord(id: id, fields: ["sv": .int(1)])))))
        #expect(none.fields["captureSource"] == .null)

        // An older build's update: the record from the server's system fields, with only its own fields set.
        var older = fields
        older.removeValue(forKey: "captureSource")
        older["turnCount"] = .int(3)
        let update = try codec.encode(SyncRecord(id: id, fields: older, systemFields: CKRecordCodec.systemFields(saved)))
        #expect(update.encryptedValues.object(forKey: "captureSource") == nil)
        #expect(!update.changedKeys().contains("captureSource"))
        #expect(update.changedKeys().contains("turnCount"))
    }

    /// Review 2026-11-26: a V5 device that fetched a speaker while it was on 0.3.3 holds nil for `captureSource`.
    /// Its next edit projects the whole record with `captureSource: .null`; that must not clear the server's value
    /// (setting nil on a record rebuilt from system fields puts the key in `changedKeys()`, which deletes it).
    @Test func aNullCaptureSourceIsNeverSentAsAClear() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .speaker, entityID: UUID())
        let saved = try codec.encode(SyncRecord(id: id, fields: ["key": .string("S2"), "captureSource": .string("system"),
                                                                 "sv": .int(1)]))
        let update = try codec.encode(SyncRecord(id: id, fields: ["key": .string("S2"), "label": .string("named"),
                                                                  "captureSource": .null, "nameSnapshot": .null,
                                                                  "sv": .int(1)],
                                                 systemFields: CKRecordCodec.systemFields(saved)))
        #expect(!update.changedKeys().contains("captureSource"))
        #expect(update.changedKeys().contains("label"))
        // Other nulls still clear (a speaker's name snapshot, for example).
        #expect(update.changedKeys().contains("nameSnapshot"))
        // A value is still sent.
        let set = try codec.encode(SyncRecord(id: id, fields: ["captureSource": .string("mixed")],
                                              systemFields: CKRecordCodec.systemFields(saved)))
        #expect(set.changedKeys().contains("captureSource"))
    }

    @Test func theSchemaSeedFillsCaptureSource() {
        let speaker = CloudSchemaSeeder.records().first { $0.id.type == .speaker }
        #expect(speaker?.fields["captureSource"] == .string("seed"))
    }

    // MARK: V6 tags

    /// `tagIDs` (V6) is an encrypted string list in the recording record and round-trips as sent.
    @Test func tagIDsRoundTrip() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        #expect(CKRecordCodec.kinds(.recording)["tagIDs"] == .strings)
        #expect(SyncSchema.addedFields(.recording) == ["tagIDs", "summary", "spaceID", "spaceSetByHand", "sections"])   // V11 the space, V13 the sections
        let id = SyncRecordID(type: .recording, entityID: UUID())
        let tags = [UUID(), UUID()].map(\.uuidString).sorted()
        let saved = try codec.encode(SyncRecord(id: id, fields: ["title": .string("Standup"), "tagIDs": .strings(tags),
                                                                 "sv": .int(1)]))
        #expect(saved.encryptedValues.object(forKey: "tagIDs") as? [String] == tags)
        #expect(saved["tagIDs"] == nil)   // never a plain value
        let back = try #require(try codec.decode(try overTheWire(saved)))
        #expect(back.fields["tagIDs"] == .strings(tags))
        #expect(SyncSchema.hashes(back)[SyncSchema.Group.tags] != nil)
    }

    /// A V6 device that never wrote a recording's tags (it fetched the recording before it upgraded) projects
    /// `tagIDs: .null`. Its edits must never clear the list another device set, so the null is not sent at all.
    @Test func aNullTagIDsIsNeverSentAsAClear() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .recording, entityID: UUID())
        let saved = try codec.encode(SyncRecord(id: id, fields: ["title": .string("A"), "tagIDs": .strings([UUID().uuidString]),
                                                                 "sv": .int(1)]))
        let update = try codec.encode(SyncRecord(id: id, fields: ["title": .string("B"), "tagIDs": .null, "folderID": .null,
                                                                  "sv": .int(1)],
                                                 systemFields: CKRecordCodec.systemFields(saved)))
        #expect(!update.changedKeys().contains("tagIDs"))
        #expect(update.changedKeys().contains("title"))
        #expect(update.changedKeys().contains("folderID"))   // other nulls still clear
    }

    /// Removing the last tag is a value of its own (`SyncSchema.noTagsMarker`), sent and kept like any list, so it
    /// reaches every device; an absent field (an older build's record) reads back as an empty list, which hashes as
    /// missing, so it is never mistaken for the clear.
    @Test func removingTheLastTagSendsTheMarkerAndAnAbsentListIsMissing() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .recording, entityID: UUID())
        let saved = try codec.encode(SyncRecord(id: id, fields: ["tagIDs": .strings([UUID().uuidString]), "sv": .int(1)]))
        let cleared = try codec.encode(SyncRecord(id: id, fields: ["tagIDs": .strings([SyncSchema.noTagsMarker]), "sv": .int(1)],
                                                  systemFields: CKRecordCodec.systemFields(saved)))
        #expect(cleared.changedKeys().contains("tagIDs"))
        #expect(cleared.encryptedValues.object(forKey: "tagIDs") as? [String] == [SyncSchema.noTagsMarker])
        let back = try #require(try codec.decode(try overTheWire(cleared)))
        #expect(back.fields["tagIDs"] == .strings([SyncSchema.noTagsMarker]))
        #expect(SyncSchema.hashes(back)[SyncSchema.Group.tags] != nil)
        let absent = try #require(try codec.decode(try overTheWire(try codec.encode(SyncRecord(id: id, fields: ["sv": .int(1)])))))
        #expect(absent.fields["tagIDs"] == .strings([]))
        #expect(SyncSchema.hashes(absent)[SyncSchema.Group.tags] == nil)
    }

    /// An update from 0.3.8 (before tags) rebuilds the record from its system fields and sets only the fields it knows,
    /// its folder move included: `tagIDs` is neither sent nor cleared, so CloudKit keeps the server's list.
    @Test func anOlderBuildsUpdateNeverTouchesTagIDs() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .recording, entityID: UUID())
        let tags = [UUID().uuidString]
        let fields: [String: SyncValue] = ["title": .string("A"), "folderID": .string(tags[0]), "tagIDs": .strings(tags),
                                           "sv": .int(1)]
        let saved = try codec.encode(SyncRecord(id: id, fields: fields))
        var older = fields
        older.removeValue(forKey: "tagIDs")
        older["folderID"] = .string(UUID().uuidString)
        let update = try codec.encode(SyncRecord(id: id, fields: older, systemFields: CKRecordCodec.systemFields(saved)))
        #expect(!update.changedKeys().contains("tagIDs"))
        #expect(update.changedKeys().contains("folderID"))
    }

    @Test func theSchemaSeedFillsTagIDs() {
        let recording = CloudSchemaSeeder.records().first { $0.id.type == .recording }
        #expect(recording?.fields["tagIDs"] == .strings(["seed"]))
    }

    // MARK: V11 tags on voices

    /// A voice's `tagIDs` (V11) is an encrypted string list, round-trips as sent, and is never sent while null, so a
    /// device that never wrote the voice's tags cannot clear the list another device set.
    @Test func aVoicesTagIDsRoundTripAndANullIsNeverSentAsAClear() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        #expect(CKRecordCodec.kinds(.profile)["tagIDs"] == .strings)
        #expect(SyncSchema.addedFields(.profile) == ["tagIDs", "contactKeys"])
        let id = SyncRecordID(type: .profile, entityID: UUID())
        let tags = [UUID(), UUID()].map(\.uuidString).sorted()
        let saved = try codec.encode(SyncRecord(id: id, fields: ["name": .string("Karan"), "tagIDs": .strings(tags),
                                                                 "sv": .int(1)]))
        #expect(saved.encryptedValues.object(forKey: "tagIDs") as? [String] == tags)
        #expect(saved["tagIDs"] == nil)   // never a plain value
        let back = try #require(try codec.decode(try overTheWire(saved)))
        #expect(back.fields["tagIDs"] == .strings(tags))
        #expect(SyncSchema.hashes(back)[SyncSchema.Group.tags] != nil)

        let update = try codec.encode(SyncRecord(id: id, fields: ["name": .string("Karan S"), "tagIDs": .null, "sv": .int(1)],
                                                 systemFields: CKRecordCodec.systemFields(saved)))
        #expect(!update.changedKeys().contains("tagIDs"))
        #expect(update.changedKeys().contains("name"))

        let cleared = try codec.encode(SyncRecord(id: id, fields: ["tagIDs": .strings([SyncSchema.noTagsMarker]), "sv": .int(1)],
                                                  systemFields: CKRecordCodec.systemFields(saved)))
        #expect(cleared.encryptedValues.object(forKey: "tagIDs") as? [String] == [SyncSchema.noTagsMarker])
    }

    /// An update from 0.7.0 (V10) rebuilds the voice from its system fields and sets only the fields it knows, so
    /// CloudKit keeps the server's `tagIDs`.
    @Test func anOlderBuildsUpdateNeverTouchesAVoicesTagIDs() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .profile, entityID: UUID())
        let fields: [String: SyncValue] = ["name": .string("Karan"), "tagIDs": .strings([UUID().uuidString]), "sv": .int(1)]
        let saved = try codec.encode(SyncRecord(id: id, fields: fields))
        var older = fields
        older.removeValue(forKey: "tagIDs")
        older["name"] = .string("Karan S")
        let update = try codec.encode(SyncRecord(id: id, fields: older, systemFields: CKRecordCodec.systemFields(saved)))
        #expect(!update.changedKeys().contains("tagIDs"))
        #expect(update.changedKeys().contains("name"))
    }

    @Test func theSchemaSeedFillsAVoicesTagIDs() {
        let profile = CloudSchemaSeeder.records().first { $0.id.type == .profile }
        #expect(profile?.fields["tagIDs"] == .strings(["seed"]))
    }

    // MARK: V8 summary

    /// `summary` (V8) is the summary's JSON as encrypted bytes in the recording record, never an asset, and round-trips
    /// byte for byte, so the receiving device stores exactly what was sent and hashes it alike.
    @Test func summaryRoundTripsAsEncryptedBytes() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        #expect(CKRecordCodec.kinds(.recording)["summary"] == .bytes)
        let id = SyncRecordID(type: .recording, entityID: UUID())
        let json = Data(#"{"overview":"They agreed.","status":"ready","title":"Plan","v":1}"#.utf8)
        let saved = try codec.encode(SyncRecord(id: id, fields: ["title": .string("Standup"), "summary": .bytes(json),
                                                                 "sv": .int(1)]))
        #expect(saved.encryptedValues.object(forKey: "summary") as? Data == json)
        #expect(saved["summary"] == nil)   // never a plain value or an asset
        let back = try #require(try codec.decode(try overTheWire(saved)))
        #expect(back.fields["summary"] == .bytes(json))
        #expect(SyncSchema.hashes(back)[SyncSchema.Group.summary] == SyncSchema.hashes(["summary": .bytes(json)], type: .recording)[SyncSchema.Group.summary])
        // A record without it reads back as null: missing, so no `summary` group.
        let absent = try #require(try codec.decode(try overTheWire(try codec.encode(SyncRecord(id: id, fields: ["sv": .int(1)])))))
        #expect(absent.fields["summary"] == .null)
        #expect(SyncSchema.hashes(absent)[SyncSchema.Group.summary] == nil)
    }

    /// A V8 device holds no summary (nil) for a record it fetched before it knew the field (0.4.3, or before the
    /// backfill). Its update never sends that null as a clear (`SyncSchema.addedFields`): setting nil on a record
    /// rebuilt from system fields would delete the server's summary. Other nulls still clear, and a value is still sent.
    /// (What 0.4.3 itself sends is outside this codec: it sets only the keys it knows, `SyncSummaryTests`.)
    @Test func aNullSummaryIsNeverSentAsAClear() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .recording, entityID: UUID())
        let saved = try codec.encode(SyncRecord(id: id, fields: ["title": .string("A"), "summary": .bytes(Data(#"{"v":1}"#.utf8)),
                                                                 "sv": .int(1)]))
        let update = try codec.encode(SyncRecord(id: id, fields: ["title": .string("B"), "summary": .null, "folderID": .null,
                                                                  "sv": .int(1)],
                                                 systemFields: CKRecordCodec.systemFields(saved)))
        #expect(!update.changedKeys().contains("summary"))
        #expect(update.changedKeys().contains("title"))
        #expect(update.changedKeys().contains("folderID"))   // other nulls still clear
        let remade = try codec.encode(SyncRecord(id: id, fields: ["summary": .bytes(Data(#"{"v":2}"#.utf8))],
                                                 systemFields: CKRecordCodec.systemFields(saved)))
        #expect(remade.changedKeys().contains("summary"))
    }

    @Test func theSchemaSeedFillsSummary() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let recording = try #require(CloudSchemaSeeder.records().first { $0.id.type == .recording })
        #expect(recording.fields["summary"]?.bytesValue?.isEmpty == false)
        #expect(try codec.encode(recording).encryptedValues.allKeys().contains("summary"))
    }

    /// A device record (V8) round-trips exactly, its dates as Int64 milliseconds, so a fetched row projects back to the
    /// hash its device sent and nothing echoes. A summary model it no longer has goes out as a clear: it is no added
    /// field, the device's own value is the whole truth.
    @Test func aDeviceRoundTrips() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .device, entityID: try #require(DeviceRecordID.id(installID: "mac")))
        let fields: [String: SyncValue] = ["kind": .string("mac"), "appVersion": .string("0.5.0"), "summarizer": .string("ready"),
                                           "summaryModel": .string("apple.core3"), "activeAt": .dateMillis(1_763_503_607_999),
                                           "createdAt": .dateMillis(1_763_500_007_001), "sv": .int(1)]
        let saved = try codec.encode(SyncRecord(id: id, fields: fields))
        #expect(saved.encryptedValues.object(forKey: "activeAt") as? NSNumber == NSNumber(value: Int64(1_763_503_607_999)))
        #expect(saved["kind"] == nil && saved["sv"] as? NSNumber == 1)
        let back = try #require(try codec.decode(try overTheWire(saved)))
        // V10's `models` and `choices`, which this record lacks, decode as null; they hash as missing.
        let decoded = fields.merging(["models": .null, "choices": .null]) { $1 }
        #expect(back.fields == decoded)
        #expect(SyncSchema.hashes(back) == SyncSchema.hashes(fields, type: .device))
        var cleared = fields
        cleared["summaryModel"] = .null
        let update = try codec.encode(SyncRecord(id: id, fields: cleared, systemFields: CKRecordCodec.systemFields(saved)))
        #expect(update.changedKeys().contains("summaryModel"))
        #expect(try #require(try codec.decode(try overTheWire(update))).fields == cleared.merging(["models": .null, "choices": .null]) { $1 })
    }

    /// Seeding Development defines the `Device` type with every field and the recording's `summary` (the V8 delta),
    /// and V10's `models` and `choices` on `Device`, both encrypted bytes (`model-providers.md` §2.3).
    @Test func theSchemaSeedFillsEveryDeviceAndSummaryField() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let device = try #require(CloudSchemaSeeder.records().first { $0.id.type == .device })
        let ck = try codec.encode(device)
        #expect(ck.recordType == "Device")
        #expect(Set(ck.encryptedValues.allKeys()) == ["kind", "appVersion", "summarizer", "summaryModel", "activeAt", "createdAt",
                                                      "models", "choices"])
        // V10: both new fields are seeded with bytes, so Development defines them as encrypted Bytes.
        #expect(device.fields["models"]?.bytesValue?.isEmpty == false && device.fields["choices"]?.bytesValue?.isEmpty == false)
        #expect(ck.encryptedValues.object(forKey: "models") is NSData && ck.encryptedValues.object(forKey: "choices") is NSData)
        #expect(ck["models"] == nil && ck["choices"] == nil)
        #expect(Set(ck.allKeys()).subtracting(ck.encryptedValues.allKeys()) == [SyncSchema.versionField])
        let recording = try #require(CloudSchemaSeeder.records().first { $0.id.type == .recording })
        #expect(try codec.encode(recording).encryptedValues.allKeys().contains("summary"))
        #expect(Set(CloudSchemaSeeder.records().map(\.id.type)) == Set(SyncRecordType.allCases))
    }

    /// V10: a device's `models` and `choices` are encrypted bytes and round-trip exactly, so a fetched row projects back
    /// to the hash its device sent. A record without them (a V9 build's) decodes them as null.
    @Test func aDevicesModelsAndChoicesRoundTripEncrypted() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        #expect(CKRecordCodec.kinds(.device)["models"] == .bytes && CKRecordCodec.kinds(.device)["choices"] == .bytes)
        #expect(SyncSchema.addedFields(.device) == ["models", "choices"])
        let id = SyncRecordID(type: .device, entityID: try #require(DeviceRecordID.id(installID: "mac")))
        let models = Data(#"{"auto":true,"away":false,"rows":[{"f":1,"k":"apple","s":"r"}],"v":1}"#.utf8)
        let choices = Data(#"{"list":{"by":"00000000-0000-4000-8000-000000000001","rev":1,"rows":[],"waitMin":0},"marks":{},"v":1}"#.utf8)
        let fields: [String: SyncValue] = ["kind": .string("mac"), "appVersion": .string("0.6.0"), "summarizer": .string("ready"),
                                           "summaryModel": .string("apple.core3"), "activeAt": .dateMillis(1_763_503_607_999),
                                           "createdAt": .dateMillis(1_763_500_007_001), "models": .bytes(models),
                                           "choices": .bytes(choices), "sv": .int(1)]
        let saved = try codec.encode(SyncRecord(id: id, fields: fields))
        #expect(saved.encryptedValues.object(forKey: "models") as? Data == models)
        #expect(saved.encryptedValues.object(forKey: "choices") as? Data == choices)
        #expect(saved["models"] == nil && saved["choices"] == nil)   // never plain values
        let back = try #require(try codec.decode(try overTheWire(saved)))
        #expect(back.fields == fields)
        #expect(SyncSchema.hashes(back) == SyncSchema.hashes(fields, type: .device))

        var v9 = fields
        v9.removeValue(forKey: "models")
        v9.removeValue(forKey: "choices")
        let older = try #require(try codec.decode(try overTheWire(try codec.encode(SyncRecord(id: id, fields: v9)))))
        #expect(older.fields["models"] == .null && older.fields["choices"] == .null)
        #expect(SyncSchema.hashes(older) == SyncSchema.hashes(v9, type: .device))
    }

    /// V10: a nil `models` or `choices` is never sent as a clear. This device's own row leaves `choices` out while its
    /// copy belongs to another account (D29), and a row upgraded from V9 holds nil for both; either update, rebuilt from
    /// the system fields, must keep the server's values. An older (V9) build's update never touches them either.
    @Test func aNullModelsOrChoicesIsNeverSentAsAClear() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .device, entityID: try #require(DeviceRecordID.id(installID: "mac")))
        let saved = try codec.encode(SyncRecord(id: id, fields: ["kind": .string("mac"), "models": .bytes(Data("m".utf8)),
                                                                 "choices": .bytes(Data("c".utf8)), "sv": .int(1)]))
        let update = try codec.encode(SyncRecord(id: id, fields: ["kind": .string("mac"), "appVersion": .string("0.6.1"),
                                                                  "models": .null, "choices": .null, "summaryModel": .null,
                                                                  "sv": .int(1)],
                                                 systemFields: CKRecordCodec.systemFields(saved)))
        #expect(!update.changedKeys().contains("models") && !update.changedKeys().contains("choices"))
        #expect(update.changedKeys().contains("appVersion"))
        // Other nulls still clear (a summary model the device no longer has).
        #expect(update.changedKeys().contains("summaryModel"))

        // An older build's update: only its own fields set.
        let v9 = try codec.encode(SyncRecord(id: id, fields: ["kind": .string("mac"), "appVersion": .string("0.5.9"),
                                                              "summarizer": .string("ready"), "sv": .int(1)],
                                             systemFields: CKRecordCodec.systemFields(saved)))
        #expect(!v9.changedKeys().contains("models") && !v9.changedKeys().contains("choices"))

        // A value is still sent.
        let set = try codec.encode(SyncRecord(id: id, fields: ["choices": .bytes(Data("c2".utf8))],
                                              systemFields: CKRecordCodec.systemFields(saved)))
        #expect(set.changedKeys().contains("choices"))
    }

    /// The three sharing types (V9) in the `Library` zone: every field encrypted, `sv` plain, the record names
    /// `shp.`, `shr.` and `rsm.`, and each round-trips exactly (dates as Int64 milliseconds, plain ids as strings, the
    /// summary as bytes), so a fetched row projects back to the hash its device sent.
    @Test func theSharingTypesRoundTripEncrypted() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let (_, records) = try library()
        let expected: [SyncRecordType: (type: String, prefix: String, keys: Set<String>)] = [
            .sharePerson: ("SharePerson", "shp.", ["label", "senderName", "createdAt"]),
            .shareRule: ("ShareRule", "shr.", ["personID", "targetKind", "targetID", "tagNameKey", "level", "createdAt"]),
            .receivedSummary: ("ReceivedSummary", "rsm.", ["ownerKey", "recordingID", "summary", "madeAt"]),
        ]
        var seen: [SyncRecordType: Int] = [:]
        for record in records {
            guard let want = expected[record.id.type] else { continue }
            seen[record.id.type, default: 0] += 1
            let ck = try codec.encode(record)
            #expect(ck.recordType == want.type && ck.recordID.recordName.hasPrefix(want.prefix))
            #expect(ck.recordID.zoneID.zoneName == "Library")
            let encrypted = Set(ck.encryptedValues.allKeys())
            // A rule on a recording has no name key: absent, every other field encrypted.
            let keys = record.fields["tagNameKey"] == .null ? want.keys.subtracting(["tagNameKey"]) : want.keys
            #expect(encrypted == keys, "\(record.id.type)")
            #expect(Set(ck.allKeys()).subtracting(encrypted) == [SyncSchema.versionField])
            let back = try #require(try codec.decode(try overTheWire(ck)))
            #expect(back.fields == record.fields, "\(record.id.recordName)")
            #expect(SyncSchema.hashes(back) == SyncSchema.hashes(record))
        }
        #expect(seen == [.sharePerson: 1, .shareRule: 2, .receivedSummary: 1])
    }

    /// Seeding Development defines the three sharing types of the `Library` zone with every field (the V9 delta's
    /// `Library` part; the share-zone types are seeded separately).
    @Test func theSchemaSeedFillsEverySharingField() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        for type in [SyncRecordType.sharePerson, .shareRule, .receivedSummary] {
            let seed = try #require(CloudSchemaSeeder.records().first { $0.id.type == type })
            let ck = try codec.encode(seed)
            #expect(ck.recordType == type.rawValue)
            #expect(Set(ck.encryptedValues.allKeys()) == Set(CKRecordCodec.kinds(type).keys).subtracting([SyncSchema.versionField]))
            #expect(Set(ck.allKeys()).subtracting(ck.encryptedValues.allKeys()) == [SyncSchema.versionField])
        }
    }

    /// Seeding Development defines the `DictationWord` type with every field (an empty list would leave its field out).
    @Test func theSchemaSeedFillsEveryDictationWordField() throws {
        let word = try #require(CloudSchemaSeeder.records().first { $0.id.type == .dictationWord })
        let ck = try codec.encode(word)
        #expect(Set(ck.encryptedValues.allKeys()) == Set(CKRecordCodec.kinds(.dictationWord).keys).subtracting([SyncSchema.versionField]))
    }

    @Test func recordsOutsideTheZoneOrWithForeignNamesAreIgnored() throws {
        let otherZone = CKRecordZone.ID(zoneName: "Other", ownerName: CKCurrentUserDefaultName)
        let id = SyncRecordID(type: .folder, entityID: UUID())
        #expect(try codec.decode(CKRecord(recordType: "Folder", recordID: CKRecord.ID(recordName: id.recordName, zoneID: otherZone))) == nil)
        #expect(try codec.decode(CKRecord(recordType: "Folder", recordID: CKRecord.ID(recordName: "nonsense", zoneID: codec.zoneID))) == nil)
        #expect(try codec.decode(CKRecord(recordType: "Recording", recordID: codec.recordID(id))) == nil)   // type mismatch
        // An audio blob's name (it lives in the default zone) is never a Library record, even inside the zone.
        let blob = CKRecord.ID(recordName: "af.\(UUID().uuidString)", zoneID: codec.zoneID)
        #expect(try codec.decode(CKRecord(recordType: "AudioFile", recordID: blob)) == nil)
    }

    @Test func sendFailuresMapToTheCoordinatorsCases() {
        let id = SyncRecordID(type: .folder, entityID: UUID())
        #expect(CloudKitTransport.failure(id, CKError(.unknownItem)) == .unknownItem(id))
        #expect(CloudKitTransport.failure(id, CKError(.zoneNotFound)) == .zoneNotFound(id))
        #expect(CloudKitTransport.failure(id, CKError(.userDeletedZone)) == .zoneNotFound(id))
        #expect(CloudKitTransport.failure(id, CKError(.quotaExceeded)) == .quotaExceeded(id))
        for code in [CKError.Code.networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable, .requestRateLimited] {
            #expect(CloudKitTransport.failure(id, CKError(code)) == .retryable(id))
        }
        if case .permanent(let failed, _) = CloudKitTransport.failure(id, CKError(.invalidArguments)) {
            #expect(failed == id)
        } else {
            Issue.record("invalidArguments should be permanent")
        }
    }

    static func kind(of value: SyncValue) -> CKRecordCodec.Kind? {
        switch value {
        case .null: nil
        case .string: .string
        case .int: .int
        case .double: .double
        case .dateMillis: .dateMillis
        case .bytes: .bytes
        case .strings: .strings
        case .doubles: .doubles
        case .asset: .asset
        }
    }
}

/// The app must launch and work with no iCloud: the test process has no container entitlement, which is how a Mac
/// build signed to run locally (or a device with no account) looks to the transport.
@Suite("CloudKit: transport without iCloud")
@MainActor
struct CloudKitTransportNoAccountTests {
    @Test func withoutAnEntitlementTheAccountReadsAsSignedOut() async throws {
        let transport = CloudKitTransport()
        #expect(await transport.accountHash() == nil)
        await transport.start(state: nil, provider: { _ in nil })
        await transport.ensureZone()
        await transport.enqueue(saves: [SyncRecordID(type: .folder, entityID: UUID())], deletes: [])
        await #expect(throws: SyncTransportError.noAccount) { try await transport.fetchChanges() }
        await #expect(throws: SyncTransportError.noAccount) { try await transport.sendChanges() }
        await #expect(throws: SyncTransportError.noAccount) { try await transport.deleteZone() }
        await #expect(throws: SyncTransportError.noAccount) { try await transport.refetchAll(.dictationWord) }
        let ids = [SyncRecordID(type: .recording, entityID: UUID())]
        await #expect(throws: SyncTransportError.noAccount) { try await transport.fetchFields(ids, keys: ["summary"]) }
        await transport.stop()
        await #expect(throws: SyncTransportError.notStarted) { try await transport.fetchChanges() }
        await #expect(throws: SyncTransportError.notStarted) { try await transport.refetchAll(.dictationWord) }
        await #expect(throws: SyncTransportError.notStarted) { try await transport.fetchFields(ids, keys: ["summary"]) }
    }

    @Test func turningSyncOnWithoutAnAccountPausesAndKeepsTheLibrary() async throws {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let paths = AppPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent("ck-noaccount-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.prepare()
        try Seeds.apply(.library, context: container.mainContext, paths: paths, clock: .frozen(Seeds.Dates.d))
        let store = LibraryStore(context: container.mainContext, paths: paths, deviceIdentity: FixedDeviceIdentity("t"),
                                 clock: .frozen(Seeds.Dates.d), localChannel: CaptureChannel.mac)
        let settings = AppSettings(defaults: try #require(UserDefaults(suiteName: "ck-noaccount-\(UUID().uuidString)")))
        let sync = SyncCoordinator(store: store, transport: CloudKitTransport(), settings: settings, clock: .frozen(Seeds.Dates.d))
        await sync.start()                       // off: nothing happens
        #expect(sync.status == .off)
        await sync.enable()
        #expect(sync.status == .paused(.noAccount))
        await sync.syncNow()                     // retrying stays paused, never crashes
        #expect(sync.status == .paused(.noAccount))
        try await sync.disable(removeCloudCopy: false)
        #expect(sync.status == .off)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Recording>()) == Seeds.expectedCounts(.library).recordings)
    }
}
