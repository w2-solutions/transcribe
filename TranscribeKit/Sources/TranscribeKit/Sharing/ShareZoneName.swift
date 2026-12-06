import Foundation

/// The name of a person's share zone in the owner's private database (`sharing.md` "One zone per person"):
/// `Share-<person UUID>`, the UUID upper case as `UUID.uuidString` writes it. Zone names may be logged.
public enum ShareZoneName {
    public static let prefix = "Share-"

    /// `Share-<person id>`.
    public static func zoneName(personID: UUID) -> String { prefix + personID.uuidString }

    /// The person a zone name names; nil for any other name (the `Library` zone, the default zone, a zone this build
    /// did not make, or a UUID written in another case, so one person never has two zone names).
    public static func personID(zoneName: String) -> UUID? {
        guard zoneName.hasPrefix(prefix), let id = UUID(uuidString: String(zoneName.dropFirst(prefix.count))),
              zoneName == self.zoneName(personID: id) else { return nil }
        return id
    }

    /// The zone name is a share zone's.
    public static func isShareZone(_ zoneName: String) -> Bool { personID(zoneName: zoneName) != nil }
}

/// The owner's custom zone of audio blobs and their record-level shares (`one-copy` design, section 4). Not a `Share-`
/// name, so no share-zone listing, sweep or shared-database fetch ever takes it.
public enum AudioZoneName {
    public static let zoneName = "Audio"
    /// `as.`: a recording's record-level audio share, `as.<recording UUID>`.
    public static let sharePrefix = "as."

    /// `as.<recording id>`.
    public static func shareName(_ recordingID: UUID) -> String { sharePrefix + recordingID.uuidString }

    /// The recording an `as.` name names; nil for any other name (a UUID in another case included).
    public static func recordingID(shareName name: String) -> UUID? {
        guard name.hasPrefix(sharePrefix), let id = UUID(uuidString: String(name.dropFirst(sharePrefix.count))),
              shareName(id) == name else { return nil }
        return id
    }
}

/// The three record types of a share zone (`sharing.md` "Records in a share zone"). The raw values are the CloudKit
/// record type names and never change.
public enum ShareRecordType: String, CaseIterable, Sendable {
    case info = "ShareInfo"
    case recording = "SharedRecording"
    case audio = "SharedAudio"
}

/// A record name in a share zone: `info` (the sender's name), `xr.<recording id>` (a copy of one recording) or
/// `xa.<recording id>` (its audio). Every other name in a zone, `cloudkit.zoneshare` included, is not ours: the owner
/// never takes, diffs or deletes it, and the recipient never applies it.
public enum ShareRecordName: Hashable, Sendable, CustomStringConvertible {
    case info
    case recording(UUID)
    case audio(UUID)

    static let infoName = "info"
    static let recordingPrefix = "xr."
    static let audioPrefix = "xa."

    /// The name a record is saved under.
    public var name: String {
        switch self {
        case .info: Self.infoName
        case .recording(let id): Self.recordingPrefix + id.uuidString
        case .audio(let id): Self.audioPrefix + id.uuidString
        }
    }

    public var description: String { name }

    /// The record's type.
    public var type: ShareRecordType {
        switch self {
        case .info: .info
        case .recording: .recording
        case .audio: .audio
        }
    }

    /// The recording a copy or its audio is of; nil for `info`.
    public var recordingID: UUID? {
        switch self {
        case .info: nil
        case .recording(let id), .audio(let id): id
        }
    }

    /// Parses a record name. nil for any name that is not exactly one of ours (`cloudkit.zoneshare`, an unknown
    /// prefix, a UUID in lower case), so one record is never known under two names.
    public init?(_ name: String) {
        if name == Self.infoName { self = .info; return }
        let parsed: ShareRecordName?
        if name.hasPrefix(Self.recordingPrefix) {
            parsed = UUID(uuidString: String(name.dropFirst(Self.recordingPrefix.count))).map(ShareRecordName.recording)
        } else if name.hasPrefix(Self.audioPrefix) {
            parsed = UUID(uuidString: String(name.dropFirst(Self.audioPrefix.count))).map(ShareRecordName.audio)
        } else {
            parsed = nil
        }
        guard let parsed, parsed.name == name else { return nil }
        self = parsed
    }

    /// `info` first, then each recording's `xr.` before its `xa.`, recordings by id: the order writes go in
    /// (`names.sorted(by: ShareRecordName.writeOrder)`). Removals go the other way round for a recording (`xa.` before
    /// its `xr.`), which the owner coordinator orders itself. A function, not `Comparable`: one more `<` overload
    /// slows the type checking of every `<` in the package's tests past its limit.
    public static func writeOrder(_ a: ShareRecordName, _ b: ShareRecordName) -> Bool {
        a.writeRank < b.writeRank
    }

    private var writeRank: (Int, String, Int) {
        switch self {
        case .info: (0, "", 0)
        case .recording(let id): (1, id.uuidString, 0)
        case .audio(let id): (1, id.uuidString, 1)
        }
    }
}
