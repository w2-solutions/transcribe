import Foundation
import SwiftData

/// The models of `Sharing.store` (`sharing.md` "The recipient's copies live in a separate store"): the owner's caches of
/// what its share zones hold, and the recipient's copies of what others share. A separate store, never
/// `Library.store`: a `Recording` row would feed voice matching, processing, `Library` sync and Claude access. Nothing
/// here syncs, and all of it can be rebuilt from the server, so the store is excluded from backups (a restore never
/// brings back a withdrawn copy).
///
/// Every row is keyed by (account hash, environment) first (`SharingScope`). Rows of another pair are kept and hidden,
/// never deleted: an account or environment change is not a server signal.
///
/// Any change adds `SharingSchemaV2`, a stage in `SharingMigrationPlan` and a test; V1 is then frozen.
public enum SharingSchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [OwnedZone.self, OwnedCopy.self, SharedDatabaseCursor.self, SharedSender.self, SharedCopy.self,
         SharingInstall.self]
    }

    /// Owner: one of this account's share zones (`Share-<person id>`), as this device last saw it.
    @Model public final class OwnedZone {
        @Attribute(.unique) public var key: String      // account|environment|zone
        public var accountHash: String
        public var environment: String
        public var zoneName: String
        /// The zone's change token from the last owned fetch (`CKServerChangeToken`, archived); nil = fetch from nil.
        public var token: Data?
        /// A zone-wide share exists (false after the owner stopped sharing in the system UI: "Not invited").
        public var shareExists: Bool
        /// The participants summary the owner's UI shows (JSON from the transport's share status); nil = not read.
        public var participantsData: Data?
        /// `OwnedZoneProblem` raw value; nil = none. A zone with a problem is paused.
        public var problemRaw: String?
        public var participantsCheckedAt: Date?
        public var quotaBlockedUntil: Date?

        public init(key: String, accountHash: String, environment: String, zoneName: String) {
            self.key = key; self.accountHash = accountHash; self.environment = environment; self.zoneName = zoneName
            self.shareExists = false
        }
    }

    /// Owner: one record a share zone holds (or held: a tombstone), as the last owned fetch or this device's last
    /// write saw it. Only `info`, `xr.` and `xa.` names are kept, never `cloudkit.zoneshare`.
    @Model public final class OwnedCopy {
        @Attribute(.unique) public var key: String      // account|environment|zone|recordName
        public var accountHash: String
        public var environment: String
        public var zoneName: String
        public var recordName: String
        public var contentHash: String
        public var writer: String
        public var pv: Int
        /// A tombstone: the record was deleted on the server; `deletedBy` is the last writer it had.
        public var deletedBy: String?
        public var deletedAt: Date?
        /// Contested writes of this record in this launch's passes (the cap is 2). Stored so every pass of a launch
        /// sees it, and set back to 0 at every launch (`SharingStore.resetContested`, from `launchCleanUp`).
        public var contested: Int

        public init(key: String, accountHash: String, environment: String, zoneName: String, recordName: String,
                    contentHash: String, writer: String, pv: Int) {
            self.key = key; self.accountHash = accountHash; self.environment = environment; self.zoneName = zoneName
            self.recordName = recordName; self.contentHash = contentHash; self.writer = writer; self.pv = pv
            self.contested = 0
        }
    }

    /// Recipient: where the shared database's change feed was read up to, per account and environment.
    @Model public final class SharedDatabaseCursor {
        @Attribute(.unique) public var key: String      // account|environment
        public var accountHash: String
        public var environment: String
        public var token: Data?

        public init(key: String, accountHash: String, environment: String) {
            self.key = key; self.accountHash = accountHash; self.environment = environment
        }
    }

    /// Recipient: one person sharing with this account (one owner's zone in the shared database).
    @Model public final class SharedSender {
        @Attribute(.unique) public var key: String      // account|environment|owner|zone
        public var accountHash: String
        public var environment: String
        /// SHA-256 of the owner's user record name, hex (logged as `owner#<first 8>`).
        public var ownerKey: String
        public var zoneName: String
        /// The owner's user record name (`CKRecordZone.ID.ownerName`), which every request about the zone needs (a
        /// fetch, a probe, an audio download, a leave); nil only for a row written before it was known. An
        /// identifier: never shown, never logged (logs use `owner#<first 8 hex of ownerKey>`). Added in M21 before
        /// any app opened `Sharing.store` (V1 had never been opened outside tests), so V1 changed in place.
        public var ownerName: String?
        /// The owner's name from the zone's `info`; nil until it arrives.
        public var senderName: String?
        /// The zone's change token; nil = fetch from nil.
        public var token: Data?
        public var firstSeenAt: Date

        public init(key: String, accountHash: String, environment: String, ownerKey: String, zoneName: String,
                    firstSeenAt: Date) {
            self.key = key; self.accountHash = accountHash; self.environment = environment; self.ownerKey = ownerKey
            self.zoneName = zoneName; self.firstSeenAt = firstSeenAt
        }
    }

    /// Recipient: a read-only copy of one of the owner's recordings, from one zone (`xr.` and `xa.`).
    @Model public final class SharedCopy {
        @Attribute(.unique) public var key: String      // account|environment|owner|zone|recording id
        public var accountHash: String
        public var environment: String
        public var ownerKey: String
        public var zoneName: String
        public var recordingID: UUID
        /// `ShareLevel` raw value.
        public var levelRaw: String
        public var title: String?
        public var createdAt: Date
        public var duration: Double
        public var language: String?
        /// `[SharedSpeaker]` JSON; nil below the transcript level.
        public var speakersJSON: String?
        /// The transcript (`TranscriptDocument` JSON, decompressed); nil below the transcript level.
        public var transcriptData: Data?
        /// The owner's summary as sent (`by.device` removed); nil = none yet.
        public var summaryData: Data?
        public var contentHash: String
        /// The last `xr.` had a newer `sv`: the old content is kept and "Update needed" shows.
        public var newerFormat: Bool
        /// `xa.` exists on the server.
        public var audioInCloud: Bool
        /// `SharedAudio/<file>` once downloaded (`SharingStore.audioFileName(copyKey:)`, one file per copy); nil = not
        /// here.
        public var audioFileName: String?
        public var audioBytes: Int64
        public var audioSHA256: String?
        public var audioFormat: String?
        public var receivedAt: Date
        public var updatedAt: Date
        public var isUnseen: Bool

        public init(key: String, accountHash: String, environment: String, ownerKey: String, zoneName: String,
                    recordingID: UUID, levelRaw: String, createdAt: Date, duration: Double, contentHash: String,
                    receivedAt: Date) {
            self.key = key; self.accountHash = accountHash; self.environment = environment; self.ownerKey = ownerKey
            self.zoneName = zoneName; self.recordingID = recordingID; self.levelRaw = levelRaw
            self.createdAt = createdAt; self.duration = duration; self.contentHash = contentHash
            self.newerFormat = false; self.audioInCloud = false; self.audioBytes = 0
            self.receivedAt = receivedAt; self.updatedAt = receivedAt; self.isUnseen = true
        }
    }

    /// This install's sharing constants: one row.
    @Model public final class SharingInstall {
        @Attribute(.unique) public var key: String      // always "install"
        /// Random, made once (`ShareProjector.writer`). A restored or cloned container gets a new one only when
        /// `Sharing.store` was not copied with it.
        public var writerSalt: String

        public init(writerSalt: String) { self.key = "install"; self.writerSalt = writerSalt }
    }
}

public enum SharingMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [SharingSchemaV1.self] }
    public static var stages: [MigrationStage] { [] }
}

public typealias OwnedZone = SharingSchemaV1.OwnedZone
public typealias OwnedCopy = SharingSchemaV1.OwnedCopy
public typealias SharedDatabaseCursor = SharingSchemaV1.SharedDatabaseCursor
public typealias SharedSender = SharingSchemaV1.SharedSender
public typealias SharedCopy = SharingSchemaV1.SharedCopy
public typealias SharingInstall = SharingSchemaV1.SharingInstall

/// Why an owned zone is paused (`OwnedZone.problemRaw`). The raw values never change.
public enum OwnedZoneProblem: String, Sendable, CaseIterable {
    /// The share was changed outside the app (a public permission, or more than one participant besides the
    /// owner); nothing is written until the owner fixes it in the system UI.
    case changedOutside
}

public extension SharingSchemaV1.OwnedZone {
    /// nil for none, or a value from a newer build (which this build does not act on).
    var problem: OwnedZoneProblem? { problemRaw.flatMap(OwnedZoneProblem.init(rawValue:)) }
}

public extension SharingSchemaV1.OwnedCopy {
    var isTombstone: Bool { deletedAt != nil }
    var parsedName: ShareRecordName? { ShareRecordName(recordName) }
}

public extension SharingSchemaV1.SharedCopy {
    /// nil for a level this build does not know.
    var level: ShareLevel? { ShareLevel(rawValue: levelRaw) }
    var speakers: [SharedSpeaker]? { ShareCopyContent.decodeSpeakers(speakersJSON) }
}
