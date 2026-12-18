import Foundation
import SwiftData
import TranscribeCore

/// One local entity of a synced type.
@MainActor
enum SyncEntity {
    case recording(Recording), speaker(RecordingSpeaker), profile(VoiceProfile), sample(VoiceSample)
    case negative(VoiceNegative), folder(Folder), groupLabel(VoiceGroupLabel), dictationWord(DictationWord)
    /// A device of the library (V8). `isLocal`: it is this device's own row (`RecordProjector.localDeviceID`).
    /// `account` (V10): the account the store syncs with (`SyncAccountState.accountHash`), so this device's own row
    /// sends its `choices` only while they belong to that account (`LibraryDevice.choicesAccount`; nil sends none).
    case device(LibraryDevice, isLocal: Bool, account: String? = nil)
    /// Sharing (V9): a person, a share rule, and the recipient's own summary of a shared recording.
    case sharePerson(SharePerson), shareRule(ShareRule), receivedSummary(ReceivedSummary)

    var recordID: SyncRecordID {
        switch self {
        case .recording(let r): SyncRecordID(type: .recording, entityID: r.id)
        case .speaker(let s): SyncRecordID(type: .speaker, entityID: s.id)
        case .profile(let p): SyncRecordID(type: .profile, entityID: p.id)
        case .sample(let s): SyncRecordID(type: .sample, entityID: s.id)
        case .negative(let n): SyncRecordID(type: .negative, entityID: n.id)
        case .folder(let f): SyncRecordID(type: .folder, entityID: f.id)
        case .groupLabel(let l): SyncRecordID(type: .groupLabel, entityID: l.id)
        case .dictationWord(let w): SyncRecordID(type: .dictationWord, entityID: w.id)
        case .device(let d, _, _): SyncRecordID(type: .device, entityID: d.id)
        case .sharePerson(let p): SyncRecordID(type: .sharePerson, entityID: p.id)
        case .shareRule(let r): SyncRecordID(type: .shareRule, entityID: r.id)
        case .receivedSummary(let r): SyncRecordID(type: .receivedSummary, entityID: r.id)
        }
    }

    var model: any PersistentModel {
        switch self {
        case .recording(let m): m
        case .speaker(let m): m
        case .profile(let m): m
        case .sample(let m): m
        case .negative(let m): m
        case .folder(let m): m
        case .groupLabel(let m): m
        case .dictationWord(let m): m
        case .device(let m, _, _): m
        case .sharePerson(let m): m
        case .shareRule(let m): m
        case .receivedSummary(let m): m
        }
    }

    /// The recording this entity belongs to (a recording is its own).
    var owningRecording: Recording? {
        switch self {
        case .recording(let r): r
        case .speaker(let s): s.recording
        default: nil
        }
    }

    /// Syncable rule (§8.2): a recording only at `.ready`, a speaker only when its recording is, a device only when it is
    /// this device's own row (V8: another device's row arrives by fetch and is never sent, so a full scan after
    /// `clearSyncState` never uploads a stale copy over that device's live record). Every profile, sample, negative,
    /// folder, group label, dictation word, person, share rule and received summary is syncable. Rows that are not syncable are frozen: nothing is sent for them.
    var isSyncable: Bool {
        switch self {
        case .recording(let r): r.stage == .ready
        case .speaker(let s): s.recording?.stage == .ready
        case .device(_, let isLocal, _): isLocal
        default: true
        }
    }

    /// The entity's recording is going through local processing (below `.ready`). Remote changes to it wait.
    var isProcessingLocally: Bool {
        guard let r = owningRecording else { return false }
        return r.stage < .ready
    }
}

/// Reads entities into canonical records (§8.2) and looks them up by record id.
@MainActor
struct RecordProjector {
    let context: ModelContext
    /// This device's `LibraryDevice` id (`LibraryStore.deviceRecordID`): the one device row that syncs from here. nil
    /// (no install id, or a projector that only reads) makes every device row not syncable.
    var localDeviceID: UUID?
    /// The account sync is joining while the account row has none yet (`LibraryStore.joiningAccountHash`).
    var joiningAccount: String?

    init(context: ModelContext, localDeviceID: UUID? = nil, joiningAccount: String? = nil) {
        self.context = context
        self.localDeviceID = localDeviceID
        self.joiningAccount = joiningAccount
    }

    private func device(_ d: LibraryDevice, account: String?) -> SyncEntity {
        .device(d, isLocal: localDeviceID != nil && d.id == localDeviceID, account: account)
    }

    /// The account the store syncs with (`SyncAccountState.accountHash`), or the one it is joining; nil when it has
    /// none.
    private func accountHash() -> String? {
        SyncCoordinator.accountRow(context, create: false)?.accountHash ?? joiningAccount
    }

    // MARK: Lookup

    func entity(_ id: SyncRecordID) -> SyncEntity? {
        let uuid = id.entityID
        switch id.type {
        case .recording:
            return first(FetchDescriptor<Recording>(predicate: #Predicate { $0.id == uuid })).map(SyncEntity.recording)
        case .speaker:
            return first(FetchDescriptor<RecordingSpeaker>(predicate: #Predicate { $0.id == uuid })).map(SyncEntity.speaker)
        case .profile:
            return first(FetchDescriptor<VoiceProfile>(predicate: #Predicate { $0.id == uuid })).map(SyncEntity.profile)
        case .sample:
            return first(FetchDescriptor<VoiceSample>(predicate: #Predicate { $0.id == uuid })).map(SyncEntity.sample)
        case .negative:
            return first(FetchDescriptor<VoiceNegative>(predicate: #Predicate { $0.id == uuid })).map(SyncEntity.negative)
        case .folder:
            return first(FetchDescriptor<Folder>(predicate: #Predicate { $0.id == uuid })).map(SyncEntity.folder)
        case .groupLabel:
            return first(FetchDescriptor<VoiceGroupLabel>(predicate: #Predicate { $0.id == uuid })).map(SyncEntity.groupLabel)
        case .dictationWord:
            return first(FetchDescriptor<DictationWord>(predicate: #Predicate { $0.id == uuid })).map(SyncEntity.dictationWord)
        case .device:
            return first(FetchDescriptor<LibraryDevice>(predicate: #Predicate { $0.id == uuid }))
                .map { device($0, account: accountHash()) }
        case .sharePerson:
            return first(FetchDescriptor<SharePerson>(predicate: #Predicate { $0.id == uuid })).map(SyncEntity.sharePerson)
        case .shareRule:
            return first(FetchDescriptor<ShareRule>(predicate: #Predicate { $0.id == uuid })).map(SyncEntity.shareRule)
        case .receivedSummary:
            return first(FetchDescriptor<ReceivedSummary>(predicate: #Predicate { $0.id == uuid })).map(SyncEntity.receivedSummary)
        case .audio:
            return nil   // an audio marker has no entity (AudioSync keeps its own rows)
        }
    }

    private func first<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) -> T? {
        var d = descriptor
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }

    /// Every entity of a type.
    func all(_ type: SyncRecordType) throws -> [SyncEntity] {
        switch type {
        case .recording: try context.fetch(FetchDescriptor<Recording>()).map(SyncEntity.recording)
        case .speaker: try context.fetch(FetchDescriptor<RecordingSpeaker>()).map(SyncEntity.speaker)
        case .profile: try context.fetch(FetchDescriptor<VoiceProfile>()).map(SyncEntity.profile)
        case .sample: try context.fetch(FetchDescriptor<VoiceSample>()).map(SyncEntity.sample)
        case .negative: try context.fetch(FetchDescriptor<VoiceNegative>()).map(SyncEntity.negative)
        case .folder: try context.fetch(FetchDescriptor<Folder>()).map(SyncEntity.folder)
        case .groupLabel: try context.fetch(FetchDescriptor<VoiceGroupLabel>()).map(SyncEntity.groupLabel)
        case .dictationWord: try context.fetch(FetchDescriptor<DictationWord>()).map(SyncEntity.dictationWord)
        case .device: try context.fetch(FetchDescriptor<LibraryDevice>()).map { [account = accountHash()] in device($0, account: account) }
        case .sharePerson: try context.fetch(FetchDescriptor<SharePerson>()).map(SyncEntity.sharePerson)
        case .shareRule: try context.fetch(FetchDescriptor<ShareRule>()).map(SyncEntity.shareRule)
        case .receivedSummary: try context.fetch(FetchDescriptor<ReceivedSummary>()).map(SyncEntity.receivedSummary)
        case .audio: []
        }
    }

    /// The ids of every entity of a type.
    func allIDs(_ type: SyncRecordType) throws -> Set<UUID> {
        switch type {
        case .recording: Set(try context.fetch(FetchDescriptor<Recording>()).map(\.id))
        case .speaker: Set(try context.fetch(FetchDescriptor<RecordingSpeaker>()).map(\.id))
        case .profile: Set(try context.fetch(FetchDescriptor<VoiceProfile>()).map(\.id))
        case .sample: Set(try context.fetch(FetchDescriptor<VoiceSample>()).map(\.id))
        case .negative: Set(try context.fetch(FetchDescriptor<VoiceNegative>()).map(\.id))
        case .folder: Set(try context.fetch(FetchDescriptor<Folder>()).map(\.id))
        case .groupLabel: Set(try context.fetch(FetchDescriptor<VoiceGroupLabel>()).map(\.id))
        case .dictationWord: Set(try context.fetch(FetchDescriptor<DictationWord>()).map(\.id))
        case .device: Set(try context.fetch(FetchDescriptor<LibraryDevice>()).map(\.id))
        case .sharePerson: Set(try context.fetch(FetchDescriptor<SharePerson>()).map(\.id))
        case .shareRule: Set(try context.fetch(FetchDescriptor<ShareRule>()).map(\.id))
        case .receivedSummary: Set(try context.fetch(FetchDescriptor<ReceivedSummary>()).map(\.id))
        case .audio: []
        }
    }

    /// Maps a saved model to its entity, for the `didSave` fast path. Sync bookkeeping models map to nil. Only the
    /// entity's record id is read (the flush looks the entity up again with the projector), so a device row is mapped
    /// as not local here.
    static func entity(for model: any PersistentModel) -> SyncEntity? {
        switch model {
        case let r as Recording: .recording(r)
        case let s as RecordingSpeaker: .speaker(s)
        case let p as VoiceProfile: .profile(p)
        case let s as VoiceSample: .sample(s)
        case let n as VoiceNegative: .negative(n)
        case let f as Folder: .folder(f)
        case let l as VoiceGroupLabel: .groupLabel(l)
        case let w as DictationWord: .dictationWord(w)
        case let d as LibraryDevice: .device(d, isLocal: false)
        case let p as SharePerson: .sharePerson(p)
        case let r as ShareRule: .shareRule(r)
        case let r as ReceivedSummary: .receivedSummary(r)
        default: nil
        }
    }

    /// The record type of a SwiftData entity name (`PersistentIdentifier.entityName`).
    static func type(entityName: String) -> SyncRecordType? {
        switch entityName {
        case "Recording": .recording
        case "RecordingSpeaker": .speaker
        case "VoiceProfile": .profile
        case "VoiceSample": .sample
        case "VoiceNegative": .negative
        case "Folder": .folder
        case "VoiceGroupLabel": .groupLabel
        case "DictationWord": .dictationWord
        case "LibraryDevice": .device
        case "SharePerson": .sharePerson
        case "ShareRule": .shareRule
        case "ReceivedSummary": .receivedSummary
        default: nil
        }
    }

    // MARK: Projection

    /// The canonical record for an entity. `unresolved` ([field: uuidString]) stands in for a link whose target has
    /// not arrived, so a missing link is reported by its id and never as cleared.
    static func record(_ e: SyncEntity, unresolved: [String: String] = [:], systemFields: Data? = nil) -> SyncRecord {
        SyncRecord(id: e.recordID, fields: fields(e, unresolved: unresolved), systemFields: systemFields)
    }

    static func hashes(_ e: SyncEntity, unresolved: [String: String] = [:]) -> [String: String] {
        SyncSchema.hashes(fields(e, unresolved: unresolved), type: e.recordID.type)
    }

    /// V10 (D29): this device's copy of the choices counts for `account`, the account the store syncs with: it was
    /// written or adopted for that account. nil on either side never counts.
    static func choicesCount(_ d: LibraryDevice, account: String?) -> Bool {
        guard let account, let owner = d.choicesAccount else { return false }
        return owner == account
    }

    static func fields(_ e: SyncEntity, unresolved: [String: String] = [:]) -> [String: SyncValue] {
        func link(_ field: String, _ id: UUID?) -> SyncValue {
            if let id { return .string(id.uuidString) }
            if let pending = unresolved[field] { return .string(pending) }
            return .null
        }
        var f: [String: SyncValue]
        switch e {
        case .recording(let r):
            f = ["createdAt": .date(r.createdAt), "source": .string(r.sourceRaw),
                 "captureChannel": .string(r.captureChannel), "captureDetail": .string(r.captureDetailJSON),
                 "language": .string(r.languageRaw),
                 "title": .string(r.title),
                 "isFavourite": .bool(r.isFavourite),
                 "folderID": link("folderID", r.folder?.id),
                 // V6. nil (never written here: the tags derive from the folder) is unknown: it hashes as missing and
                 // is never sent. An empty list is a real "no tags", sent as `SyncSchema.noTagsMarker`.
                 // The primary tag (the folder, or the id of one that has not arrived) goes first, so a change of the
                 // primary alone changes the group too (`SyncValue.tagList`).
                 "tagIDs": r.tagIDs.map {
                     SyncValue.tagList($0, primary: r.folder?.id ?? unresolved["folderID"].flatMap(UUID.init(uuidString:)))
                 } ?? .null,
                 // V8. The stored JSON exactly as written or received, so applying and projecting again gives the
                 // same hash. nil (no summary, or one this device never fetched) hashes as missing and is never sent.
                 "summary": .bytes(r.summaryData),
                 // V11 (`schema-v11.md`). Both nil (every recording from before V11) hash as missing and are never sent.
                 // Once the group is written (`spaceSetByHand` set), no space is sent as `SyncSchema.clearedID`, so
                 // taking a recording out of its space reaches the other devices.
                 "spaceID": .uuid(r.spaceID ?? (r.spaceSetByHand != nil ? SyncSchema.clearedID : nil)),
                 "spaceSetByHand": r.spaceSetByHand.map { SyncValue.bool($0) } ?? .null,
                 // V13 (`tag-sections.md`). The stored JSON as written or received; nil (never written) hashes as
                 // missing and is never sent. Removing the last section stores a value (`RecordingSections.encoded()`).
                 "sections": .bytes(r.sectionsData),
                 "duration": .double(r.duration), "noSpeech": .bool(r.noSpeech), "marks": .doubles(r.marks),
                 "peaks": .floats(r.peaks), "asrModelID": .string(r.asrModelID),
                 "embeddingModelKey": .string(r.embeddingModelKey),
                 "transcript": r.transcriptData.map(SyncValue.asset) ?? .null]
        case .speaker(let s):
            f = ["recordingID": link("recordingID", s.recording?.id), "key": .string(s.key), "ordinal": .int(s.ordinal),
                 "colourSlot": .int(s.colourSlot), "cleanSeconds": .double(s.cleanSeconds), "vector": .bytes(s.vectorData),
                 "embeddingModelKey": .string(s.embeddingModelKey), "vectorCoherence": .double(s.vectorCoherence),
                 "turnCount": .int(s.turnCount), "totalSeconds": .double(s.totalSeconds),
                 "captureSource": .string(s.captureSource),
                 "label": .string(s.labelRaw), "profileID": link("profileID", s.profile?.id),
                 "suggestedProfileID": .uuid(s.suggestedProfileID), "nameSnapshot": .string(s.nameSnapshot),
                 "matchScore": .double(s.matchScore), "matchMargin": .double(s.matchMargin),
                 "rejectedProfileIDs": .uuids(s.rejectedProfileIDs),
                 // V11. nil (never discarded) hashes as missing and is never sent; an undone discard is a value
                 // (`RecordingSpeaker.discardUndone`).
                 "discardedAt": .date(s.discardedAt)]
        case .profile(let p):
            f = ["name": .string(p.name), "namedAt": .date(p.namedAt), "isMe": .bool(p.isMe), "autoLabel": .bool(p.autoLabel),
                 "colourSlot": .int(p.colourSlot), "createdAt": .date(p.createdAt),
                 "embeddingModelKey": .string(p.embeddingModelKey),
                 // V11. nil (never written) hashes as missing and is never sent, so every voice from before V11 keeps
                 // the hash map a V10 build agreed; an empty list is a real "no tags", sent as the marker.
                 "tagIDs": p.tagIDs.map { SyncValue.tagList($0) } ?? .null,
                 // V12 (`contact-sync.md`). nil (never written) hashes as missing and is never sent; an unlink after a
                 // link is a value, the marker, so it reaches the other devices.
                 "contactKeys": p.contactKeys.map { $0.isEmpty ? SyncValue.strings([SyncSchema.noTagsMarker]) : .strings($0) } ?? .null]
        case .sample(let s):
            f = ["profileID": link("profileID", s.profile?.id), "vector": .bytes(s.vectorData),
                 "embeddingModelKey": .string(s.embeddingModelKey), "origin": .string(s.originRaw),
                 "addedAt": .date(s.addedAt), "speechSeconds": .double(s.speechSeconds),
                 "sourceRecordingID": .uuid(s.sourceRecordingID), "sourceSpeakerID": .uuid(s.sourceSpeakerID),
                 "clipStart": .double(s.clipStart), "clipEnd": .double(s.clipEnd), "quote": .string(s.quote),
                 "captureChannel": .string(s.captureChannel), "captureInput": .string(s.captureInput)]
        case .negative(let n):
            f = ["profileID": link("profileID", n.profile?.id), "vector": .bytes(n.vectorData),
                 "embeddingModelKey": .string(n.embeddingModelKey), "addedAt": .date(n.addedAt),
                 "speechSeconds": .double(n.speechSeconds), "sourceRecordingID": .uuid(n.sourceRecordingID),
                 "sourceSpeakerID": .uuid(n.sourceSpeakerID), "captureChannel": .string(n.captureChannel),
                 "captureInput": .string(n.captureInput)]
        case .folder(let fd):
            // V11 (`schema-v11.md`): the kind, order and rules as stored (an unknown kind and the rules' bytes exactly as
            // written or received, so applying and projecting again gives the server's hash). nil hashes as missing and
            // is never sent, so every tag from before V11 hashes as before.
            f = ["name": .string(fd.name), "createdAt": .date(fd.createdAt), "kind": .string(fd.kindRaw),
                 "spaceOrder": fd.spaceOrder.map { SyncValue.int($0) } ?? .null, "spaceRules": .bytes(fd.spaceRulesData),
                 // V13 (`tag-sections.md`): nil hashes as missing and is never sent; a clear is a value.
                 "description": .bytes(fd.descriptionData)]
        case .groupLabel(let l):
            // The anchor travels as its stored bytes, never decoded and packed again: the resolver compares it with
            // the samples' vectors bit for bit, and a sample's `vector` travels as its stored bytes too.
            f = ["profileID": link("profileID", l.profile?.id), "text": .string(l.text),
                 "createdAt": .date(l.createdAt), "editedAt": .date(l.editedAt),
                 "embeddingModelKey": .string(l.embeddingModelKey), "captureChannel": .string(l.captureChannel),
                 "anchor": .bytes(l.anchorVectorData), "anchorDimension": .int(l.anchorDimension)]
        case .dictationWord(let w):
            // Read through `learnedAliases`, so the two arrays always have one entry per alias.
            let aliases = w.learnedAliases
            f = ["key": .string(w.key), "text": .string(w.text), "createdAt": .date(w.createdAt), "editedAt": .date(w.editedAt),
                 "aliases": .strings(aliases.map(\.text)),
                 "aliasLearnedAt": .doubles(aliases.map { Double(SyncValue.millis($0.learnedAt)) })]
        case .device(let d, let isLocal, let account):
            f = ["kind": .string(d.kind), "appVersion": .string(d.appVersion), "summarizer": .string(d.summarizerRaw),
                 "summaryModel": .string(d.summaryModel), "activeAt": .date(d.activeAt), "createdAt": .date(d.createdAt),
                 // V10. The stored JSON exactly as written or received; nil hashes as missing and is never sent
                 // (`SyncSchema.addedFields`), so a V9 row hashes as before.
                 "models": .bytes(d.modelsData),
                 // V10 (`model-providers.md` D29): another device's row as stored; this device's own only while its copy
                 // belongs to the account the store syncs with. Otherwise left out (missing, never a clear), so one
                 // account's list never reaches another account's devices.
                 "choices": isLocal && !Self.choicesCount(d, account: account) ? .null : .bytes(d.choicesData)]
        case .sharePerson(let p):
            // V11 (`schema-v11.md`): a plain id as stored (`SharePerson.unlinkedVoice` included); nil hashes as missing and
            // is never sent.
            f = ["label": .string(p.label), "senderName": .string(p.senderName), "createdAt": .date(p.createdAt),
                 "voiceProfileID": .uuid(p.voiceProfileID)]
        case .shareRule(let r):
            // Plain ids (never links) and the stored raw kind and level, so a value from a newer build goes back as it
            // came.
            f = ["personID": .uuid(r.personID), "targetKind": .string(r.targetKindRaw), "targetID": .uuid(r.targetID),
                 "tagNameKey": .string(r.tagNameKey), "level": .string(r.levelRaw), "createdAt": .date(r.createdAt)]
        case .receivedSummary(let r):
            // The summary's bytes exactly as written or received, as a recording's summary.
            f = ["ownerKey": .string(r.ownerKey), "recordingID": .uuid(r.recordingID), "summary": .bytes(r.summaryData),
                 "madeAt": .date(r.madeAt)]
        }
        f[SyncSchema.versionField] = .int(SyncSchema.version)
        return f
    }
}
