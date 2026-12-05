import CloudKit
import CryptoKit
import Foundation
import TranscribeKit

/// Converts between the share projection's records (`ShareCopyRecord`) and `CKRecord`s in share zones
/// (`sharing.md` "Records in a share zone"), and maps CloudKit's errors for the share transport.
///
/// - Every field goes in `encryptedValues`, except `sv` (plain, so a newer schema is visible without decrypting) and
///   the assets (`SharedRecording.transcript`, LZFSE-compressed as `CKRecordCodec` does, and `SharedAudio.audio`, the
///   file as it is). CloudKit encrypts asset files at rest.
/// - A record is always encoded new (no system fields) with **every key of its type set**: a `.null` value is set to
///   nil, which puts the key in `changedKeys()`, so a `.changedKeys` save clears it on the server (a level drop leaves
///   no transcript or speakers behind). Checked locally on 2026-12-04: nil set on a fresh `CKRecord` is a changed key.
/// - `kinds` is the schema: the CloudKit Console's Development schema was entered from it by hand (the lead, 2026-12-04).
public struct CKShareCodec: Sendable {
    public enum Kind: String, Sendable, Equatable {
        case string, int, double, bytes, asset
    }

    /// Where outgoing transcript asset files are written: one folder per zone, and in it one folder per request
    /// (`batch`), deleted after that request's results, so two writes to one zone in flight at once never delete each
    /// other's files. The app passes `AppPaths.shareOutgoingDirectory` (file protection on the iPhone, emptied at
    /// launch); the default is for tests.
    public let outgoingDirectory: URL

    public init(outgoingDirectory: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("ShareOutgoing", isDirectory: true)) {
        self.outgoingDirectory = outgoingDirectory
    }

    // MARK: Schema

    /// Every field of a share-zone type with its kind, `sv` included.
    public static func kinds(_ type: ShareRecordType) -> [String: Kind] {
        var k: [String: Kind]
        switch type {
        case .info:
            k = [ShareKey.senderName: .string]
        case .recording:
            k = [ShareKey.level: .string, ShareKey.title: .string, ShareKey.language: .string, ShareKey.speakers: .string,
                 ShareKey.summary: .bytes, ShareKey.createdAt: .int, ShareKey.duration: .double, ShareKey.transcript: .asset]
        case .audio:
            k = [ShareKey.audio: .asset, ShareKey.bytes: .int, ShareKey.sha256: .string, ShareKey.format: .string,
                 ShareKey.duration: .double, ShareKey.url: .string]
        }
        k[ShareKey.contentHash] = .string
        k[ShareKey.writer] = .string
        k[ShareKey.pv] = .int
        k[ShareKey.sv] = .int
        return k
    }

    /// Fields stored outside `encryptedValues`: `sv` and the assets.
    public static func isPlain(_ key: String, of type: ShareRecordType) -> Bool {
        key == ShareKey.sv || kinds(type)[key] == .asset
    }

    // MARK: Ids

    /// A zone in the owner's own private database.
    public static func ownedZoneID(_ zoneName: String) -> CKRecordZone.ID {
        CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
    }

    /// A zone in the participant's shared database.
    public static func sharedZoneID(_ zone: SharedZoneID) -> CKRecordZone.ID {
        CKRecordZone.ID(zoneName: zone.zoneName, ownerName: zone.ownerName)
    }

    /// The zone's share record (`cloudkit.zoneshare`).
    public static func shareRecordID(_ zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)
    }

    // MARK: Encode

    /// One request's staging folder, `<outgoing>/<zone>/<UUID>/`. Each value is a new folder, and `encode` and
    /// `removeOutgoing` take one with no default, so two requests to a zone never share (and never delete) each
    /// other's staged files.
    public struct OutgoingBatch: Sendable, Hashable {
        public let zoneName: String
        public let id: String
        public init(zoneName: String) {
            self.zoneName = zoneName
            self.id = UUID().uuidString
        }
    }

    /// A new `CKRecord` with every key of the record's type set. Transcript bytes are compressed into
    /// `<outgoing>/<zone>/<batch>/<recordName>-<hash8>.lzfse`; the audio file goes as it is.
    public func encode(_ record: ShareCopyRecord, zoneID: CKRecordZone.ID, batch: OutgoingBatch) throws -> CKRecord {
        precondition(batch.zoneName == zoneID.zoneName, "a batch stages one zone's files")
        let type = record.type
        let ck = CKRecord(recordType: type.rawValue, recordID: CKRecord.ID(recordName: record.name.name, zoneID: zoneID))
        let kinds = Self.kinds(type)
        for key in kinds.keys.sorted() {
            let value = record.fields[key] ?? .null
            if key == ShareKey.sv {
                ck[key] = value.int.map { NSNumber(value: $0) }
                continue
            }
            if kinds[key] == .asset {
                switch value {
                case .asset(let data):
                    ck[key] = try writeAsset(data, recordName: record.name.name, batch: batch)
                case .file(let url): ck[key] = CKAsset(fileURL: url)
                default: ck[key] = nil
                }
                continue
            }
            ck.encryptedValues[key] = Self.object(value)
        }
        return ck
    }

    func writeAsset(_ data: Data, recordName: String, batch: OutgoingBatch) throws -> CKAsset {
        let folder = outgoingFolder(batch)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let hash8 = SHA256.hash(data: data).prefix(4).map { String(format: "%02x", $0) }.joined()
        let url = folder.appendingPathComponent("\(recordName)-\(hash8).lzfse")
        let compressed = try (data as NSData).compressed(using: .lzfse) as Data
        try compressed.write(to: url, options: .atomic)
        return CKAsset(fileURL: url)
    }

    /// The folder one request's asset files are staged in.
    public func outgoingFolder(_ batch: OutgoingBatch) -> URL {
        outgoingDirectory.appendingPathComponent(batch.zoneName, isDirectory: true)
            .appendingPathComponent(batch.id, isDirectory: true)
    }

    /// Removes one request's outgoing asset files (after its results arrived); other requests' files stay.
    public func removeOutgoing(_ batch: OutgoingBatch) {
        try? FileManager.default.removeItem(at: outgoingFolder(batch))
    }

    static func object(_ value: ShareValue) -> (any __CKRecordObjCValue)? {
        switch value {
        case .null, .asset, .file: nil
        case .string(let s): s as NSString
        case .int(let i): NSNumber(value: i)
        case .double(let d): NSNumber(value: d)
        case .bytes(let b): b as NSData
        }
    }

    // MARK: Decode

    /// A fetched record: its raw name and type, and each key of `keys` its type has (absent reads `.null`; `sv`
    /// absent reads 1). The transcript asset is read and decompressed (inside the fetch's lifetime of the staged
    /// file); an `xa.` holds no audio asset (a pointer: the audio is `af.` in the owner's `Audio` zone). The system share record and
    /// unknown types come through with no fields.
    ///
    /// `sv` is read first. A record of a newer format (`sv` above `ShareCopyRecord.schemaVersion`) never has its
    /// assets read: its transcript key is left out (not `.null`), so a later encoding can never fail the page, and
    /// the recipient keeps its old copy and marks it `newerFormat` (`sharing.md` "Applying a page"). Only an asset of
    /// a format this build knows that cannot be read throws.
    public func decode(_ ck: CKRecord, keys: [String]) throws -> ShareFetchedRecord {
        var fields: [String: ShareValue] = [:]
        if let type = ShareRecordType(rawValue: ck.recordType) {
            let kinds = Self.kinds(type)
            let sv = (ck[ShareKey.sv] as? NSNumber)?.int64Value ?? 1
            let newer = sv > ShareCopyRecord.schemaVersion
            for key in keys {
                guard let kind = kinds[key] else { continue }
                if key == ShareKey.sv {
                    fields[key] = .int(sv)
                } else if kind == .asset {
                    if key == ShareKey.audio || newer { continue }
                    fields[key] = try Self.transcriptValue(ck[key] as? CKAsset)
                } else {
                    fields[key] = Self.value(ck.encryptedValues[key], kind: kind) ?? .null
                }
            }
        }
        return ShareFetchedRecord(recordName: ck.recordID.recordName, recordType: ck.recordType, fields: fields,
                                  created: ck.creationDate)
    }

    static func value(_ object: (any __CKRecordObjCValue)?, kind: Kind) -> ShareValue? {
        guard let object else { return nil }
        switch kind {
        case .string: return (object as? String).map(ShareValue.string)
        case .int: return (object as? NSNumber).map { .int($0.int64Value) }
        case .double: return (object as? NSNumber).map { .double($0.doubleValue) }
        case .bytes: return (object as? Data).map(ShareValue.bytes)
        case .asset: return nil
        }
    }

    /// The decompressed transcript; `.null` with no asset.
    static func transcriptValue(_ asset: CKAsset?) throws -> ShareValue {
        guard let asset else { return .null }
        guard let url = asset.fileURL, let compressed = try? Data(contentsOf: url),
              let data = try? (compressed as NSData).decompressed(using: .lzfse) as Data else {
            throw ShareTransportError.other(code: CKError.Code.assetFileNotFound.rawValue)
        }
        return .asset(data)
    }

    // MARK: Shares

    /// A share's state, without names or ids (`ShareStatus`).
    public static func status(_ share: CKShare) -> ShareStatus {
        ShareStatus(url: share.url, publicPermission: permission(share.publicPermission),
                    participants: share.participants.map(participant))
    }

    static func participant(_ p: CKShare.Participant) -> ShareParticipantInfo {
        let role: ShareParticipantRole = switch p.role {
        case .owner: .owner
        case .privateUser: .privateUser
        case .publicUser: .publicUser
        case .administrator: .administrator
        default: .unknown
        }
        let acceptance: ShareParticipantAcceptance = switch p.acceptanceStatus {
        case .pending: .pending
        case .accepted: .accepted
        case .removed: .removed
        default: .unknown
        }
        return ShareParticipantInfo(role: role, acceptance: acceptance, permission: permission(p.permission),
                                    identity: identity(p))
    }

    /// The participant's user record name as an opaque identity: its `userRecordID`, else its lookup info's; nil when
    /// the share says neither. Never logged.
    static func identity(_ p: CKShare.Participant) -> ShareParticipantIdentity? {
        let id = p.userIdentity.userRecordID ?? p.userIdentity.lookupInfo?.userRecordID
        return id.map { ShareParticipantIdentity(userRecordName: $0.recordName) }
    }

    /// A record-level audio share's state (`AudioShareState`), without names or links in any log.
    public static func audioShareState(_ share: CKShare, recordingID: UUID) -> AudioShareState {
        AudioShareState(recordingID: recordingID, url: share.url, participants: share.participants.map(participant))
    }

    static func permission(_ p: CKShare.ParticipantPermission) -> SharePermission {
        switch p {
        case .none: .none
        case .readOnly: .readOnly
        case .readWrite: .readWrite
        default: .unknown
        }
    }

    /// The title of every share ("Transcribe recordings"): no person's name in the share's plain system fields.
    public static let shareTitle = "Transcribe recordings"
    /// The title of every record-level audio share: no recording's title or person's name.
    public static let audioShareTitle = "Transcribe audio"

    // MARK: Errors

    /// A CloudKit error as the share transport reports it.
    public static func transportError(_ error: any Error) -> ShareTransportError {
        if let mine = error as? ShareTransportError { return mine }
        if error is CancellationError { return .cancelled }
        if let audio = error as? AudioTransferError { return audioTransportError(audio) }
        guard let ck = error as? CKError else {
            let ns = error as NSError
            return ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError ? .cancelled : .other(code: ns.code)
        }
        switch ck.code {
        case .partialFailure:
            let items = (ck.partialErrorsByItemID ?? [:]).values.compactMap { $0 as? CKError }
            if let first = items.first(where: { $0.code != .batchRequestFailed }) ?? items.first { return transportError(first) }
            return .other(code: ck.code.rawValue)
        case .zoneNotFound, .userDeletedZone: return .zoneMissing
        case .unknownItem: return .notFound
        case .quotaExceeded: return .quotaExceeded
        case .limitExceeded: return .tooLarge
        case .permissionFailure: return .permissionFailure
        case .serverRecordChanged: return .alreadyExists
        case .tooManyParticipants: return .tooManyParticipants
        case .networkUnavailable: return .networkUnavailable
        case .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy, .serverResponseLost, .assetNotAvailable,
             .batchRequestFailed:
            return .retryable(retryAfter: ck.retryAfterSeconds)
        case .notAuthenticated, .accountTemporarilyUnavailable: return .noAccount
        case .operationCancelled: return .cancelled
        default: return .other(code: ck.code.rawValue)
        }
    }

    /// An error of the audio helpers the share transport reuses (`CloudKitAudioTransfer.save`, `adopt`): a transfer
    /// that ended with no result, or a staged file that vanished, is retryable, not a hard failure.
    static func audioTransportError(_ error: AudioTransferError) -> ShareTransportError {
        switch error {
        case .noAccount: .noAccount
        case .networkUnavailable: .networkUnavailable
        case .quotaExceeded: .quotaExceeded
        case .notFound: .notFound
        case .tooLarge: .tooLarge
        case .cancelled: .cancelled
        case .zoneMissing: .zoneMissing
        case .sourceChanged: .retryable(retryAfter: nil)
        case .retryable(let after): .retryable(retryAfter: after)
        case .indexMissing: .other(code: 0)
        case .other(let code): .other(code: code)
        }
    }

    /// A CloudKit error while fetching an invitation's metadata or accepting it, in the words the accept sheet shows.
    public static func acceptError(_ error: any Error) -> ShareAcceptError {
        if let mine = error as? ShareAcceptError { return mine }
        guard let ck = error as? CKError else {
            return (error as? URLError) != nil ? .offline : .unavailable
        }
        switch ck.code {
        case .partialFailure:
            let items = (ck.partialErrorsByItemID ?? [:]).values.compactMap { $0 as? CKError }
            if let first = items.first(where: { $0.code != .batchRequestFailed }) ?? items.first { return acceptError(first) }
            return .unavailable
        case .notAuthenticated, .accountTemporarilyUnavailable: return .notSignedIn
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .serverResponseLost, .zoneBusy:
            return .offline
        case .invalidArguments, .badContainer, .missingEntitlement, .incompatibleVersion: return .notAShare
        default: return .unavailable
        }
    }

    /// Whether a metadata's container is this app's: a link to another app's share is not a Transcribe invitation.
    public static func isOurs(containerIdentifier: String, expected: String = CloudKitTransport.containerIdentifier) -> Bool {
        containerIdentifier == expected
    }
}
