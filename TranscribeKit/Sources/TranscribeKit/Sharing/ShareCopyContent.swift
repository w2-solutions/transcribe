import CryptoKit
import Foundation
import TranscribeCore

/// One field of a share-zone record as the projector writes it (`sharing.md` "Records in a share zone"). `null` is a
/// key the level or content leaves out: every write sets every key, so a `.changedKeys` save clears it on the server.
public enum ShareValue: Sendable, Equatable {
    case null
    case string(String)
    case int(Int64)
    case double(Double)
    case bytes(Data)
    /// The transcript, uncompressed (the `TranscriptDocument` JSON as stored); the transport compresses it with LZFSE
    /// into a `CKAsset`, as `CKRecordCodec` does.
    case asset(Data)
    /// The audio: a local file the transport uploads as it is. Never part of `contentHash` (the record's `sha256` and
    /// `bytes` say which audio it is).
    case file(URL)

    public var string: String? { if case .string(let s) = self { s } else { nil } }
    public var int: Int64? { if case .int(let i) = self { i } else { nil } }
    public var isNull: Bool { self == .null }

    /// The canonical form the hash reads (`SyncValue`'s JSON: doubles as their bit pattern, so locale-free and exact);
    /// nil for a file.
    var canonical: SyncValue? {
        switch self {
        case .null: .null
        case .string(let s): .string(s)
        case .int(let i): .int(i)
        case .double(let d): .double(d)
        case .bytes(let b): .bytes(b)
        case .asset(let a): .asset(a)
        case .file: nil
        }
    }
}

/// The field names of the share-zone record types. They are the CloudKit field names and never change.
public enum ShareKey {
    // Every type.
    public static let sv = "sv"
    public static let pv = "pv"
    public static let contentHash = "contentHash"
    public static let writer = "writer"
    // ShareInfo.
    public static let senderName = "senderName"
    // SharedRecording.
    public static let level = "level"
    public static let title = "title"
    public static let createdAt = "createdAt"
    public static let duration = "duration"
    public static let language = "language"
    public static let speakers = "speakers"
    public static let summary = "summary"
    public static let transcript = "transcript"
    // SharedAudio (also `duration`).
    public static let audio = "audio"
    /// The link of the recording's record-level audio share (`as.<id>`): what the recipient accepts and then reads
    /// `af.<id>` through. Never logged.
    public static let url = "url"
    public static let bytes = "bytes"
    public static let sha256 = "sha256"
    public static let format = "format"

    /// The keys every record carries besides its content.
    public static let common = [sv, pv, contentHash, writer]
}

public extension ShareRecordType {
    /// The content keys of the type (without `sv`, `pv`, `contentHash` and `writer`), sorted.
    var contentKeys: [String] {
        switch self {
        case .info: [ShareKey.senderName]
        case .recording: [ShareKey.createdAt, ShareKey.duration, ShareKey.language, ShareKey.level, ShareKey.speakers,
                          ShareKey.summary, ShareKey.title, ShareKey.transcript].sorted()
        case .audio: [ShareKey.audio, ShareKey.bytes, ShareKey.duration, ShareKey.format, ShareKey.sha256,
                      ShareKey.url].sorted()
        }
    }

    /// Every key a record of the type carries, sorted: the keys a `.changedKeys` save sends.
    var allKeys: [String] { (contentKeys + ShareKey.common).sorted() }
}

/// One record of a share zone as the owner wants it on the server: its name and every key of its type, `sv`, `pv`,
/// `contentHash` and `writer` included. Made only by `make(_:content:writer:)`, so every key is always set.
public struct ShareCopyRecord: Sendable, Equatable {
    /// The record schema version (`sv`) of every share-zone type. A recipient keeps the old copy of a record whose
    /// `sv` is higher (`newerFormat`).
    public static let schemaVersion: Int64 = 1
    /// The projector version (`pv`). The owner never overwrites a record another device's newer projector wrote.
    public static let projectorVersion: Int64 = 1

    public let name: ShareRecordName
    /// Every key of `name.type`, with `.null` for those the level or content leaves out.
    public let fields: [String: ShareValue]

    public var type: ShareRecordType { name.type }
    /// SHA-256 (hex) of the canonical JSON of every field but `contentHash`, `writer` and the audio file: the
    /// transcript's uncompressed bytes, the level and `pv` included. Equal on every owner device for equal content.
    public var contentHash: String { fields[ShareKey.contentHash]?.string ?? "" }
    /// Which install wrote it (`ShareProjector.writer`).
    public var writer: String { fields[ShareKey.writer]?.string ?? "" }
    public var pv: Int64 { fields[ShareKey.pv]?.int ?? 0 }

    /// The record with `content` (keys of the type only; a missing key becomes `.null`), `sv`, `pv`, its hash and
    /// `writer`. A key the type does not have is a programming error.
    public static func make(_ name: ShareRecordName, content: [String: ShareValue], writer: String,
                            projectorVersion: Int64 = projectorVersion) -> ShareCopyRecord {
        let keys = name.type.contentKeys
        precondition(Set(content.keys).isSubset(of: keys), "unknown key for \(name.type.rawValue)")
        var fields: [String: ShareValue] = [:]
        for key in keys { fields[key] = content[key] ?? .null }
        fields[ShareKey.sv] = .int(schemaVersion)
        fields[ShareKey.pv] = .int(projectorVersion)
        fields[ShareKey.contentHash] = .string(hash(fields))
        fields[ShareKey.writer] = .string(writer)
        return ShareCopyRecord(name: name, fields: fields)
    }

    /// SHA-256 over `{key: SyncValue}` JSON with sorted keys, leaving out `contentHash`, `writer`, files and the `audio`
    /// key whatever it holds (a pointer's null too), as the recipient's check does (`computedHash`).
    static func hash(_ fields: [String: ShareValue]) -> String {
        var canonical: [String: SyncValue] = [:]
        for (key, value) in fields where key != ShareKey.contentHash && key != ShareKey.writer && key != ShareKey.audio {
            if let v = value.canonical { canonical[key] = v }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Encoding `[String: SyncValue]` cannot fail: every case encodes plain strings and numbers.
        let data = (try? encoder.encode(canonical)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// One speaker of a shared copy (`sharing.md` "What a copy carries"): `speakers` is JSON `[SharedSpeaker]`. The name
/// is the saved voice's name or the name kept after Forget; an unnamed or suggested speaker has none (never
/// "Speaker N", so the projection is locale-free). Voices, scores and samples are never sent.
public struct SharedSpeaker: Codable, Sendable, Equatable {
    public var key: String
    public var ordinal: Int
    public var colourSlot: Int
    public var name: String?
    /// Recognised automatically (auto-labelled), so the recipient can show it as a guess.
    public var auto: Bool

    public init(key: String, ordinal: Int, colourSlot: Int, name: String?, auto: Bool) {
        self.key = key; self.ordinal = ordinal; self.colourSlot = colourSlot; self.name = name; self.auto = auto
    }

    /// The name lines and chips print: the sent name, else the fixed English "Speaker N", as the owner's summary
    /// inputs print an unnamed speaker.
    public var printedName: String { name ?? "Speaker \(ordinal)" }
}

/// What a shared copy carries and how both sides read it: the speakers list, the owner's summary as sent, and the
/// summary inputs a recipient builds from a copy (`summaries.md` "Inputs").
public enum ShareCopyContent {
    /// A recording's speakers as a copy carries them: one per key, from the speaker with the smallest id when several
    /// share a key (as `Recording.speakersByID` and `SummaryInputs.names`), in ordinal order (then key), so the list
    /// and its hash never depend on the store's order.
    public static func speakers(of r: Recording) -> [SharedSpeaker] {
        var seen = Set<String>()
        var out: [SharedSpeaker] = []
        for s in r.speakersByID where seen.insert(s.key).inserted {
            let name: String?
            switch s.label {
            case .named, .autoLabelled: name = s.profile?.name ?? s.nameSnapshot
            case .unnamed, .suggested: name = nil
            }
            out.append(SharedSpeaker(key: s.key, ordinal: s.ordinal, colourSlot: s.colourSlot, name: name,
                                     auto: s.label == .autoLabelled))
        }
        return out.sorted { ($0.ordinal, $0.key) < ($1.ordinal, $1.key) }
    }

    /// The `speakers` field: JSON with sorted keys, no pretty print (a nil name is left out).
    public static func encodeSpeakers(_ speakers: [SharedSpeaker]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(speakers)) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// The speakers a `speakers` field holds; nil for none or text that does not decode.
    public static func decodeSpeakers(_ json: String?) -> [SharedSpeaker]? {
        guard let json else { return nil }
        return try? JSONDecoder().decode([SharedSpeaker].self, from: Data(json.utf8))
    }

    /// The owner's summary bytes as a copy carries them: `by.device` removed (the derived device id is not sent to
    /// other people), everything else kept, re-encoded with sorted keys. Generic JSON, so a summary of any format
    /// version goes. nil for none, or bytes that are not a JSON object (nothing the recipient could read).
    public static func sentSummary(_ data: Data?) -> Data? {
        guard let data, var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if var by = object["by"] as? [String: Any] {
            by.removeValue(forKey: "device")
            object["by"] = by
        }
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    /// The device a sent summary reads with: none was sent, so the zero UUID (never a real derived id, which is a
    /// version 8 UUID).
    public static let unknownDevice = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// Reads a summary as a copy carries it (`sentSummary`): the zero device put back where `by.device` was taken
    /// out, then `RecordingSummary.read`, so a newer format still reads as `.newer` and bytes that do not decode as
    /// `.unreadable`.
    public static func readSentSummary(_ data: Data?) -> StoredSummary {
        guard let data else { return .none }
        guard var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .unreadable }
        if var by = object["by"] as? [String: Any], by["device"] == nil {
            by["device"] = unknownDevice.uuidString
            object["by"] = by
        }
        return RecordingSummary.read((try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? data)
    }

    /// The summary inputs of a copy: its transcript named by the sent speakers, the speaker that names a key as the
    /// owner's inputs name it (`SharedSpeaker.printedName`), and the sent language. Equal to the owner's
    /// `SummaryInputs.make(recording)` for the same recording, so the hash means the same on both sides.
    public static func summaryInput(transcriptData: Data?, language: String?, speakers: [SharedSpeaker]) -> SummaryInput {
        var names: [String: String] = [:]
        for s in speakers where names[s.key] == nil { names[s.key] = s.printedName }
        return SummaryInputs.make(transcriptData.flatMap { try? TranscriptDocument.decode($0) }, language: language,
                                  names: names)
    }
}
