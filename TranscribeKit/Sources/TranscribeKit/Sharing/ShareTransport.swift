import CryptoKit
import Foundation

/// A server change token of a share zone or of the shared database, opaque to everything but its transport (an
/// archived `CKServerChangeToken`, or the fake's sequence). Stored in `Sharing.store` as it is.
public struct ShareChangeToken: Sendable, Equatable, Codable {
    public var data: Data
    public init(data: Data) { self.data = data }
}

/// A share zone as a participant reaches it: the zone's name and its owner's user record name (CloudKit's
/// `CKRecordZone.ID.ownerName`). The owner name is an identifier, never shown and never logged: logs use `logName`.
public struct SharedZoneID: Hashable, Sendable, Codable {
    public var zoneName: String
    public var ownerName: String

    public init(zoneName: String, ownerName: String) { self.zoneName = zoneName; self.ownerName = ownerName }

    /// SHA-256 (hex) of the owner's user record name: the owner key `SharedSender` and `ReceivedSummary` are keyed by,
    /// equal to the owner's own account hash with `CloudKitShareTransport`. Not with the fakes: their account hash is
    /// the raw account string (as `FakeTransport`'s), so a fake owner key is SHA-256 of the owner's account hash.
    /// Code that compares the two must say so in its tests (`FakeShareTransport`).
    public var ownerKey: String { Self.ownerKey(ownerName: ownerName) }

    public static func ownerKey(ownerName: String) -> String {
        SHA256.hash(data: Data(ownerName.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// `owner#<first 8 hex of the owner key>/Share-<UUID>`: what may be logged (`sharing.md` "Logging").
    public var logName: String { "owner#\(ownerKey.prefix(8))/\(zoneName)" }
}

/// A participant's role in a share, as CloudKit reports it.
public enum ShareParticipantRole: String, Sendable, Equatable {
    case owner, privateUser, publicUser, administrator, unknown
}

/// Whether a participant has accepted.
public enum ShareParticipantAcceptance: String, Sendable, Equatable {
    case pending, accepted, removed, unknown
}

/// A participant's permission, and a share's public permission.
public enum SharePermission: String, Sendable, Equatable {
    case none, readOnly, readWrite, unknown
}

/// Who a participant is, as the owner adds them to a record-level audio share: an opaque wrapper of the participant's
/// user record name (`CKShare.Participant.userIdentity.userRecordID`, or its lookup info's). Compared only, never shown,
/// never stored and never logged: its descriptions print a fixed word.
public struct ShareParticipantIdentity: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The user record name: for the transports only (a `CKUserIdentity.LookupInfo`, or the fake's account string).
    public let userRecordName: String

    public init(userRecordName: String) { self.userRecordName = userRecordName }

    public var description: String { "identity" }
    public var debugDescription: String { "identity" }
}

/// One participant of a share: role, acceptance, permission and an opaque identity. Names and emails are never read
/// here (they are often blank since iOS 26, and they must never be logged).
public struct ShareParticipantInfo: Sendable, Equatable {
    public var role: ShareParticipantRole
    public var acceptance: ShareParticipantAcceptance
    public var permission: SharePermission
    /// Who the participant is; nil when the share does not say (no `userRecordID` and no lookup info with one). Never
    /// logged, never stored.
    public var identity: ShareParticipantIdentity?

    public init(role: ShareParticipantRole, acceptance: ShareParticipantAcceptance, permission: SharePermission,
                identity: ShareParticipantIdentity? = nil) {
        self.role = role; self.acceptance = acceptance; self.permission = permission; self.identity = identity
    }
}

/// A person's zone-wide share as the owner reads it (`sharing.md` "Per person P", steps 1 and 2).
public struct ShareStatus: Sendable, Equatable {
    /// The share's link; nil until CloudKit has given it one.
    public var url: URL?
    public var publicPermission: SharePermission
    public var participants: [ShareParticipantInfo]

    public init(url: URL?, publicPermission: SharePermission, participants: [ShareParticipantInfo]) {
        self.url = url; self.publicPermission = publicPermission; self.participants = participants
    }

    /// Everyone but the owner, pending or accepted (a removed participant no longer counts).
    public var others: [ShareParticipantInfo] {
        participants.filter { $0.role != .owner && $0.acceptance != .removed }
    }

    /// Copies are written only while someone besides the owner is in the share.
    public var hasOthers: Bool { !others.isEmpty }

    public var anyAccepted: Bool { others.contains { $0.acceptance == .accepted } }

    /// A participant with write permission: set read-only (safe to repair).
    public var needsReadOnly: Bool { others.contains { $0.permission == .readWrite } }

    /// Changed outside this app in a way that is never repaired automatically: a public permission other than none
    /// (changing it removes participants) or more than one participant besides the owner. The zone is paused.
    public var isChangedOutside: Bool { publicPermission != .none || others.count > 1 }
}

/// One record as fetched from a share zone: its raw name and type (so `cloudkit.zoneshare` and names this build does
/// not know come through as they are, and the caller decides), and the fields that were asked for and are set.
/// A key that was asked for and is absent reads `.null`.
public struct ShareFetchedRecord: Sendable, Equatable {
    public var recordName: String
    public var recordType: String
    public var fields: [String: ShareValue]
    /// The server's creation date (a system field), when known.
    public var created: Date?

    public init(recordName: String, recordType: String, fields: [String: ShareValue], created: Date? = nil) {
        self.recordName = recordName; self.recordType = recordType; self.fields = fields; self.created = created
    }

    /// One of ours (`info`, `xr.`, `xa.`); nil for `cloudkit.zoneshare` or any other name.
    public var name: ShareRecordName? { ShareRecordName(recordName) }
    public var contentHash: String? { fields[ShareKey.contentHash]?.string }
    public var writer: String? { fields[ShareKey.writer]?.string }
    public var pv: Int64? { fields[ShareKey.pv]?.int }
    /// `sv`, 1 when the record has none.
    public var sv: Int64 { fields[ShareKey.sv]?.int ?? 1 }
}

/// A record deleted in a share zone's feed.
public struct ShareFetchedDeletion: Sendable, Equatable, Hashable {
    public var recordName: String
    public var recordType: String
    public init(recordName: String, recordType: String) { self.recordName = recordName; self.recordType = recordType }
}

/// What the owner's fetch of one of their share zones found: every page since the token (metadata keys only: never
/// an asset). `complete` when it started from no token (or from an expired one, which the transport restarts from
/// nil) and every page came: the server's truth for the zone.
public struct OwnedZoneChanges: Sendable, Equatable {
    public var records: [ShareFetchedRecord]
    public var deletions: [ShareFetchedDeletion]
    public var token: ShareChangeToken
    public var complete: Bool

    public init(records: [ShareFetchedRecord], deletions: [ShareFetchedDeletion], token: ShareChangeToken, complete: Bool) {
        self.records = records; self.deletions = deletions; self.token = token; self.complete = complete
    }
}

public enum OwnedFetchResult: Sendable, Equatable {
    /// The zone is not in the owner's private database.
    case zoneMissing
    case changes(OwnedZoneChanges)
}

/// One record's outcome in a write.
public enum ShareWriteResult: Sendable, Equatable {
    case saved
    case deleted
    case failed(ShareTransportError)
}

/// A share zone in the owner's private database.
public struct OwnedShareZone: Sendable, Equatable {
    public var zoneName: String
    public var personID: UUID
    /// The earliest creation date of its share or `info` record; nil when it holds neither (age unknown).
    public var created: Date?
    public init(zoneName: String, personID: UUID, created: Date?) {
        self.zoneName = zoneName; self.personID = personID; self.created = created
    }
}

/// A record-level share of one recording's audio, `as.<recording id>` on the root `af.<recording id>` in the owner's
/// `Audio` zone (`one-copy` design, section 1, items 4 to 9).
public struct AudioShareState: Sendable, Equatable {
    public var recordingID: UUID
    /// The share's link; nil until CloudKit has given it one. Never logged.
    public var url: URL?
    /// Every participant, the owner included (`others` leaves the owner and removed participants out).
    public var participants: [ShareParticipantInfo]

    public init(recordingID: UUID, url: URL?, participants: [ShareParticipantInfo]) {
        self.recordingID = recordingID; self.url = url; self.participants = participants
    }

    /// Everyone but the owner, pending or accepted (a removed participant no longer counts).
    public var others: [ShareParticipantInfo] {
        participants.filter { $0.role != .owner && $0.acceptance != .removed }
    }

    /// The identities of `others`; a participant whose identity cannot be read is left out (see `hasUnreadableIdentity`).
    public var identities: Set<ShareParticipantIdentity> { Set(others.compactMap(\.identity)) }

    /// Some participant besides the owner has no readable identity: such a share is never changed one person at a
    /// time, only rebuilt (design, section 2 L).
    public var hasUnreadableIdentity: Bool { others.contains { $0.identity == nil } }
}

/// The owner's `Audio` zone's record-level shares changed since a token (`fetchAudioShares`). `complete` when it
/// started from no token (or from an expired one, which the transport restarts from nil): `shares` is then every share
/// there is, and `deleted` is empty.
public struct AudioSharesChanges: Sendable, Equatable {
    public var shares: [UUID: AudioShareState]
    public var deleted: [UUID]
    public var token: ShareChangeToken
    public var complete: Bool

    public init(shares: [UUID: AudioShareState], deleted: [UUID], token: ShareChangeToken, complete: Bool) {
        self.shares = shares; self.deleted = deleted; self.token = token; self.complete = complete
    }
}

/// Why a zone left the participant's shared database.
public enum SharedZoneDeletionReason: String, Sendable, Equatable {
    case deleted, purged, encryptedDataReset
    /// A reason this build does not know (a later OS's): never removes anything by itself. Handled as
    /// `encryptedDataReset` (refetch the zone; a probe or a complete from-nil fetch decides).
    case unknown

    /// Whether this signal alone removes the sender and their copies (`sharing.md` "Only explicit server signals
    /// remove").
    public var removes: Bool { self == .deleted || self == .purged }
}

public struct SharedZoneDeletion: Sendable, Equatable {
    public var zone: SharedZoneID
    public var reason: SharedZoneDeletionReason
    public init(zone: SharedZoneID, reason: SharedZoneDeletionReason) { self.zone = zone; self.reason = reason }
}

/// The shared database's changes since a token, every page: share zones changed and deleted (other zones are left
/// out).
public struct SharedDatabaseChanges: Sendable, Equatable {
    public var changed: [SharedZoneID]
    public var deleted: [SharedZoneDeletion]
    public var token: ShareChangeToken
    public init(changed: [SharedZoneID], deleted: [SharedZoneDeletion], token: ShareChangeToken) {
        self.changed = changed; self.deleted = deleted; self.token = token
    }
}

public enum SharedDatabaseFetchResult: Sendable, Equatable {
    /// The token is too old: fetch again from nil.
    case tokenExpired
    case changes(SharedDatabaseChanges)
}

/// One page of a shared zone's changes, with every scalar and the transcript, never the audio.
public struct SharedZonePage: Sendable, Equatable {
    public var records: [ShareFetchedRecord]
    public var deletions: [ShareFetchedDeletion]
    public var token: ShareChangeToken
    public var moreComing: Bool
    public init(records: [ShareFetchedRecord], deletions: [ShareFetchedDeletion], token: ShareChangeToken, moreComing: Bool) {
        self.records = records; self.deletions = deletions; self.token = token; self.moreComing = moreComing
    }
}

public enum SharedZoneFetchResult: Sendable, Equatable {
    /// `zoneNotFound` or `userDeletedZone`: confirmed with `probeSharedZone` before anything is removed.
    case zoneMissing
    /// The token is too old: fetch again from nil (a complete from-nil fetch is the server's truth).
    case tokenExpired
    case page(SharedZonePage)
}

/// A second look at a shared zone before a removal: only `.gone` removes.
public enum SharedZoneProbe: String, Sendable, Equatable {
    case present, gone, unknown
}

/// A downloaded `xa.` audio file, checked against the record's `sha256` and `bytes`.
public struct SharedAudioDownload: Sendable, Equatable {
    public var bytes: Int64
    public var sha256: String
    public var format: String
    public var duration: Double
    public init(bytes: Int64, sha256: String, format: String, duration: Double) {
        self.bytes = bytes; self.sha256 = sha256; self.format = format; self.duration = duration
    }
}

/// Until the recipient accepts and downloads shared audio itself (`one-copy` design, milestone M4), both transports'
/// `downloadSharedAudio` follow an `xa.` pointer (a `url`, no asset) with this.
public enum SharedAudioPointer {
    /// Follows an `xa.` pointer: accepts its link (pending only), then downloads. Errors read as a download's would: a
    /// link that cannot be accepted, or a share this account is not on, is `.notFound` (the copy backs off and asks
    /// for a fetch; nothing is removed), so a missing link never reads as a missing zone.
    public static func follow(_ url: URL?, accept: @Sendable (URL) async throws -> Void,
                              download: @Sendable () async throws -> SharedAudioDownload) async throws -> SharedAudioDownload {
        guard let url else { throw ShareTransportError.notFound }
        do {
            try await accept(url)
        } catch let error as ShareAcceptError {
            switch error {
            case .notSignedIn: throw ShareTransportError.noAccount
            case .offline: throw ShareTransportError.networkUnavailable
            case .notAShare, .unavailable, .ownShare: throw ShareTransportError.notFound
            }
        }
        do {
            return try await download()
        } catch ShareTransportError.zoneMissing {
            throw ShareTransportError.notFound
        }
    }
}

/// A share accepted on this device.
public struct AcceptedShare: Sendable, Equatable {
    public var zone: SharedZoneID
    public init(zone: SharedZoneID) { self.zone = zone }
}

/// What the system sharing UI reported (`CloudSharingPresenter`, `sharing-ui.md`). Every outcome but `stoppedSharing`
/// reads the participants and runs a pass at once: the UI can add a person and report `cancelled` or `failed`.
public enum InviteOutcome: String, Sendable, Equatable {
    /// The share was saved (people added or changed).
    case saved
    /// The owner stopped sharing in the system UI: the share is gone; the person shows "Not invited".
    case stoppedSharing
    case cancelled
    case failed
}

/// Which database a push is about (`CloudPushRouter`, `sharing.md` "Pushes route by database scope").
public enum PushTarget: String, Sendable, Equatable {
    /// The private database: `Library` sync (and the owner's share zones, which only the owner's own passes read).
    case library
    /// The shared database: the shared-with-me fetch.
    case shared
    /// Not an iCloud push, or a scope this build does not know: run both.
    case unknown

    public var includesLibrary: Bool { self != .shared }
    public var includesShared: Bool { self != .library }
}

/// Errors of the share transport, mapped once from CloudKit (`CKShareCodec.transportError`).
public enum ShareTransportError: Error, Sendable, Equatable {
    case noAccount
    case networkUnavailable
    case quotaExceeded
    /// The zone is not there (`zoneNotFound`, `userDeletedZone`).
    case zoneMissing
    case notFound
    case permissionFailure
    /// The request or a record is too large (`limitExceeded`): the caller halves the batch.
    case tooLarge
    /// A create-only save found a record already there.
    case alreadyExists
    /// A downloaded file did not match the record's `sha256` or `bytes`.
    case corrupt
    case cancelled
    /// A record-level share already has CloudKit's maximum number of participants (`tooManyParticipants`).
    case tooManyParticipants
    case retryable(retryAfter: Double?)
    case other(code: Int)

    /// Worth trying again later by itself.
    public var isTransient: Bool {
        switch self {
        case .networkUnavailable, .retryable, .cancelled: true
        default: false
        }
    }
}

/// Why accepting failed, in the words `sharing-ui.md` gives each.
public enum ShareAcceptError: Error, Sendable, Equatable, CaseIterable {
    /// "That isn't a Transcribe invitation link."
    case notAShare
    /// "This invitation has ended, or it's for another Apple Account."
    case unavailable
    /// "This is your own share."
    case ownShare
    /// "Sign in to iCloud in Settings to accept this invitation."
    case notSignedIn
    /// "You're offline. Try again when you're connected."
    case offline
}

/// The sharing side's own connection to iCloud (`sharing.md` "Decisions: transport, pushes, wiring"), separate from
/// `SyncTransport`: hand-written operations only, never `CKSyncEngine`, so no engine ever fetches a share zone.
/// Every method throws `ShareTransportError`, except accepting, which throws `ShareAcceptError`.
public protocol ShareTransport: AnyObject, Sendable {
    /// The signed-in account's hash (SHA-256 of the user record name), nil with no account.
    func accountHash() async -> String?

    // MARK: Owner

    /// Saves the zone (saving an existing zone changes nothing).
    func ensureZone(_ zoneName: String) async throws
    /// The zone-wide share, created when there is none (create-only, `publicPermission` none, read-only, title
    /// "Transcribe recordings"); an existing one is read and returned as it is.
    func ensureZoneShare(_ zoneName: String) async throws -> ShareStatus
    /// The zone's share as it is now, never creating one; nil when there is none (stopped in the system UI).
    func shareStatus(_ zoneName: String) async throws -> ShareStatus?
    /// Sets every participant with write permission to read-only; the share as saved.
    func setParticipantsReadOnly(_ zoneName: String) async throws -> ShareStatus
    /// What the system sharing UI needs to manage the zone's share; nil when there is none.
    func systemShareHandle(_ zoneName: String) async throws -> SystemShareHandle?
    /// The zone's changes since `token`, keys `contentHash`, `writer`, `pv`, `level` and `sv` only.
    func fetchOwned(_ zoneName: String, since token: ShareChangeToken?) async throws -> OwnedFetchResult
    /// One request: `saves` with `.changedKeys` (every key set, nulls clearing), no system fields kept, and
    /// `deletes`. Throws `.zoneMissing` when the zone is gone, `.tooLarge` for a request over the limit.
    func write(_ zoneName: String, saves: [ShareCopyRecord], deletes: [ShareRecordName]) async throws
        -> [ShareRecordName: ShareWriteResult]
    /// Deletes the zone with everything in it, its share included; a zone already gone counts as done.
    func deleteShareZone(_ zoneName: String) async throws
    /// Every `Share-` zone in the owner's private database.
    func listOwnedShareZones() async throws -> [OwnedShareZone]
    /// Whether `shp.<id>` is in the `Library` zone (the sweep's by-id check). Throws `.zoneMissing` when the
    /// `Library` zone itself is gone, so the sweep aborts.
    func personExists(_ id: UUID) async throws -> Bool

    // MARK: Owner: record-level audio shares (the `Audio` zone)

    /// The record-level shares `as.<id>` of the `Audio` zone changed or deleted since `token`, with their participants
    /// (the feed is read with no keys, then each changed share by id). Throws `.zoneMissing` when there is no `Audio`
    /// zone (so no share).
    func fetchAudioShares(since token: ShareChangeToken?) async throws -> AudioSharesChanges
    /// The share `as.<id>` on `af.<id>` in `Audio`, created when there is none (`publicPermission` none, title
    /// "Transcribe audio", saved with its root atomically and `.ifServerRecordUnchanged`; the root is fetched with no
    /// keys and saved with its system fields and the share reference only, so its asset is never sent or cleared). An
    /// existing share is read and returned as it is. Throws `.notFound` when `af.<id>` is not in `Audio`.
    func ensureAudioShare(_ recordingID: UUID) async throws -> AudioShareState
    /// Adds `add` (looked up by user record id, read-only) and removes `remove` from `as.<id>`, then saves it with
    /// `.ifServerRecordUnchanged` (on a conflict it fetches again and retries once). Someone already there is not added
    /// again; someone not there counts as removed; with nothing to change nothing is saved. Throws `.notFound` when the
    /// share is gone or an identity cannot be looked up (nothing is saved then), `.tooManyParticipants` at CloudKit's
    /// limit.
    func setAudioShareParticipants(_ recordingID: UUID, add: [ShareParticipantIdentity],
                                   remove: [ShareParticipantIdentity]) async throws -> AudioShareState
    /// Deletes `as.<id>` (its root stays); a share or zone already gone counts as done.
    func deleteAudioShare(_ recordingID: UUID) async throws

    // MARK: Recipient

    /// The invitation a share link points to (throws `ShareAcceptError`).
    func invitation(forLink url: URL) async throws -> ShareInvitation
    /// Accepts an invitation (throws `ShareAcceptError`; `.ownShare` for the owner's own link). Accepting again
    /// changes nothing.
    func accept(_ invitation: ShareInvitation) async throws -> AcceptedShare
    /// The shared database's changes since `token`, every page.
    func fetchSharedDatabase(since token: ShareChangeToken?) async throws -> SharedDatabaseFetchResult
    /// One page of a shared zone's changes since `token`: every scalar and the transcript, never `audio`.
    func fetchSharedZone(_ zone: SharedZoneID, since token: ShareChangeToken?) async throws -> SharedZoneFetchResult
    /// A second call that says whether a shared zone is really gone.
    func probeSharedZone(_ zone: SharedZoneID) async -> SharedZoneProbe
    /// The `xa.` record's audio, fetched by id with its scalars, moved to `destination` and checked against its
    /// `sha256` and `bytes` (`.corrupt` otherwise, with nothing left at `destination`).
    func downloadSharedAudio(_ zone: SharedZoneID, recordingID: UUID, to destination: URL, options: AudioTransferOptions,
                             progress: @escaping @Sendable (Double) -> Void) async throws -> SharedAudioDownload
    /// The `xa.` records of `recordingIDs`, fetched by id with their scalars only (never `audio`); an id with no `xa.`
    /// is left out. Used when an `xr.` raised a copy back to the audio level and no `xa.` came in that fetch: an `xa.`
    /// that stayed in the zone through the drop is not in the feed again.
    func fetchSharedAudioScalars(_ zone: SharedZoneID, recordingIDs: [UUID]) async throws -> [UUID: ShareFetchedRecord]
    /// Leaves the share: deletes `cloudkit.zoneshare` from the shared database. Already gone counts as done.
    func leaveShare(_ zone: SharedZoneID) async throws

    // MARK: Recipient: record-level audio shares

    /// Accepts, silently, the record-level audio share at `url` (an `xa.` pointer's link) from the owner of `owner`:
    /// fetches its metadata (no root record) and accepts only when this account's participation is pending. Already
    /// accepted changes nothing. Throws `ShareAcceptError`: `.ownShare` for the owner, `.unavailable` for a link that is
    /// gone (`unknownItem`), not for this account, removed, or not an `Audio` share of that owner, `.notAShare` for
    /// another app's container. Never logs the link.
    func acceptAudioShare(url: URL, owner: SharedZoneID) async throws
    /// `af.<id>` from the owner's `Audio` zone in this account's shared database, fetched by id with its asset and
    /// scalars, moved to `destination` and checked against its `sha256` and `bytes` (`.corrupt` otherwise, with nothing
    /// left at `destination`). `.zoneMissing` while this account is on none of that owner's audio shares, `.notFound`
    /// when the record is not readable. (The download from the `xa.` record, `downloadSharedAudio`, goes in M4.)
    func downloadAudioFromOwner(_ zone: SharedZoneID, recordingID: UUID, to destination: URL,
                                options: AudioTransferOptions,
                                progress: @escaping @Sendable (Double) -> Void) async throws -> SharedAudioDownload
    /// Leaves every record-level share of `owner`'s owner: lists their `Audio` zone in the shared database (no keys)
    /// and deletes each `cloudkit.share` record found. A zone already gone counts as done.
    func leaveAudioShares(owner: SharedZoneID) async throws
    /// Saves this app's subscription to the shared database (`shared-changes.<bundle id>`); failures are logged.
    /// Returns whether it was saved (false with no account or on any failure, so the caller tries again later).
    @discardableResult
    func ensureSharedSubscription() async -> Bool
}

public extension ShareTransport {
    /// A pasted link: parsed (`ShareInvitation.link(in:)`, else `.notAShare`), its invitation fetched, then accepted.
    func acceptLink(_ text: String) async throws -> AcceptedShare {
        guard let url = ShareInvitation.link(in: text) else { throw ShareAcceptError.notAShare }
        return try await accept(try await invitation(forLink: url))
    }
}

/// What the system sharing UI needs to manage one zone's share: the zone and the platform's share object, which only
/// `TranscribeCloudKit` creates and reads (a `CKShare`), or nothing for a fake.
public struct SystemShareHandle: Sendable {
    public let zoneName: String
    /// The platform object (a `CKShare`, which is Sendable); nil in fakes.
    public let platformHandle: (any Sendable)?

    public init(zoneName: String, platformHandle: (any Sendable)?) {
        self.zoneName = zoneName; self.platformHandle = platformHandle
    }
}

/// The keys each kind of share-zone fetch asks for (`desiredKeys`). `CloudKitShareTransport.desiredKeys(for:)` picks
/// one of these sets for every request it makes, and `CKShareCodecTests` pins that function; the fake transport sends
/// the same sets to the fake cloud. A test of the fake therefore shows which kind of fetch a coordinator asked for
/// (never an audio download outside one), not what the real transport sends: that is pinned only by the real
/// transport's own function and its test.
public enum ShareFetchKeys {
    /// The owner's diff (`sharing.md` "Per person P", step 3): never an asset.
    public static let owner: [String] = [ShareKey.contentHash, ShareKey.level, ShareKey.pv, ShareKey.sv, ShareKey.writer]
    /// The recipient's zone fetch: every key of every type, the transcript included, never `audio`.
    public static let recipient: [String] = Array(Set(ShareRecordType.allCases.flatMap(\.allKeys))
        .subtracting([ShareKey.audio])).sorted()
    /// An audio download by id: every key of `SharedAudio`, `audio` included.
    public static let audioDownload: [String] = ShareRecordType.audio.allKeys
}
