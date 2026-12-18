import CloudKit
import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeCloudKit
@testable import TranscribeFakes
@testable import TranscribeKit

/// The fields the redesign adds to schema V11 (`schema-v11.md`) through the CloudKit codec: each is encrypted, round-
/// trips exactly, is never sent while null (so a device that never wrote it cannot clear another device's value), is
/// kept on the server when an older build saves the record again, and is filled by the schema seeder. A voice's
/// `contactIdentifier` is local only and never reaches a record.
@Suite("CloudKit: record codec, V11 fields")
@MainActor
struct CKRecordCodecV11Tests {
    let outgoing = FileManager.default.temporaryDirectory.appendingPathComponent("ckcodec-v11-\(UUID().uuidString)", isDirectory: true)
    var codec: CKRecordCodec { CKRecordCodec(outgoingDirectory: outgoing) }

    func overTheWire(_ record: CKRecord) throws -> CKRecord {
        let data = try NSKeyedArchiver.archivedData(withRootObject: record, requiringSecureCoding: true)
        return try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: CKRecord.self, from: data))
    }

    /// One case per new synced field: its type, its kind, a value, the group it hashes in, and a field of the same
    /// record an older build also writes.
    struct Field {
        let type: SyncRecordType
        let name: String
        let kind: CKRecordCodec.Kind
        let value: SyncValue
        let group: String
        let other: (String, SyncValue)
    }

    static let fields: [Field] = {
        typealias G = SyncSchema.Group
        let rules = SpaceRules(filingDeviceIDs: ["B", "A"], claudeCanRead: false).encoded()
        return [
            Field(type: .folder, name: "kind", kind: .string, value: .string(TagKind.space.rawValue), group: G.kind,
                  other: ("name", .string("Work"))),
            Field(type: .folder, name: "spaceOrder", kind: .int, value: .int(Int64(2)), group: G.spaceOrder,
                  other: ("name", .string("Work"))),
            Field(type: .folder, name: "spaceRules", kind: .bytes, value: .bytes(rules), group: G.spaceRules,
                  other: ("name", .string("Work"))),
            Field(type: .recording, name: "spaceID", kind: .string, value: .string(UUID().uuidString), group: G.space,
                  other: ("title", .string("Standup"))),
            Field(type: .recording, name: "spaceSetByHand", kind: .int, value: .int(Int64(1)), group: G.space,
                  other: ("title", .string("Standup"))),
            Field(type: .speaker, name: "discardedAt", kind: .dateMillis, value: .dateMillis(1_763_500_000_123),
                  group: G.discard, other: ("label", .string("unnamed"))),
            Field(type: .sharePerson, name: "voiceProfileID", kind: .string, value: .string(UUID().uuidString),
                  group: G.voice, other: ("label", .string("Sam"))),
        ]
    }()

    @Test func theV11FieldsAreAddedFieldsWithTheirKinds() {
        for f in Self.fields {
            #expect(CKRecordCodec.kinds(f.type)[f.name] == f.kind, "\(f.type).\(f.name)")
            #expect(SyncSchema.addedFields(f.type).contains(f.name), "\(f.type).\(f.name)")
            #expect(SyncSchema.groups(f.type)[f.group]?.contains(f.name) == true, "\(f.type).\(f.name)")
        }
        #expect(SyncSchema.addedFields(.folder) == ["kind", "spaceOrder", "spaceRules", "description"])   // V13: description
        #expect(SyncSchema.addedFields(.speaker) == ["captureSource", "discardedAt"])
        #expect(SyncSchema.addedFields(.sharePerson) == ["voiceProfileID"])
        #expect(SyncSchema.groups(.recording)[SyncSchema.Group.space] == ["spaceID", "spaceSetByHand"])
    }

    @Test func eachV11FieldRoundTripsEncryptedAndANullIsNeverSentAsAClear() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        for f in Self.fields {
            let id = SyncRecordID(type: f.type, entityID: UUID())
            let saved = try codec.encode(SyncRecord(id: id, fields: [f.other.0: f.other.1, f.name: f.value, "sv": .int(1)]))
            #expect(saved.encryptedValues.object(forKey: f.name) != nil, "\(f.type).\(f.name)")
            #expect(saved[f.name] == nil, "\(f.type).\(f.name) is a plain value")
            let back = try #require(try codec.decode(try overTheWire(saved)))
            #expect(back.fields[f.name] == f.value, "\(f.type).\(f.name)")
            #expect(SyncSchema.hashes(back)[f.group] != nil, "\(f.type).\(f.name)")

            // A device that holds nil sends nothing for it: the server keeps its value.
            let update = try codec.encode(SyncRecord(id: id, fields: [f.other.0: f.other.1, f.name: .null, "sv": .int(1)],
                                                     systemFields: CKRecordCodec.systemFields(saved)))
            #expect(!update.changedKeys().contains(f.name), "\(f.type).\(f.name)")
        }
    }

    /// An update from a build before V11 rebuilds the record from its system fields and sets only the fields it knows,
    /// so CloudKit keeps every V11 field.
    @Test func anOlderBuildsUpdateNeverTouchesTheV11Fields() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        for f in Self.fields {
            let id = SyncRecordID(type: f.type, entityID: UUID())
            let saved = try codec.encode(SyncRecord(id: id, fields: [f.other.0: f.other.1, f.name: f.value, "sv": .int(1)]))
            let older: [String: SyncValue] = [f.other.0: .string("Changed"), "sv": .int(1)]
            let update = try codec.encode(SyncRecord(id: id, fields: older, systemFields: CKRecordCodec.systemFields(saved)))
            #expect(!update.changedKeys().contains(f.name), "\(f.type).\(f.name)")
            #expect(update.changedKeys().contains(f.other.0), "\(f.type).\(f.name)")
        }
    }

    /// A recording taken out of its space sends the cleared id, a value, and the flag.
    @Test func aRecordingTakenOutOfItsSpaceSendsTheClearedID() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let id = SyncRecordID(type: .recording, entityID: UUID())
        let saved = try codec.encode(SyncRecord(id: id, fields: ["spaceID": .string(UUID().uuidString),
                                                                 "spaceSetByHand": .int(0), "sv": .int(1)]))
        let cleared = try codec.encode(SyncRecord(id: id, fields: ["spaceID": .string(SyncSchema.clearedID.uuidString),
                                                                   "spaceSetByHand": .int(1), "sv": .int(1)],
                                                  systemFields: CKRecordCodec.systemFields(saved)))
        #expect(cleared.encryptedValues.object(forKey: "spaceID") as? String == SyncSchema.clearedID.uuidString)
        #expect(cleared.changedKeys().contains("spaceID") && cleared.changedKeys().contains("spaceSetByHand"))
    }

    @Test func theSchemaSeedFillsTheV11Fields() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let seeds = CloudSchemaSeeder.records()
        for f in Self.fields {
            let seed = try #require(seeds.first { $0.id.type == f.type })
            #expect(seed.fields[f.name] != nil && seed.fields[f.name] != .null, "\(f.type).\(f.name)")
            let ck = try codec.encode(seed)
            #expect(ck.encryptedValues.object(forKey: f.name) != nil, "\(f.type).\(f.name)")
        }
        // Tom's V11 field too, and V12's contact fingerprints (`contact-sync.md`).
        let profile = try #require(seeds.first { $0.id.type == .profile })
        #expect(try codec.encode(profile).encryptedValues.object(forKey: "tagIDs") != nil)
        #expect(try codec.encode(profile).encryptedValues.object(forKey: "contactKeys") != nil)
        #expect(CKRecordCodec.kinds(.profile)["contactKeys"] == .strings)
    }

    /// `VoiceProfile.contactIdentifier` is local only: never projected, never a codec kind, never in an outgoing record,
    /// and setting it changes no hash (so it never queues a sync).
    @Test func aVoicesContactIdentifierIsNeverInAnOutgoingRecord() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        #expect(CKRecordCodec.kinds(.profile)["contactIdentifier"] == nil)
        #expect(!SyncSchema.groups(.profile).values.contains { $0.contains("contactIdentifier") })
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let context = container.mainContext
        let p = VoiceProfile(name: "Karan", colourSlot: 1, embeddingModelKey: "k", now: Date(timeIntervalSince1970: 1_763_500_000))
        context.insert(p)
        try context.save()
        let before = RecordProjector.hashes(.profile(p))
        p.contactIdentifier = "410FE041-5C4E-48DA-B4DE-04C15EA3DBAC:ABPerson"
        try context.save()
        let record = RecordProjector.record(.profile(p))
        #expect(record.fields["contactIdentifier"] == nil)
        #expect(!record.fields.values.contains(.string("410FE041-5C4E-48DA-B4DE-04C15EA3DBAC:ABPerson")))
        #expect(RecordProjector.hashes(.profile(p)) == before)
        let ck = try codec.encode(record)
        #expect(!ck.allKeys().contains("contactIdentifier"))
        #expect(!ck.encryptedValues.allKeys().contains("contactIdentifier"))
    }

    /// V12 (`contact-sync.md`): a voice's contact fingerprints. Never written (nil) they leave the hash map a V11 build
    /// agreed and are never sent; written, they are an encrypted string list in a group of their own; an unlink is the
    /// marker, so it reaches the other devices.
    @Test func aVoicesContactKeysAreAnAddedEncryptedList() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        #expect(SyncSchema.groups(.profile)[SyncSchema.Group.contact] == ["contactKeys"])
        #expect(SyncSchema.addedFields(.profile).contains("contactKeys"))
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let context = container.mainContext
        let p = VoiceProfile(name: "Karan", colourSlot: 1, embeddingModelKey: "k", now: Date(timeIntervalSince1970: 1_763_500_000))
        context.insert(p)
        try context.save()
        let before = RecordProjector.hashes(.profile(p))
        #expect(before[SyncSchema.Group.contact] == nil)
        #expect(try codec.encode(RecordProjector.record(.profile(p))).encryptedValues.object(forKey: "contactKeys") == nil)

        let keys = ContactKeys.make(ContactCard(identifier: "x", phones: [ContactAddress(label: "", value: "0412 555 018")]))
        p.contactKeys = keys
        let linked = RecordProjector.hashes(.profile(p))
        #expect(linked[SyncSchema.Group.contact] != nil)
        #expect(linked.filter { $0.key != SyncSchema.Group.contact } == before)
        let ck = try codec.encode(RecordProjector.record(.profile(p)))
        #expect(ck.encryptedValues.object(forKey: "contactKeys") as? [String] == keys)
        #expect(try codec.decode(try overTheWire(ck))?.fields["contactKeys"] == .strings(keys))

        p.contactKeys = []
        let unlinked = try codec.encode(RecordProjector.record(.profile(p)))
        #expect(unlinked.encryptedValues.object(forKey: "contactKeys") as? [String] == [SyncSchema.noTagsMarker])
    }
}
