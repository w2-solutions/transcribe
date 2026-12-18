import CryptoKit
import Foundation
import TranscribeCore

/// The record mapping (§8.2): which fields each record type carries, grouped into the units that merge together.
///
/// Every record also carries `sv` (the record schema version), which belongs to no group. A group's hash is the
/// SHA-256 of the JSON of its `[field: SyncValue]`, encoded with sorted keys. A field missing from a record hashes
/// as `.null`, so an older record without a new optional field compares equal to one that has it as nil.
///
/// A field added after a type's hashes were first agreed with the server (`addedFields`) is left out of its group's
/// values, and so out of its hash, while it is null or an empty list. So every record that does not use it (all of
/// them, right after the upgrade) hashes exactly as the base hashes an older build agreed, and the upgrade queues
/// nothing. A value changes the hash as any field does. Two rules make that hold for a new group as well as for a
/// field added to an existing one (V6 `tags`):
///
/// - An empty list counts as missing. On the wire an empty list and a missing field are the same (CloudKit stores
///   neither, and `CKRecordCodec` reads both back as an empty list), so a record an older build wrote hashes alike
///   whether it was decoded by the codec or kept by `FakeCloud` without the field. (A field that must be able to say
///   "empty" says it with a value: a recording with no tags sends `noTagsMarker`.)
/// - A group whose every field is an added field, all missing, is left out of the hashes, so a type that gains a group
///   keeps the exact hash map of older builds until the group is used. `MergePolicy` compares groups as optionals, so
///   a group missing on a side merges like any other value.
public enum SyncSchema {
    /// The record schema version this build writes and understands. A fetched record with a higher `sv` pauses sync.
    public static let version: Int64 = 1
    public static let versionField = "sv"

    public enum Group {
        // Recording
        public static let meta = "meta", title = "title", fav = "fav", folder = "folder", result = "result"
        /// V6: the recording's tags (`tagIDs`); `folder` (the legacy `folderID`) is kept as its primary tag. V11: a
        /// saved voice's tags too (`voice-tags.md`).
        public static let tags = "tags"
        /// V8: the recording's summary (`summaryData`: the JSON of the summary, its title and its provenance as one
        /// value, so one device's title never pairs with another's summary).
        public static let summary = "summary"
        // Speaker
        public static let ident = "ident", stats = "stats", label = "label", rejected = "rejected"
        // VoiceProfile (meta is shared)
        public static let name = "name", me = "me", auto = "auto", colour = "colour", model = "model"
        // VoiceSample, VoiceNegative, VoiceGroupLabel, DictationWord, Device, ReceivedSummary
        public static let body = "body"
        // SharePerson (name and meta are shared): the name the person sees
        public static let sender = "sender"
        // ShareRule (meta is shared)
        public static let tagKey = "tagKey", level = "level"
        // V11 (`schema-v11.md`). Recording: the one space it is in and who chose it.
        public static let space = "space"
        // V11. Speaker: Discard Voice.
        public static let discard = "discard"
        // V11. Folder (a tag or a space): its kind, its place among the spaces and its rules, each merging apart.
        public static let kind = "kind", spaceOrder = "spaceOrder", spaceRules = "spaceRules"
        // V11. SharePerson: the saved voice the person is.
        public static let voice = "voice"
        // V12 (`contact-sync.md`). VoiceProfile: fingerprints of the contact the voice is linked to.
        public static let contact = "contact"
        // V13 (`tag-sections.md`). Recording: its sections. Folder: the tag's description.
        public static let sections = "sections", description = "description"
    }

    /// group → fields, per type.
    public static func groups(_ type: SyncRecordType) -> [String: [String]] {
        switch type {
        case .recording:
            [Group.meta: ["createdAt", "source", "captureChannel", "captureDetail", "language"],
             Group.title: ["title"],
             Group.fav: ["isFavourite"],
             Group.folder: ["folderID"],
             // V6 (2026-11-30): a group of its own, so tagging merges apart from the primary tag that older builds
             // read and write as the recording's folder.
             Group.tags: ["tagIDs"],
             // V8 (2026-12-03): one field, one merge unit; the first summary to reach iCloud is kept (`MergePolicy`).
             Group.summary: ["summary"],
             // V11 (`schema-v11.md`): the recording's space and whether the user chose it, one merge unit (a space set
             // by hand and its flag never pair with another device's filing).
             Group.space: ["spaceID", "spaceSetByHand"],
             // V13 (`tag-sections.md`): the sections as one value, a group of their own.
             Group.sections: ["sections"],
             Group.result: ["duration", "noSpeech", "marks", "peaks", "asrModelID", "embeddingModelKey", "transcript"]]
        case .speaker:
            [Group.ident: ["recordingID", "key", "ordinal", "colourSlot", "cleanSeconds", "vector", "embeddingModelKey",
                           "vectorCoherence"],
             // `captureSource` (V5, Mac audio) is here because "Same as" changes it together with the turn counts.
             Group.stats: ["turnCount", "totalSeconds", "captureSource"],
             Group.label: ["label", "profileID", "suggestedProfileID", "nameSnapshot", "matchScore", "matchMargin"],
             Group.rejected: ["rejectedProfileIDs"],
             // V11 (`schema-v11.md`): Discard Voice, a group of its own so it merges apart from naming.
             Group.discard: ["discardedAt"]]
        case .profile:
            [Group.name: ["name", "namedAt"],
             Group.me: ["isMe"],
             Group.auto: ["autoLabel"],
             Group.colour: ["colourSlot"],
             Group.meta: ["createdAt"],
             Group.model: ["embeddingModelKey"],
             // V11 (2026-12-11, `voice-tags.md`): the voice's tags, a group of their own as a recording's are, so
             // tagging merges apart from everything an older build writes.
             Group.tags: ["tagIDs"],
             // V12 (2026-12-18, `contact-sync.md`): the linked contact's fingerprints, a group of their own, so a link
             // made on one device merges apart from naming and tagging on another.
             Group.contact: ["contactKeys"]]
        case .sample:
            [Group.body: ["profileID", "vector", "embeddingModelKey", "origin", "addedAt", "speechSeconds",
                          "sourceRecordingID", "sourceSpeakerID", "clipStart", "clipEnd", "quote", "captureChannel",
                          "captureInput"]]
        case .negative:
            [Group.body: ["profileID", "vector", "embeddingModelKey", "addedAt", "speechSeconds", "sourceRecordingID",
                          "sourceSpeakerID", "captureChannel", "captureInput"]]
        case .folder:
            // V11 (`schema-v11.md`): a space's kind, order and rules, each a group of its own, so reordering spaces on
            // one device and changing a space's rules on another never undo each other.
            // V13 (`tag-sections.md`): the tag's description, a group of its own.
            [Group.name: ["name"], Group.meta: ["createdAt"], Group.kind: ["kind"], Group.spaceOrder: ["spaceOrder"],
             Group.spaceRules: ["spaceRules"], Group.description: ["description"]]
        case .groupLabel:
            // One group: a Save writes the text, the date and the anchor together, so they never merge apart.
            [Group.body: ["profileID", "text", "createdAt", "editedAt", "embeddingModelKey", "captureChannel", "anchor",
                          "anchorDimension"]]
        case .dictationWord:
            // One group: when both devices changed a word, `MergePolicy` merges it whole (aliases united, the newer
            // spelling kept). `aliasLearnedAt` holds each alias's learned time in milliseconds, index for index.
            [Group.body: ["key", "text", "createdAt", "editedAt", "aliases", "aliasLearnedAt"]]
        case .device:
            // V8 (2026-12-03). One group: only the device itself writes its record (`SyncEntity.isSyncable`), so its
            // fields never merge apart. `activeAt` and `createdAt` are milliseconds, as every date. V10 (2026-12-10,
            // model providers): `models` (the device's report) and `choices` (its copy of the shared choices), both
            // the stored JSON bytes.
            [Group.body: ["kind", "appVersion", "summarizer", "summaryModel", "activeAt", "createdAt", "models", "choices"]]
        case .sharePerson:
            // V9 (2026-12-03). The owner's label for the person and the owner's name as the person sees it change
            // apart, so they merge apart.
            // V11 (`schema-v11.md`): the saved voice the person is, a plain id, a group of its own.
            [Group.name: ["label"], Group.sender: ["senderName"], Group.meta: ["createdAt"], Group.voice: ["voiceProfileID"]]
        case .shareRule:
            // V9. Person, target and creation never change after the create; the tag's name key follows renames and
            // merges, and the level changes on its own.
            [Group.meta: ["personID", "targetKind", "targetID", "createdAt"], Group.tagKey: ["tagNameKey"],
             Group.level: ["level"]]
        case .receivedSummary:
            // V9. One value, as a recording's summary: changed on two of the recipient's devices, the first in iCloud
            // is kept (`MergePolicy`).
            [Group.body: ["ownerKey", "recordingID", "summary", "madeAt"]]
        case .audio:
            // Write-once: the marker never changes after its create.
            AudioMarker.groups
        }
    }

    /// A recording's or a saved voice's (V11) `tagIDs` after its last tag was removed: one element that is not an id. A missing field means
    /// unknown (a record an older build wrote, or a device that never wrote the recording's tags), so a clear has to
    /// be a value of its own to reach the other devices, and it must never look like "missing" (an empty list reads
    /// as missing: CloudKit stores none, and the codec decodes an absent list as empty). Readers drop it with every
    /// other string that is not a UUID, so it reads as no tags.
    public static let noTagsMarker = "none"

    /// V11 (`schema-v11.md`): a plain id field cleared after it was written, all zeros: a recording taken out of its
    /// space (`Recording.spaceID` on the wire while `spaceSetByHand` is written) and a person unlinked from a voice
    /// (`SharePerson.voiceProfileID`, stored so too: `SharePerson.unlinkedVoice`). A nil added field is never sent, so a
    /// clear has to be a value; it names no record.
    public static let clearedID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// Fields added to an existing group after its hashes were agreed (see the type's doc): omitted while null.
    public static func addedFields(_ type: SyncRecordType) -> Set<String> {
        switch type {
        case .recording: ["tagIDs", "summary", "spaceID", "spaceSetByHand", "sections"]   // V6, V8, V11, V13
        case .speaker: ["captureSource", "discardedAt"]   // V5 (2026-11-26), V11
        case .device: ["models", "choices"]   // V10 (2026-12-10)
        case .profile: ["tagIDs", "contactKeys"]   // V11 (2026-12-11), V12 (2026-12-18)
        case .folder: ["kind", "spaceOrder", "spaceRules", "description"]   // V11 (2026-12-16), V13
        case .sharePerson: ["voiceProfileID"]   // V11 (2026-12-16)
        default: []
        }
    }

    /// Group names of a type, sorted (a stable order for merges and tests).
    public static func groupNames(_ type: SyncRecordType) -> [String] { groups(type).keys.sorted() }

    /// Link fields: a plain id string naming another record. A target that has not arrived is kept in
    /// `SyncRecordState.unresolvedLinks` and still projected, so a missing link is never uploaded as cleared.
    public static func linkFields(_ type: SyncRecordType) -> [String: SyncRecordType] {
        switch type {
        case .recording: ["folderID": .folder]
        case .speaker: ["recordingID": .recording, "profileID": .profile]
        case .sample, .negative, .groupLabel: ["profileID": .profile]
        // V9: rules name their person and target by plain id, never by link (`sharing.md` "Plain ids, never links").
        case .profile, .folder, .dictationWord, .device, .sharePerson, .shareRule, .receivedSummary: [:]
        case .audio: [:]   // the record name carries the recording id
        }
    }

    /// The record's schema version (`sv`), 1 when absent.
    public static func recordVersion(_ record: SyncRecord) -> Int64 {
        if case .int(let v)? = record.fields[versionField] { return v }
        return 1
    }

    /// The values of one group (missing fields read as `.null`; an `addedFields` field that is null or an empty list
    /// is left out).
    public static func values(_ fields: [String: SyncValue], group: String, type: SyncRecordType) -> [String: SyncValue] {
        var out: [String: SyncValue] = [:]
        let added = addedFields(type)
        for f in groups(type)[group] ?? [] {
            let value = fields[f] ?? .null
            if added.contains(f), isMissing(value) { continue }
            out[f] = value
        }
        return out
    }

    /// An added field's value that counts as absent: null, or an empty list (absent on the wire too).
    static func isMissing(_ value: SyncValue) -> Bool {
        switch value {
        case .null: true
        case .strings(let a): a.isEmpty
        case .doubles(let a): a.isEmpty
        default: false
        }
    }

    /// [group: hex sha256] for a record's fields. A group made only of added fields, all missing, has no entry (see the
    /// type's doc); every other group always has one.
    public static func hashes(_ fields: [String: SyncValue], type: SyncRecordType) -> [String: String] {
        var out: [String: String] = [:]
        let added = addedFields(type)
        for (g, members) in groups(type) {
            let v = values(fields, group: g, type: type)
            if v.isEmpty, members.allSatisfy(added.contains) { continue }
            out[g] = hash(v)
        }
        return out
    }

    public static func hashes(_ record: SyncRecord) -> [String: String] { hashes(record.fields, type: record.id.type) }

    static func hash(_ values: [String: SyncValue]) -> String {
        hex(SHA256.hash(data: canonicalJSON(values)))
    }

    private static let hexDigits = Array("0123456789abcdef".utf8)

    static func hex<D: Sequence>(_ bytes: D) -> String where D.Element == UInt8 {
        var out: [UInt8] = []
        out.reserveCapacity(64)
        for b in bytes { out.append(hexDigits[Int(b >> 4)]); out.append(hexDigits[Int(b & 0xF)]) }
        return String(decoding: out, as: UTF8.self)
    }

    /// The JSON of a group's values with sorted keys, written by hand so hashing is fast and its bytes never depend on
    /// an encoder's formatting choices. It is the same document `SyncValue`'s `Codable` form describes: each value is a
    /// one-key object (`{"s":…}`, `{"d":"<bit pattern hex>"}`, …), strings escaped as JSON requires.
    static func canonicalJSON(_ values: [String: SyncValue]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(256)
        out.append(UInt8(ascii: "{"))
        for (i, key) in values.keys.sorted().enumerated() {
            if i > 0 { out.append(UInt8(ascii: ",")) }
            writeString(key, into: &out)
            out.append(UInt8(ascii: ":"))
            writeValue(values[key]!, into: &out)
        }
        out.append(UInt8(ascii: "}"))
        return out
    }

    private static func writeValue(_ v: SyncValue, into out: inout [UInt8]) {
        // Tags, digits, hex and base64 never need escaping, so they are appended as they are.
        func open(_ tag: StaticString) {
            out.append(UInt8(ascii: "{"))
            out.append(UInt8(ascii: "\""))
            out.append(contentsOf: UnsafeBufferPointer(start: tag.utf8Start, count: tag.utf8CodeUnitCount))
            out.append(UInt8(ascii: "\""))
            out.append(UInt8(ascii: ":"))
        }
        func plain(_ s: String) {
            out.append(UInt8(ascii: "\""))
            out.append(contentsOf: s.utf8)
            out.append(UInt8(ascii: "\""))
        }
        switch v {
        case .null: open("n"); out.append(contentsOf: "true".utf8)
        case .string(let s): open("s"); writeString(s, into: &out)
        case .int(let i): open("i"); out.append(contentsOf: String(i).utf8)
        case .double(let d): open("d"); plain(String(d.bitPattern, radix: 16))
        case .dateMillis(let t): open("t"); out.append(contentsOf: String(t).utf8)
        case .bytes(let d): open("b"); plain(d.base64EncodedString())
        case .strings(let a):
            open("ss")
            out.append(UInt8(ascii: "["))
            for (i, s) in a.enumerated() {
                if i > 0 { out.append(UInt8(ascii: ",")) }
                writeString(s, into: &out)
            }
            out.append(UInt8(ascii: "]"))
        case .doubles(let a):
            open("ds")
            out.append(UInt8(ascii: "["))
            for (i, d) in a.enumerated() {
                if i > 0 { out.append(UInt8(ascii: ",")) }
                plain(String(d.bitPattern, radix: 16))
            }
            out.append(UInt8(ascii: "]"))
        case .asset(let d): open("a"); plain(d.base64EncodedString())
        }
        out.append(UInt8(ascii: "}"))
    }

    private static func writeString(_ s: String, into out: inout [UInt8]) {
        out.append(UInt8(ascii: "\""))
        let utf8 = s.utf8
        if !utf8.contains(where: { $0 < 0x20 || $0 == UInt8(ascii: "\"") || $0 == UInt8(ascii: "\\") }) {
            out.append(contentsOf: utf8)
        } else {
            for b in utf8 {
                switch b {
                case UInt8(ascii: "\""): out.append(UInt8(ascii: "\\")); out.append(UInt8(ascii: "\""))
                case UInt8(ascii: "\\"): out.append(UInt8(ascii: "\\")); out.append(UInt8(ascii: "\\"))
                case 0..<0x20:
                    out.append(contentsOf: "\\u00".utf8)
                    out.append(hexDigits[Int(b >> 4)])
                    out.append(hexDigits[Int(b & 0xF)])
                default: out.append(b)
                }
            }
        }
        out.append(UInt8(ascii: "\""))
    }

    static func sortedJSON<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(value)) ?? Data("{}".utf8)
    }
}

// MARK: - Canonical conversions

extension SyncValue {
    static func date(_ d: Date) -> SyncValue { .dateMillis(millis(d)) }
    static func date(_ d: Date?) -> SyncValue { d.map(date) ?? .null }
    static func bool(_ b: Bool) -> SyncValue { .int(b ? 1 : 0) }
    static func int(_ i: Int) -> SyncValue { .int(Int64(i)) }
    static func string(_ s: String?) -> SyncValue { s.map(SyncValue.string) ?? .null }
    static func double(_ d: Double?) -> SyncValue { d.map(SyncValue.double) ?? .null }
    static func uuid(_ u: UUID?) -> SyncValue { u.map { .string($0.uuidString) } ?? .null }
    static func bytes(_ d: Data?) -> SyncValue { d.map(SyncValue.bytes) ?? .null }
    /// A set of ids, sorted so that order never counts as a change.
    static func uuids(_ ids: [UUID]) -> SyncValue { .strings(Array(Set(ids.map(\.uuidString))).sorted()) }
    /// A recording's written tag list: its primary tag first (when it is in the list), then the others sorted, or
    /// `SyncSchema.noTagsMarker` when it has none. A saved voice's list (V11) has no primary: sorted, or the marker.
    ///
    /// The primary is in the list's value so that a V6 device that changes only the primary (the same set, another
    /// folder: a legacy "Move to folder" whose result matches another device's) also changes the `tags` group. Then
    /// "the folder changed and the list did not" can only be an older build's folder move, which is what
    /// `RemoteApplier.reconcileTags` translates. Every V5 base lacks the group (the list was never written), so this
    /// changes no hash an older build agreed.
    static func tagList(_ ids: [UUID], primary: UUID? = nil) -> SyncValue {
        guard !ids.isEmpty else { return .strings([SyncSchema.noTagsMarker]) }
        var sorted = Array(Set(ids.map(\.uuidString))).sorted()
        guard let first = primary?.uuidString, let i = sorted.firstIndex(of: first) else { return .strings(sorted) }
        sorted.remove(at: i)
        return .strings([first] + sorted)
    }
    static func floats(_ values: [Float]) -> SyncValue { .bytes(packFloats(values)) }

    /// Milliseconds since 1970, rounded to the nearest millisecond (so `Date(ms)` round-trips exactly).
    static func millis(_ d: Date) -> Int64 { SyncMillis.millis(d) }
    static func dateFrom(millis: Int64) -> Date { SyncMillis.date(millis: millis) }

    static func packFloats(_ values: [Float]) -> Data {
        var data = Data(capacity: values.count * 4)
        for v in values { withUnsafeBytes(of: v.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    static func unpackFloats(_ data: Data) -> [Float] {
        let bytes = [UInt8](data)
        var out: [Float] = []
        out.reserveCapacity(bytes.count / 4)
        var i = 0
        while i + 3 < bytes.count {
            let bits = UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
            out.append(Float(bitPattern: bits)); i += 4
        }
        return out
    }

    // Readers: `.null` (or a mismatched case) reads as nil.
    var stringValue: String? { if case .string(let s) = self { s } else { nil } }
    var intValue: Int64? { if case .int(let i) = self { i } else { nil } }
    var doubleValue: Double? { if case .double(let d) = self { d } else { nil } }
    var dateValue: Date? { if case .dateMillis(let ms) = self { Self.dateFrom(millis: ms) } else { nil } }
    var bytesValue: Data? { if case .bytes(let d) = self { d } else { nil } }
    var assetValue: Data? { if case .asset(let d) = self { d } else { nil } }
    var stringsValue: [String]? { if case .strings(let s) = self { s } else { nil } }
    var doublesValue: [Double]? { if case .doubles(let d) = self { d } else { nil } }
    var boolValue: Bool? { intValue.map { $0 != 0 } }
    var uuidValue: UUID? { stringValue.flatMap(UUID.init(uuidString:)) }
}
