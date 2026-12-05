import CloudKit
import Foundation
import Testing
@testable import TranscribeCloudKit
@testable import TranscribeKit

/// The share-zone codec (`sharing.md` "Records in a share zone" and the schema table): every type carries `sv`, `pv`,
/// `contentHash` and `writer`; every field is encrypted except `sv` and the assets; every key is set, so a
/// `.changedKeys` save clears what the level leaves out; and the fetch key sets never ask for audio outside a download.
@Suite("CloudKit: share codec")
struct CKShareCodecTests {
    let outgoing = FileManager.default.temporaryDirectory.appendingPathComponent("share-codec-\(UUID().uuidString)", isDirectory: true)
    var codec: CKShareCodec { CKShareCodec(outgoingDirectory: outgoing) }
    let zoneID = CKShareCodec.ownedZoneID(ShareZoneName.zoneName(personID: UUID(uuidString: "A0000000-0000-4000-8000-00000000000A")!))
    static let recording = UUID(uuidString: "B0000000-0000-4000-8000-00000000000B")!
    /// A new staging folder in the test zone, as each write of the transport makes one.
    func newBatch() -> CKShareCodec.OutgoingBatch { CKShareCodec.OutgoingBatch(zoneName: zoneID.zoneName) }

    /// The schema the lead entered in Development by hand on 2026-12-04, plus `SharedAudio.url` (an encrypted string,
    /// the link of a record-level audio share; added 2026-12-05, not yet in either environment). A change here is a
    /// change the console needs.
    static let consoleSchema: [ShareRecordType: [String: CKShareCodec.Kind]] = [
        .info: ["senderName": .string, "contentHash": .string, "writer": .string, "pv": .int, "sv": .int],
        .recording: ["level": .string, "title": .string, "language": .string, "speakers": .string, "contentHash": .string,
                     "writer": .string, "summary": .bytes, "createdAt": .int, "pv": .int, "duration": .double,
                     "transcript": .asset, "sv": .int],
        .audio: ["audio": .asset, "bytes": .int, "pv": .int, "sha256": .string, "format": .string, "contentHash": .string,
                 "writer": .string, "duration": .double, "sv": .int, "url": .string],
    ]

    @Test(arguments: ShareRecordType.allCases)
    func theKindsAreTheConsoleSchema(type: ShareRecordType) {
        #expect(CKShareCodec.kinds(type) == Self.consoleSchema[type])
        // And the projector writes exactly those keys.
        #expect(Set(CKShareCodec.kinds(type).keys) == Set(type.allKeys))
    }

    @Test(arguments: ShareRecordType.allCases)
    func everyTypeCarriesSvPvContentHashAndWriter(type: ShareRecordType) {
        let keys = Set(CKShareCodec.kinds(type).keys)
        #expect(keys.isSuperset(of: ["sv", "pv", "contentHash", "writer"]))
    }

    func audioFile() throws -> URL {
        try FileManager.default.createDirectory(at: outgoing, withIntermediateDirectories: true)
        let url = outgoing.appendingPathComponent("a.m4a")
        try Data([1, 2, 3, 4]).write(to: url)
        return url
    }

    @Test(arguments: ShareRecordType.allCases)
    func theLayoutEncryptsEveryFieldButSvAndAssets(type: ShareRecordType) throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let record = try #require(CloudSchemaSeeder.shareRecords(audioFile: try audioFile()).first { $0.type == type })
        let ck = try codec.encode(record, zoneID: zoneID, batch: newBatch())
        #expect(ck.recordType == type.rawValue)
        #expect(ck.recordID.zoneID == zoneID)
        #expect(ck.recordID.recordName == record.name.name)
        let kinds = CKShareCodec.kinds(type)
        let plain = Set(kinds.filter { $0.value == .asset }.keys).union(["sv"])
        #expect(Set(ck.encryptedValues.allKeys()) == Set(kinds.keys).subtracting(plain))
        #expect(Set(ck.allKeys()).subtracting(ck.encryptedValues.allKeys()) == plain)
        #expect((ck["sv"] as? NSNumber)?.int64Value == 1)
        // Every key is a changed key: a `.changedKeys` save sends all of them.
        #expect(Set(ck.changedKeys()) == Set(kinds.keys))
        #expect((ck.encryptedValues["pv"] as? NSNumber)?.int64Value == 1)
        #expect(ck.encryptedValues["writer"] as? String == "seed")
        #expect(ck.encryptedValues["contentHash"] as? String == record.contentHash)
    }

    @Test func aSummaryLevelCopySendsNullsForTheTranscriptAndSpeakers() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let record = ShareCopyRecord.make(.recording(Self.recording), content: [
            ShareKey.level: .string("summary"), ShareKey.createdAt: .int(1_700_000_000_000), ShareKey.duration: .double(3),
        ], writer: "w")
        let ck = try codec.encode(record, zoneID: zoneID, batch: newBatch())
        // Set to nil, and still changed: the save clears them on the server.
        #expect(Set(ck.changedKeys()) == Set(CKShareCodec.kinds(.recording).keys))
        #expect(ck["transcript"] == nil)
        #expect(ck.encryptedValues["speakers"] == nil)
        #expect(ck.encryptedValues["title"] == nil)
        #expect(ck.encryptedValues["level"] as? String == "summary")
        #expect(!FileManager.default.fileExists(atPath: outgoing.path))   // no asset written for a null
    }

    @Test func aCopyRoundTripsWithItsTranscriptDecompressed() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let transcript = Data(String(repeating: "Hello there. ", count: 200).utf8)
        let record = ShareCopyRecord.make(.recording(Self.recording), content: [
            ShareKey.level: .string("transcript"), ShareKey.title: .string("Budget"), ShareKey.createdAt: .int(1_700_000_000_123),
            ShareKey.duration: .double(61.25), ShareKey.language: .string("en"), ShareKey.speakers: .string("[]"),
            ShareKey.summary: .bytes(Data("{\"a\":1}".utf8)), ShareKey.transcript: .asset(transcript),
        ], writer: "w-1")
        let batch = newBatch()
        let ck = try codec.encode(record, zoneID: zoneID, batch: batch)
        let asset = try #require(ck["transcript"] as? CKAsset)
        let file = try #require(asset.fileURL)
        #expect(file.path.hasPrefix(outgoing.appendingPathComponent(zoneID.zoneName).path))   // one folder per zone
        #expect(try Data(contentsOf: file).count < transcript.count)   // LZFSE
        let decoded = try codec.decode(ck, keys: ShareFetchKeys.recipient)
        #expect(decoded.recordName == record.name.name)
        #expect(decoded.name == record.name)
        #expect(decoded.fields == record.fields)
        // The owner's diff reads only its keys.
        let meta = try codec.decode(ck, keys: ShareFetchKeys.owner)
        #expect(Set(meta.fields.keys) == Set(ShareFetchKeys.owner))
        #expect(meta.contentHash == record.contentHash && meta.writer == "w-1" && meta.pv == 1 && meta.sv == 1)
        codec.removeOutgoing(batch)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func eachRequestStagesItsOwnFilesAndRemovesOnlyThose() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let record = ShareCopyRecord.make(.recording(Self.recording), content: [
            ShareKey.level: .string("transcript"), ShareKey.transcript: .asset(Data("words".utf8)),
        ], writer: "w")
        // Two writes to one zone in flight at once (the transport is an actor that suspends while CloudKit works).
        // Every batch is a new folder: there is no default or shared batch a caller could fall back to.
        let one = newBatch(), two = newBatch()
        #expect(one != two && codec.outgoingFolder(one) != codec.outgoingFolder(two))
        let first = try #require(try codec.encode(record, zoneID: zoneID, batch: one)["transcript"] as? CKAsset)
        let second = try #require(try codec.encode(record, zoneID: zoneID, batch: two)["transcript"] as? CKAsset)
        let a = try #require(first.fileURL), b = try #require(second.fileURL)
        #expect(a != b)
        #expect(a.deletingLastPathComponent().path == codec.outgoingFolder(one).path)
        #expect(b.deletingLastPathComponent().path == codec.outgoingFolder(two).path)
        codec.removeOutgoing(one)
        #expect(!FileManager.default.fileExists(atPath: a.path))
        #expect(FileManager.default.fileExists(atPath: b.path))   // the other request's file is still there to upload
    }

    @Test func aNewerFormatNeverFailsTheFetch() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        try FileManager.default.createDirectory(at: outgoing, withIntermediateDirectories: true)
        let garbage = outgoing.appendingPathComponent("newer.bin")
        try Data("not lzfse at all".utf8).write(to: garbage)
        let id = CKRecord.ID(recordName: "xr.\(Self.recording.uuidString)", zoneID: zoneID)
        // A later build's `xr.` (sv 2) with a transcript this build cannot read: decoded, without the transcript.
        let newer = CKRecord(recordType: "SharedRecording", recordID: id)
        newer["sv"] = NSNumber(value: 2)
        newer["transcript"] = CKAsset(fileURL: garbage)
        newer.encryptedValues["level"] = "transcript" as NSString
        newer.encryptedValues["contentHash"] = "h2" as NSString
        let decoded = try codec.decode(newer, keys: ShareFetchKeys.recipient)
        #expect(decoded.sv == 2)
        #expect(decoded.fields["transcript"] == nil)   // left out, not cleared
        #expect(decoded.fields["level"] == .string("transcript") && decoded.contentHash == "h2")
        // The same bytes on a record of this build's format still fail: a partial page never looks complete.
        let known = CKRecord(recordType: "SharedRecording", recordID: id)
        known["sv"] = NSNumber(value: 1)
        known["transcript"] = CKAsset(fileURL: garbage)
        #expect(throws: ShareTransportError.self) { try codec.decode(known, keys: ShareFetchKeys.recipient) }
    }

    @Test func theSystemShareRecordAndAMissingSvDecode() throws {
        let share = CKShare(recordZoneID: zoneID)
        #expect(share.recordID.recordName == "cloudkit.zoneshare")
        #expect(share.recordID == CKShareCodec.shareRecordID(zoneID))
        let decoded = try codec.decode(share, keys: ShareFetchKeys.recipient)
        #expect(decoded.recordType == "cloudkit.share" && decoded.fields.isEmpty && decoded.name == nil)
        // A record with no `sv` reads as 1; an absent key reads null.
        let bare = CKRecord(recordType: "ShareInfo", recordID: CKRecord.ID(recordName: "info", zoneID: zoneID))
        let info = try codec.decode(bare, keys: ShareFetchKeys.recipient)
        #expect(info.sv == 1)
        #expect(info.fields["senderName"] == .null)
        #expect(info.fields["level"] == nil)   // not a ShareInfo key
    }

    @Test func theDesiredKeysNeverAskForAudioOutsideADownload() {
        #expect(Set(ShareFetchKeys.owner) == ["contentHash", "writer", "pv", "level", "sv"])
        #expect(!ShareFetchKeys.recipient.contains("audio"))
        #expect(ShareFetchKeys.recipient.contains("transcript"))
        let everyKey = Set(ShareRecordType.allCases.flatMap { CKShareCodec.kinds($0).keys })
        #expect(Set(ShareFetchKeys.recipient) == everyKey.subtracting(["audio"]))
        #expect(Set(ShareFetchKeys.audioDownload) == Set(CKShareCodec.kinds(.audio).keys))
        // No owner key is an asset.
        for type in ShareRecordType.allCases {
            for key in ShareFetchKeys.owner { #expect(CKShareCodec.kinds(type)[key] != .asset) }
        }
    }

    /// Every fetch of the real transport takes its keys from `desiredKeys(for:)`: only an audio download asks for
    /// `audio`, and the owner's diff asks for no asset at all.
    @Test func theRealTransportsFetchesAskForAudioOnlyInADownload() {
        typealias T = CloudKitShareTransport
        #expect(T.desiredKeys(for: .ownedZone) == ShareFetchKeys.owner)
        #expect(T.desiredKeys(for: .sharedZone) == ShareFetchKeys.recipient)
        #expect(T.desiredKeys(for: .audioScalars) == ShareFetchKeys.recipient)
        #expect(T.desiredKeys(for: .audioDownload) == ShareFetchKeys.audioDownload)
        for kind in T.FetchKind.allCases {
            #expect(T.desiredKeys(for: kind).contains("audio") == (kind == .audioDownload), "\(kind)")
        }
        for type in ShareRecordType.allCases {
            for key in T.desiredKeys(for: .ownedZone) { #expect(CKShareCodec.kinds(type)[key] != .asset) }
        }
    }

    @Test func theSchemaSeedFillsEveryShareField() throws {
        defer { try? FileManager.default.removeItem(at: outgoing) }
        let records = CloudSchemaSeeder.shareRecords(audioFile: try audioFile())
        #expect(records.map(\.type) == ShareRecordType.allCases)
        for record in records {
            #expect(record.fields.values.allSatisfy { !$0.isNull })
            let ck = try codec.encode(record, zoneID: zoneID, batch: newBatch())
            for key in CKShareCodec.kinds(record.type).keys { #expect(ck[key] != nil || ck.encryptedValues[key] != nil, "\(record.type.rawValue).\(key)") }
        }
        #expect(ShareZoneName.isShareZone(CloudSchemaSeeder.shareSeedZone))
    }

    @Test func aShareStatusReadsRolesAndPermissionsOnly() {
        let share = CKShare(recordZoneID: zoneID)
        share.publicPermission = .none
        let status = CKShareCodec.status(share)
        #expect(status.publicPermission == SharePermission.none)
        #expect(status.participants.allSatisfy { $0.role == .owner })
        #expect(!status.isChangedOutside && !status.hasOthers)
        share.publicPermission = .readOnly
        #expect(CKShareCodec.status(share).isChangedOutside)
    }
}
