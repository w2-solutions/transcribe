import CryptoKit
import Foundation
import SwiftData
import TranscribeCore

/// A person as the projector reads them: who they are and the owner's name as they see it.
public struct SharePersonSnapshot: Sendable, Equatable {
    public var id: UUID
    public var senderName: String
    public init(id: UUID, senderName: String) { self.id = id; self.senderName = senderName }
}

/// A recording as the projector reads it, taken on the main actor so the projection itself runs anywhere. Holds only
/// what a copy may carry, plus the tags rules resolve against; never vectors, scores, samples, profiles, favourites,
/// peaks, marks or tags' names.
public struct ShareRecordingSnapshot: Sendable, Equatable {
    public var id: UUID
    /// Only ready recordings are shared.
    public var isReady: Bool
    public var createdAt: Date
    public var duration: Double
    /// The typed title (`Recording.title`).
    public var typedTitle: String?
    /// The summary as stored (`Recording.summaryData`); the automatic title is read from it.
    public var summaryData: Data?
    /// The pinned language (`Recording.languageRaw`, nil when automatic): what the summary inputs read.
    public var language: String?
    public var tagIDs: Set<UUID>
    public var transcriptData: Data?
    public var speakers: [SharedSpeaker]
    /// The space the recording is in (`Recording.spaceID`, V11), which a rule on a space reaches it by. Never sent:
    /// a copy carries no space, as it carries no tags.
    public var spaceID: UUID?

    public init(id: UUID, isReady: Bool, createdAt: Date, duration: Double, typedTitle: String?, summaryData: Data?,
                language: String?, tagIDs: Set<UUID>, transcriptData: Data?, speakers: [SharedSpeaker],
                spaceID: UUID? = nil) {
        self.id = id; self.isReady = isReady; self.createdAt = createdAt; self.duration = duration
        self.typedTitle = typedTitle; self.summaryData = summaryData; self.language = language; self.tagIDs = tagIDs
        self.transcriptData = transcriptData; self.speakers = speakers; self.spaceID = spaceID
    }

    /// Reads a stored recording (its speakers by `ShareCopyContent.speakers(of:)`).
    public init(_ r: Recording) {
        self.init(id: r.id, isReady: r.stage == .ready, createdAt: r.createdAt, duration: r.duration,
                  typedTitle: r.title, summaryData: r.summaryData, language: r.languageRaw, tagIDs: r.tagIDSet,
                  transcriptData: r.transcriptData, speakers: ShareCopyContent.speakers(of: r), spaceID: r.spaceID)
    }

    /// The copy's title: the typed title, else the summary's automatic title, else nil (the recipient shows the
    /// date in their own format; a date is never sent as a title).
    public var sentTitle: String? { typedTitle ?? RecordingSummary.read(summaryData).autoTitle }
}

/// Everything the projection reads: the people, the rules that count here, the recordings those rules reach, and
/// which rule targets are spaces.
public struct ShareProjectionInput: Sendable, Equatable {
    public var people: [SharePersonSnapshot]
    public var rules: [ActiveShareRule]
    public var recordings: [UUID: ShareRecordingSnapshot]
    /// The `.tag` rule targets that are spaces (`Folder.kind == .space`, V11): such a rule ("Share all of Work with")
    /// reaches the recordings whose `spaceID` is the space, never by `tagIDs`. Every other `.tag` target is an
    /// ordinary tag.
    public var spaceIDs: Set<UUID>

    public init(people: [SharePersonSnapshot], rules: [ActiveShareRule], recordings: [UUID: ShareRecordingSnapshot],
                spaceIDs: Set<UUID> = []) {
        self.people = people; self.rules = rules; self.recordings = recordings; self.spaceIDs = spaceIDs
    }
}

/// What one person's zone should hold: `info`, one `xr.` copy per recording they get, and which of those get audio
/// (an `xa.` pointer, made by `ShareProjector.audioPointer` once the recording's audio share and the person's place on
/// it are known).
public struct ShareZoneProjection: Sendable, Equatable {
    public var personID: UUID
    public var zoneName: String
    public var info: ShareCopyRecord
    /// `xr.` records by recording id.
    public var recordings: [UUID: ShareCopyRecord]
    /// The level each recording is shared at.
    public var levels: [UUID: ShareLevel]
    /// Recordings shared at the audio level: each gets an `xa.` pointer once the person is on its audio share.
    public var audioRecordingIDs: Set<UUID> { Set(levels.filter { $0.value.includesAudio }.keys) }

    /// Every record name the zone should hold apart from audio, in write order.
    public var recordNames: [ShareRecordName] {
        ([info.name] + recordings.values.map(\.name)).sorted(by: ShareRecordName.writeOrder)
    }
}

/// The pure share projection (`sharing.md` "What a copy carries"): from the people, the active rules and the
/// recordings, the records each person's zone should hold. Every owner device computes the same records (equal
/// `contentHash`) from the same synced data, whatever the locale or store order; only `writer` differs per install.
public enum ShareProjector {
    static let writerNamespace = "ai.w2solutions.transcribe.share-writer:"

    /// The `writer` of every record this install writes in `zoneName`: the first 16 hex of SHA-256 of the install id,
    /// the install's `writerSalt` and the zone name, so it cannot be linked across zones. nil for an empty install id
    /// (such a device writes nothing).
    public static func writer(installID: String, salt: String, zoneName: String) -> String? {
        guard !installID.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data((writerNamespace + installID + "|" + salt + "|" + zoneName).utf8))
        return String(digest.map { String(format: "%02x", $0) }.joined().prefix(16))
    }

    /// Whether a rule on `target` reaches a recording (`reaches`' one rule, so the projection, the store's
    /// `effectiveShares` and the owner's local check agree): a recording rule its own recording; a rule on a space
    /// (`target` in `spaceIDs`) the recordings in that space (`spaceID`); a rule on an ordinary tag the recordings
    /// carrying it (`tagIDs`).
    public static func reaches(_ target: ShareTarget, recordingID: UUID, tagIDs: Set<UUID>, spaceID: UUID?,
                               spaceIDs: Set<UUID>) -> Bool {
        switch target {
        case .recording(let id): return id == recordingID
        case .tag(let id): return spaceIDs.contains(id) ? spaceID == id : tagIDs.contains(id)
        }
    }

    /// The level each person gets each recording at: the highest of their rules whose target is the recording, one
    /// of its tags or its space (`reaches`); ready recordings only. Agrees with
    /// `LibraryStore.effectiveShares(recordingID:)`.
    public static func levels(_ input: ShareProjectionInput) -> [UUID: [UUID: ShareLevel]] {
        var out: [UUID: [UUID: ShareLevel]] = [:]
        let ready = input.recordings.values.filter(\.isReady)
        let byTag = Dictionary(grouping: ready.flatMap { r in r.tagIDs.map { ($0, r.id) } }, by: \.0)
            .mapValues { $0.map(\.1) }
        let bySpace = Dictionary(grouping: ready.compactMap { r in r.spaceID.map { ($0, r.id) } }, by: \.0)
            .mapValues { $0.map(\.1) }
        for rule in input.rules {
            let reached: [UUID]
            switch rule.target {
            case .recording(let id): reached = input.recordings[id]?.isReady == true ? [id] : []
            case .tag(let id): reached = (input.spaceIDs.contains(id) ? bySpace[id] : byTag[id]) ?? []
            }
            for id in reached {
                let current = out[rule.personID]?[id]
                out[rule.personID, default: [:]][id] = max(current ?? rule.level, rule.level)
            }
        }
        return out
    }

    /// Every person's zone as it should be, people in id order. nil for an empty install id.
    public static func project(_ input: ShareProjectionInput, installID: String, salt: String) -> [ShareZoneProjection]? {
        guard !installID.isEmpty else { return nil }
        let levels = levels(input)
        return input.people.sorted { $0.id.uuidString < $1.id.uuidString }.compactMap { person in
            let zone = ShareZoneName.zoneName(personID: person.id)
            guard let writer = writer(installID: installID, salt: salt, zoneName: zone) else { return nil }
            let theirs = levels[person.id] ?? [:]
            var records: [UUID: ShareCopyRecord] = [:]
            for (id, level) in theirs {
                guard let r = input.recordings[id] else { continue }
                records[id] = recordingRecord(r, level: level, writer: writer)
            }
            return ShareZoneProjection(personID: person.id, zoneName: zone, info: infoRecord(person, writer: writer),
                                       recordings: records, levels: theirs)
        }
    }

    /// `info`: the owner's name as the person sees it.
    public static func infoRecord(_ person: SharePersonSnapshot, writer: String) -> ShareCopyRecord {
        ShareCopyRecord.make(.info, content: [ShareKey.senderName: .string(person.senderName)], writer: writer)
    }

    /// `xr.<id>` at `level`: the title, date, length, language and summary at every level; the speakers and the
    /// transcript from the transcript level up, else null.
    public static func recordingRecord(_ r: ShareRecordingSnapshot, level: ShareLevel, writer: String) -> ShareCopyRecord {
        var content: [String: ShareValue] = [
            ShareKey.level: .string(level.rawValue),
            ShareKey.title: r.sentTitle.map(ShareValue.string) ?? .null,
            ShareKey.createdAt: .int(SyncMillis.millis(r.createdAt)),
            ShareKey.duration: .double(r.duration),
            ShareKey.language: r.language.map(ShareValue.string) ?? .null,
            ShareKey.summary: ShareCopyContent.sentSummary(r.summaryData).map(ShareValue.bytes) ?? .null,
        ]
        if level.includesTranscript {
            content[ShareKey.speakers] = .string(ShareCopyContent.encodeSpeakers(r.speakers))
            content[ShareKey.transcript] = r.transcriptData.map(ShareValue.asset) ?? .null
        }
        return ShareCopyRecord.make(.recording(r.id), content: content, writer: writer)
    }

    /// `xa.<id>`: the pointer to the recording's one stored copy of its audio (`one-copy` design, section 1, item 5):
    /// the link of its record-level share `as.<id>` and what the audio is (the owner's marker's descriptor). No asset:
    /// `audio` is null, so a `.changedKeys` save clears the asset of an `xa.` an earlier build uploaded. The link is in
    /// the content hash, so a rebuilt share (a new link) rewrites the pointer.
    public static func audioPointer(recordingID: UUID, url: URL, descriptor: AudioDescriptor,
                                    writer: String) -> ShareCopyRecord {
        ShareCopyRecord.make(.audio(recordingID), content: [
            ShareKey.url: .string(url.absoluteString),
            ShareKey.bytes: .int(descriptor.bytes),
            ShareKey.sha256: .string(descriptor.sha256),
            ShareKey.format: .string(descriptor.format.rawValue),
            ShareKey.duration: .double(descriptor.duration),
        ], writer: writer)
    }
}

public extension LibraryStore {
    /// The projection's input, read on the main actor: every person, the active rules, which rule targets are spaces,
    /// and a snapshot of each ready recording a rule reaches (by id, by one of its tags, or by its space). Recordings
    /// no rule reaches are never loaded whole: tag and space rules first read only ids, tags and spaces
    /// (`propertiesToFetch`), then the reached recordings are fetched by id, so a pass never pulls every transcript
    /// into memory.
    func shareProjectionInput() throws -> ShareProjectionInput {
        let people = try people().map { SharePersonSnapshot(id: $0.id, senderName: $0.senderName) }
        let rules = try activeShareRules()
        var recordingIDs = Set<UUID>(), folderIDs = Set<UUID>()
        for rule in rules {
            switch rule.target {
            case .recording(let id): recordingIDs.insert(id)
            case .tag(let id): folderIDs.insert(id)
            }
        }
        // An active `.tag` rule's folder is here (`activeShareRules`), so its kind is known.
        var spaceIDs = Set<UUID>()
        if !folderIDs.isEmpty { spaceIDs = Spaces.spaceIDs(Array(try tagIndex().values)).intersection(folderIDs) }
        let tagIDs = folderIDs.subtracting(spaceIDs)
        var snapshots: [UUID: ShareRecordingSnapshot] = [:]
        let ready = RecordingStage.ready.rawValue
        var reached = recordingIDs
        if !folderIDs.isEmpty {
            var light = FetchDescriptor<Recording>(predicate: #Predicate { $0.stageRaw == ready })
            light.propertiesToFetch = [\.id, \.tagIDs, \.spaceID]
            light.relationshipKeyPathsForPrefetching = [\.folder]
            for r in try context.fetch(light) {
                let inSpace = r.spaceID.map { spaceIDs.contains($0) } ?? false
                if inSpace || !r.tagIDSet.isDisjoint(with: tagIDs) { reached.insert(r.id) }
            }
        }
        if !reached.isEmpty {
            let ids = Array(reached)
            for r in try context.fetch(FetchDescriptor<Recording>(predicate: #Predicate {
                $0.stageRaw == ready && ids.contains($0.id)
            })) {
                snapshots[r.id] = ShareRecordingSnapshot(r)
            }
        }
        return ShareProjectionInput(people: people, rules: rules, recordings: snapshots, spaceIDs: spaceIDs)
    }
}
