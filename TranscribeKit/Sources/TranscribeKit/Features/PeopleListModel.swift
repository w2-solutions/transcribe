import Foundation
import TranscribeCore

// People (redesign of 2026-12-16, `people.md` "People"; boards P-iPhone-People and P-Mac-People): the unnamed voices
// first (not discarded, 3 s or more, finished library recordings only, at most 5 then "Show all N"), then the saved
// voices ("You" first), then the people you share with and those who share with you (under All only).
//
// `content` is pure; the `@MainActor` readers at the end of this file build its inputs from the store's models.
public enum PeopleListModel {
    /// Unnamed rows shown before "Show all N".
    public static let unnamedLimit = 5
    /// The least speech an unnamed voice needs to be listed (`MatchPolicy.minIdentifySeconds`, as the transcript's
    /// "needs a name").
    public static let minimumSeconds: Double = 3

    /// An unnamed or suggested voice in one recording.
    public struct UnnamedVoice: Equatable, Sendable, Identifiable {
        public var recordingID: UUID
        public var key: SpeakerKey
        public var ordinal: Int
        public var slot: Int
        /// The suggestion's name ("Priya?" is drawn from it); nil for a plain unnamed voice.
        public var suggestedName: String?
        public var recordedAt: Date
        public var recordingDuration: TimeInterval
        /// Clean speech (`RecordingSpeaker.cleanSeconds`).
        public var seconds: Double
        public var spaceID: UUID?
        public var isDiscarded: Bool

        public var id: String { "\(recordingID.uuidString)-\(key)" }

        public init(recordingID: UUID, key: SpeakerKey, ordinal: Int, slot: Int, suggestedName: String? = nil,
                    recordedAt: Date, recordingDuration: TimeInterval, seconds: Double, spaceID: UUID? = nil,
                    isDiscarded: Bool = false) {
            self.recordingID = recordingID; self.key = key; self.ordinal = ordinal; self.slot = slot
            self.suggestedName = suggestedName; self.recordedAt = recordedAt
            self.recordingDuration = recordingDuration; self.seconds = seconds; self.spaceID = spaceID
            self.isDiscarded = isDiscarded
        }

        /// The row's title: "Priya?" for a suggested voice, else "Speaker 3".
        public var title: String {
            if let name = suggestedName, !name.isEmpty { return "\(name)?" }
            return "Speaker \(ordinal)"
        }

        /// Whether the row is listed at all (any space).
        public var isListable: Bool { !isDiscarded && seconds >= PeopleListModel.minimumSeconds }
    }

    /// A saved voice.
    public struct Person: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        public var slot: Int
        public var isMe: Bool
        public var recordingCount: Int
        /// "Needs a new sample on this iPhone": the voice cannot be recognised here (`needsSampleHere`).
        public var needsResample: Bool
        /// The spaces the voice is in (`VoiceProfile.tagIDs` that are spaces).
        public var spaceIDs: Set<UUID>
        /// Auto-label in new recordings (`VoiceProfile.autoLabel`).
        public var autoLabel: Bool
        /// The linked contact's organisation ("Northside Build"); release 2 fills it from Contacts, never stored.
        public var company: String?

        public init(id: UUID, name: String, slot: Int, isMe: Bool = false, recordingCount: Int = 0,
                    needsResample: Bool = false, spaceIDs: Set<UUID> = [], autoLabel: Bool = true,
                    company: String? = nil) {
            self.id = id; self.name = name; self.slot = slot; self.isMe = isMe; self.recordingCount = recordingCount
            self.needsResample = needsResample; self.spaceIDs = spaceIDs; self.autoLabel = autoLabel
            self.company = company
        }

        public var initial: String { String(name.prefix(1)).uppercased() }

        /// The row's subtitle, the first that applies: "Needs a new sample on this iPhone" (or Mac; drawn amber,
        /// `isWarning`), "Auto-label off · In 4 recordings" (never for "You"), "Northside Build · In 12 recordings"
        /// (release 2), "In 12 recordings" ("In 1 recording"). "You" is a label the row draws before it (`isMe`).
        public func subtitle(platform: DevicePlatform = .current) -> String {
            if needsResample { return DeviceCopy(platform: platform).needsSample }
            let count = PeopleListModel.inRecordings(recordingCount)
            if !isMe, !autoLabel { return "Auto-label off · " + count }
            if let company = company?.trimmingCharacters(in: .whitespacesAndNewlines), !company.isEmpty {
                return company + " · " + count
            }
            return count
        }

        /// The subtitle is the amber "needs a sample" warning.
        public var isWarning: Bool { needsResample }
    }

    /// A person the user shares with (`SharePerson`) who is not reached through a voice.
    public struct SharingPerson: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var label: String
        /// The voice this person is linked to (`SharePerson.linkedVoiceProfileID`), nil when none.
        public var voiceProfileID: UUID?
        /// Ready recordings they get through any rule (`SharePersonSummary.recordingCount`).
        public var recordingCount: Int
        /// The tags (and spaces) shared with them, as shown ("Work"), in display order.
        public var tagNames: [String]
        /// Where the share stands ("Invited", "Accepted"…); nil when not known on this device.
        public var status: SharePersonStatus?

        public init(id: UUID, label: String, voiceProfileID: UUID? = nil, recordingCount: Int = 0,
                    tagNames: [String] = [], status: SharePersonStatus? = nil) {
            self.id = id; self.label = label; self.voiceProfileID = voiceProfileID
            self.recordingCount = recordingCount; self.tagNames = tagNames; self.status = status
        }

        public var initial: String { String(label.prefix(1)).uppercased() }

        /// "Nothing shared yet", "3 recordings · Work" (Settings → Sharing's row text, `SharingCopy.personSubtitle`).
        public var subtitle: String { SharingCopy.personSubtitle(recordings: recordingCount, tags: tagNames) }

        /// The state at the right, as Settings → Sharing shows it: "Invited", "Accepted", "Paused"; nil for a person
        /// never invited or whose state is unknown here.
        public var statusText: String? {
            guard let status, status != .notInvited else { return nil }
            return SharingCopy.personStatus(status)
        }
    }

    /// Someone who shares with the user: one row per sender (owner), with the copies they share.
    public struct Sender: Equatable, Sendable, Identifiable {
        /// The owner's key (`SharedSection.ownerKey`).
        public var ownerKey: String
        public var name: String
        public var recordingCount: Int

        public var id: String { ownerKey }

        public init(ownerKey: String, name: String, recordingCount: Int) {
            self.ownerKey = ownerKey; self.name = name; self.recordingCount = recordingCount
        }

        /// From Shared with me's sections: one sender per owner, with the copies listed under them.
        public init(_ section: SharedSection) {
            self.init(ownerKey: section.ownerKey, name: section.name, recordingCount: section.items.count)
        }

        public var initial: String { String(name.prefix(1)).uppercased() }

        /// "2 recordings", "1 recording", or "Nothing shared yet".
        public var subtitle: String {
            switch recordingCount {
            case 0: SharingCopy.nothingSharedYet
            case 1: "1 recording"
            default: "\(recordingCount) recordings"
            }
        }
    }

    /// What the list shows.
    public struct Content: Equatable, Sendable {
        /// At most `unnamedLimit` unless expanded.
        public var unnamed: [UnnamedVoice]
        /// Every listable unnamed voice ("Show all 12", "Unnamed voices · 12").
        public var unnamedTotal: Int
        public var voices: [Person]
        /// "Sharing with": empty under a space.
        public var sharingWith: [SharingPerson]
        /// "Shared with you": empty under a space.
        public var sharedWithYou: [Sender]

        public init(unnamed: [UnnamedVoice] = [], unnamedTotal: Int = 0, voices: [Person] = [],
                    sharingWith: [SharingPerson] = [], sharedWithYou: [Sender] = []) {
            self.unnamed = unnamed; self.unnamedTotal = unnamedTotal; self.voices = voices
            self.sharingWith = sharingWith; self.sharedWithYou = sharedWithYou
        }

        /// "Show all 12" shows while some listable voices are not shown.
        public var showsShowAll: Bool { unnamedTotal > unnamed.count }

        /// "Unnamed voices · 3" (nil when the section is not there).
        public var unnamedHeading: String? { unnamedTotal == 0 ? nil : "Unnamed voices · \(unnamedTotal)" }

        /// "5 voices", "1 voice".
        public var voicesCount: String { voices.count == 1 ? "1 voice" : "\(voices.count) voices" }

        /// "Show all 12".
        public var showAllTitle: String { "Show all \(unnamedTotal)" }

        public var isEmpty: Bool { unnamedTotal == 0 && voices.isEmpty && sharingWith.isEmpty && sharedWithYou.isEmpty }
    }

    /// The list for a space (nil = All). Pure.
    ///
    /// - Unnamed voices: listable ones (not discarded, `minimumSeconds` or more), under a space only those whose
    ///   recording is in it; newest recording first, a suggested voice before plain ones of the same recording, then by
    ///   ordinal. At most `unnamedLimit` unless `showAllUnnamed`.
    /// - Voices: under a space only the people in it ("You" too when the user put themselves in it); "You" first, then
    ///   by name (`localizedStandardCompare`), then by id.
    /// - Sharing with: under All only; people not linked to a voice listed here (a person linked to a voice that is not
    ///   here, deleted or not yet arrived, is listed so they never vanish); in the order given (Settings' order).
    /// - Shared with you: under All only; by name, then owner key.
    public static func content(unnamed: [UnnamedVoice], people: [Person], spaceID: UUID?,
                               showAllUnnamed: Bool, sharingWith: [SharingPerson] = [],
                               sharedWithYou: [Sender] = []) -> Content {
        let listable = unnamed
            .filter { $0.isListable && (spaceID == nil || $0.spaceID == spaceID) }
            .sorted(by: unnamedOrder)
        let shown = showAllUnnamed ? listable : Array(listable.prefix(unnamedLimit))

        let voices = people
            .filter { $0.isIn(space: spaceID) }
            .sorted(by: personOrder)

        guard spaceID == nil else {
            return Content(unnamed: shown, unnamedTotal: listable.count, voices: voices)
        }
        let voiceIDs = Set(people.map(\.id))
        let sharing = sharingWith.filter { p in
            guard let linked = p.voiceProfileID else { return true }
            return !voiceIDs.contains(linked)
        }
        let senders = sharedWithYou.sorted { a, b in
            switch a.name.localizedStandardCompare(b.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: a.ownerKey < b.ownerKey
            }
        }
        return Content(unnamed: shown, unnamedTotal: listable.count, voices: voices, sharingWith: sharing,
                       sharedWithYou: senders)
    }

    /// "In 12 recordings", "In 1 recording".
    public static func inRecordings(_ n: Int) -> String { n == 1 ? "In 1 recording" : "In \(n) recordings" }

    /// "Needs a new sample on this iPhone": the voice has no sample usable on its model (`needsResample`), or no
    /// trusted sample (`SampleTrust`: not automatic, 10 s or more) on this device's capture channel, so it can be asked
    /// about here but never recognised by itself (CLAUDE.md "Speech stack"). `samples` are the voice's samples on its
    /// own model. A sample's channel is compared as the matcher does (nil equals nil).
    public static func needsSampleHere(needsResample: Bool, samples: [SampleFact], localChannel: String?) -> Bool {
        if needsResample { return true }
        return !samples.contains { $0.isTrusted && $0.channel == localChannel }
    }

    /// What `needsSampleHere` reads of one sample.
    public struct SampleFact: Equatable, Sendable {
        public var channel: String?
        public var isTrusted: Bool
        public init(channel: String?, isTrusted: Bool) { self.channel = channel; self.isTrusted = isTrusted }
    }

    // MARK: Order

    static func unnamedOrder(_ a: UnnamedVoice, _ b: UnnamedVoice) -> Bool {
        if a.recordedAt != b.recordedAt { return a.recordedAt > b.recordedAt }
        if a.recordingID != b.recordingID { return a.recordingID.uuidString < b.recordingID.uuidString }
        let aSuggested = a.suggestedName != nil, bSuggested = b.suggestedName != nil
        if aSuggested != bSuggested { return aSuggested }
        if a.ordinal != b.ordinal { return a.ordinal < b.ordinal }
        return a.key < b.key
    }

    static func personOrder(_ a: Person, _ b: Person) -> Bool {
        if a.isMe != b.isMe { return a.isMe }
        switch a.name.localizedStandardCompare(b.name) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return a.id.uuidString < b.id.uuidString
        }
    }
}

extension PeopleListModel.Person {
    /// In the space `space` (always true for nil, All).
    func isIn(space: UUID?) -> Bool {
        guard let space else { return true }
        return spaceIDs.contains(space)
    }
}

// MARK: - Reading the store's models (main actor)

public extension PeopleListModel {
    /// The unnamed and suggested voices of the library's finished recordings (shared copies are never `Recording`s, so
    /// never here). Discarded voices are included with `isDiscarded` set, and short ones too: `content` leaves them
    /// out. `profileNames` resolves a suggestion's id to its name; a suggestion of a person not here yet shows as a
    /// plain unnamed voice.
    @MainActor static func unnamedVoices(in recordings: [Recording], profileNames: [UUID: String]) -> [UnnamedVoice] {
        var voices: [UnnamedVoice] = []
        for r in recordings where r.stage == .ready {
            let slots = r.displaySlots
            for s in r.sortedSpeakers where (s.label == .unnamed || s.label == .suggested) && !s.hasName {
                let suggested = s.label == .suggested ? s.suggestedProfileID.flatMap { profileNames[$0] } : nil
                voices.append(UnnamedVoice(recordingID: r.id, key: s.key, ordinal: s.ordinal,
                                           slot: slots[s.key] ?? s.displaySlot, suggestedName: suggested,
                                           recordedAt: r.createdAt, recordingDuration: r.duration,
                                           seconds: s.cleanSeconds, spaceID: r.spaceID, isDiscarded: s.isDiscarded))
            }
        }
        return voices
    }

    /// A saved voice as People lists it. `spaceIDs` are the ids of the spaces there are (the voice's `tagIDs` that are
    /// spaces become `Person.spaceIDs`); `localChannel` is this device's capture channel (`LibraryStore.localChannel`).
    /// `recordingCount` is the number of recordings the voice is named in when the caller counted them in one pass
    /// over the library (People, `recordingCounts(in:)`); nil reads `VoiceProfile.recordingCount`, which walks the
    /// voice's speakers and their recordings.
    @MainActor static func person(_ p: VoiceProfile, spaceIDs: Set<UUID>, localChannel: String?,
                                  recordingCount: Int? = nil) -> Person {
        let facts = p.samples.filter { $0.embeddingModelKey == p.embeddingModelKey }.map {
            SampleFact(channel: $0.captureChannel, isTrusted: $0.isTrusted)
        }
        return Person(id: p.id, name: p.name, slot: SpeakerSlots.wrapped(p.colourSlot), isMe: p.isMe,
                      recordingCount: recordingCount ?? p.recordingCount,
                      needsResample: needsSampleHere(needsResample: p.needsResample, samples: facts,
                                                     localChannel: localChannel),
                      spaceIDs: p.tagIDSet.intersection(spaceIDs), autoLabel: p.autoLabel)
    }

    /// How many recordings each saved voice is named in (`VoiceProfile.recordingCount`), by voice id, in one pass over
    /// `recordings` and their speakers, so People does not walk every voice's speakers and their recordings one by
    /// one. A voice in no recording has no entry.
    @MainActor static func recordingCounts(in recordings: [Recording]) -> [UUID: Int] {
        var seen: [UUID: Set<UUID>] = [:]
        for r in recordings {
            for s in r.speakers {
                guard let profile = s.profile else { continue }
                seen[profile.id, default: []].insert(r.id)
            }
        }
        return seen.mapValues(\.count)
    }

    /// A person the user shares with, from Settings' row summary (`SharingIndex.personSummaries`), the stored person
    /// (for the voice link) and where the share stands (nil when unknown here).
    @MainActor static func sharingPerson(_ summary: SharePersonSummary, person: SharePerson?,
                                         status: SharePersonStatus?) -> SharingPerson {
        SharingPerson(id: summary.id, label: summary.label, voiceProfileID: person?.linkedVoiceProfileID,
                      recordingCount: summary.recordingCount, tagNames: summary.tagNames, status: status)
    }
}
