import Foundation
import TranscribeCore

// Sort Into Spaces (space options of 2026-12-18, Liam: "auto assign voice profiles and transcripts to a space
// retroactively ... make sure the user has made the spaces they want first ... use the model selected for summaries in
// the same priority order"; `spaces.md` "Sort into spaces"). A one-off sort of the backlog, like a mail room sorting a
// pile once the pigeonholes are labelled, checked before it goes out:
//
// 1. People: each saved person in no space gets the spaces where at least a third of their talking time is, counted in
//    recordings already in a space (`suggestPeople`).
// 2. Recordings: each library recording in no space that nobody put there by hand is filed by the person rule
//    (`SpaceFiling`, with the people of step 1 counted as in their suggested spaces; never the device rule, which is
//    about new recordings), else by the model (`SpaceSortJob`), else it stays.
// 3. The user reviews the picks (each can be left out) and applies them in one write, with Undo
//    (`LibraryStore+SpaceSort.swift`). Nothing is written before Apply.
//
// Pure; the store reads the inputs and writes the result.
public enum SpaceSort {
    /// A saved voice as the sort reads it.
    public struct Person: Equatable, Sendable {
        public var id: UUID
        public var name: String
        /// The user's own voice ("You"), never sorted and never counted.
        public var isMe: Bool
        /// The spaces the voice is in now (ids of spaces that exist).
        public var spaceIDs: Set<UUID>

        public init(id: UUID, name: String, isMe: Bool = false, spaceIDs: Set<UUID> = []) {
            self.id = id; self.name = name; self.isMe = isMe; self.spaceIDs = spaceIDs
        }
    }

    /// A finished library recording as the sort reads it (shared copies are never read).
    public struct Recording: Equatable, Sendable {
        public var id: UUID
        public var title: String
        public var createdAt: Date
        /// Its space, nil when in none (a space that is not here counts as none: the store passes nil).
        public var spaceID: UUID?
        /// The user chose its space, or chose no space: never sorted.
        public var setByHand: Bool
        /// Its speakers, as filing reads them (`spaceIDs` the voices' spaces now).
        public var speakers: [SpaceFiling.Speaker]
        public var meProfileID: UUID?

        public init(id: UUID, title: String, createdAt: Date, spaceID: UUID? = nil, setByHand: Bool = false,
                    speakers: [SpaceFiling.Speaker] = [], meProfileID: UUID? = nil) {
            self.id = id; self.title = title; self.createdAt = createdAt; self.spaceID = spaceID
            self.setByHand = setByHand; self.speakers = speakers; self.meProfileID = meProfileID
        }

        /// In no space and not chosen by hand: the sort may file it.
        public var isCandidate: Bool { spaceID == nil && !setByHand }
    }

    /// A person the sort would put in spaces.
    public struct PersonPick: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        /// In space order.
        public var spaceIDs: [UUID]
        public init(id: UUID, name: String, spaceIDs: [UUID]) { self.id = id; self.name = name; self.spaceIDs = spaceIDs }
    }

    /// Why a recording goes where it goes.
    public enum Source: Equatable, Sendable {
        /// The person rule: the recognised person who spoke most is in the space.
        case person(UUID)
        /// The model read its summary or the start of its transcript.
        case model
    }

    /// A recording the sort would file.
    public struct RecordingPick: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var title: String
        public var createdAt: Date
        public var spaceID: UUID
        public var source: Source
        public init(id: UUID, title: String, createdAt: Date, spaceID: UUID, source: Source) {
            self.id = id; self.title = title; self.createdAt = createdAt; self.spaceID = spaceID; self.source = source
        }
    }

    // MARK: People

    /// The share of a person's talking time (in recordings already in a space) a space needs to be suggested.
    public static let personShare = 1.0 / 3.0
    /// Talking time in recordings already in a space a person needs before anything is suggested.
    public static let personMinimumSeconds = 30.0

    /// Step 1: each saved person (not "You") in no space, with the spaces holding at least a third of their talking
    /// time in recordings already in a space, and at least 30 s of it in all; in space order. People with no such space
    /// are left out. Only recognised speakers count (named or auto-labelled, not discarded), as filing reads them.
    public static func suggestPeople(_ people: [Person], recordings: [Recording], spaces: [SpaceItem]) -> [PersonPick] {
        let known = Set(spaces.map(\.id))
        let order = Dictionary(spaces.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seconds: [UUID: [UUID: Double]] = [:]   // person → space → seconds
        for r in recordings {
            guard let space = r.spaceID, known.contains(space) else { continue }
            for s in r.speakers where isRecognised(s) {
                guard let p = s.profileID, p != r.meProfileID else { continue }
                seconds[p, default: [:]][space, default: 0] += max(0, s.seconds)
            }
        }
        var out: [PersonPick] = []
        for person in people where !person.isMe && person.spaceIDs.intersection(known).isEmpty {
            guard let bySpace = seconds[person.id] else { continue }
            let total = bySpace.values.reduce(0, +)
            guard total >= personMinimumSeconds else { continue }
            let picked = bySpace.filter { $0.value / total >= personShare - 1e-9 }.keys
                .sorted { (order[$0] ?? .max, $0.uuidString) < (order[$1] ?? .max, $1.uuidString) }
            if !picked.isEmpty { out.append(PersonPick(id: person.id, name: person.name, spaceIDs: picked)) }
        }
        return out.sorted { ($0.name.localizedLowercase, $0.id.uuidString) < ($1.name.localizedLowercase, $1.id.uuidString) }
    }

    // MARK: Recordings

    /// The recordings the sort may file (`Recording.isCandidate`), newest first.
    public static func candidates(_ recordings: [Recording]) -> [Recording] {
        recordings.filter(\.isCandidate).sorted { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) }
    }

    /// Step 2's person rule for one candidate, with `people` (the picks of step 1 that are kept) counted as in their
    /// spaces: the space `SpaceFiling` gives by person, or nil (no recognised person in a space, or a tie). Never the
    /// device rule: its spaces say where new recordings go.
    public static func byPeople(_ r: Recording, spaces: [SpaceItem], people: [PersonPick]) -> (space: UUID, person: UUID)? {
        guard r.isCandidate, !spaces.isEmpty else { return nil }
        let added = Dictionary(people.map { ($0.id, Set($0.spaceIDs)) }, uniquingKeysWith: { a, _ in a })
        let speakers = r.speakers.map { s -> SpaceFiling.Speaker in
            var s = s
            if let p = s.profileID, let more = added[p] { s.spaceIDs.formUnion(more) }
            return s
        }
        // No device id: the device rule can never match.
        let input = SpaceFiling.Input(speakers: speakers, meProfileID: r.meProfileID, deviceID: "", spaces: spaces,
                                      spaceSetByHand: false, currentSpaceID: nil, trigger: .ready,
                                      madeOnThisDevice: true, spaceFieldsWritten: true)
        guard case .file(let space, .person(let person)) = SpaceFiling.decide(input) else { return nil }
        return (space, person)
    }

    /// Step 2 by people for every candidate: the picks, and the candidates left for the model (newest first).
    public static func planByPeople(_ recordings: [Recording], spaces: [SpaceItem],
                                    people: [PersonPick]) -> (picks: [RecordingPick], left: [Recording]) {
        var picks: [RecordingPick] = []
        var left: [Recording] = []
        for r in candidates(recordings) {
            if let hit = byPeople(r, spaces: spaces, people: people) {
                picks.append(RecordingPick(id: r.id, title: r.title, createdAt: r.createdAt, spaceID: hit.space,
                                           source: .person(hit.person)))
            } else {
                left.append(r)
            }
        }
        return (picks, left)
    }

    // MARK: What the model reads

    /// The most transcript characters sent for a recording with no summary.
    public static let transcriptCharacters = 4_000

    /// What the model reads for a recording: its summary's text when it has one, else the start of its transcript (the
    /// rendered lines, cut at a line end before `transcriptCharacters`); nil when there is nothing to read.
    public static func modelText(summary: RecordingSummary?, transcriptLines: [String]) -> String? {
        if let summary {
            let text = TagSuggester.summaryText(summary).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        var out = ""
        for line in transcriptLines {
            let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let next = out.isEmpty ? line : out + "\n" + line
            if next.count > transcriptCharacters {
                if out.isEmpty { out = String(line.prefix(transcriptCharacters)) }
                break
            }
            out = next
        }
        return out.isEmpty ? nil : out
    }

    // MARK: The review

    /// One space in the review: the people and recordings going into it.
    public struct Group: Equatable, Sendable, Identifiable {
        public var space: SpaceItem
        public var people: [PersonPick]
        public var recordings: [RecordingPick]
        public var id: UUID { space.id }
    }

    /// The review's groups in space order, each space with something going into it; recordings newest first.
    public static func groups(people: [PersonPick], recordings: [RecordingPick], spaces: [SpaceItem]) -> [Group] {
        spaces.compactMap { space in
            let p = people.filter { $0.spaceIDs.contains(space.id) }
            let r = recordings.filter { $0.spaceID == space.id }
                .sorted { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) }
            return p.isEmpty && r.isEmpty ? nil : Group(space: space, people: p, recordings: r)
        }
    }

    /// A group's heading line: "18 recordings · Karan and Priya", "1 recording", "Karan".
    public static func groupLine(_ group: Group) -> String {
        var parts: [String] = []
        if !group.recordings.isEmpty { parts.append(Spaces.recordingsText(group.recordings.count)) }
        if !group.people.isEmpty { parts.append(SpaceSortCopy.names(group.people.map(\.name))) }
        return parts.joined(separator: " · ")
    }

    static func isRecognised(_ s: SpaceFiling.Speaker) -> Bool {
        !s.isDiscarded && s.profileID != nil && (s.label == .named || s.label == .autoLabelled)
    }
}

/// Sort Into Spaces' words (`spaces.md` "Sort into spaces").
public enum SpaceSortCopy {
    public static let manageButton = "Sort Into Spaces…"
    public static let title = "Sort Into Spaces"
    public static let spacesHeading = "Sorting uses these spaces"
    public static let spacesNote = "Add, rename or choose people for your spaces first. Recordings you put somewhere yourself, and recordings shared with you, are never moved."
    public static let editSpaces = "Edit Spaces…"
    public static let start = "Sort"
    public static let cancel = "Cancel"
    public static let stop = "Stop"
    public static let apply = "Apply"
    public static let close = "Done"
    public static let undo = "Undo"
    public static let stays = "Stays in No space"
    public static let nothing = "Nothing to sort: every recording is in a space or was placed by you."
    public static let nothingFound = "No recording or person clearly fits a space. Nothing was changed."
    public static let noModel = "No model in your summary list can run on this device now, so only the people rule was used."

    /// The first screen's line: "12 recordings and 3 people aren't in a space yet."
    public static func backlog(recordings: Int, people: Int) -> String {
        let r = Spaces.recordingsText(recordings)
        guard people > 0 else { return "\(r) \(recordings == 1 ? "isn't" : "aren't") in a space yet." }
        let p = people == 1 ? "1 person" : "\(people) people"
        return "\(r) and \(p) aren't in a space yet."
    }

    /// The working line: "Reading 4 of 12 with qwen3:14b on MacBook Pro".
    public static func progress(done: Int, of total: Int, model: String?) -> String {
        let base = "Reading \(min(done + 1, total)) of \(total)"
        guard let model, !model.isEmpty else { return base }
        return "\(base) with \(model)"
    }

    /// Under the review: which model read the recordings.
    public static func modelLine(_ model: String) -> String { "Recordings with no clear person were read by \(model)." }

    /// The toast after Apply: "Filed 18 recordings and 2 people."
    public static func applied(recordings: Int, people: Int) -> String {
        var parts: [String] = []
        if recordings > 0 { parts.append(Spaces.recordingsText(recordings)) }
        if people > 0 { parts.append(people == 1 ? "1 person" : "\(people) people") }
        return parts.isEmpty ? "Nothing filed." : "Filed \(parts.joined(separator: " and "))."
    }

    public static let undone = "Sorting undone."

    /// "Karan", "Karan and Priya", "Karan, Priya and Mei", "Karan, Priya, Mei and 2 others".
    public static func names(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        case 3: return "\(names[0]), \(names[1]) and \(names[2])"
        default: return "\(names[0]), \(names[1]), \(names[2]) and \(names.count - 3) others"
        }
    }

    /// Why a recording goes where it goes, under its title: "Karan spoke most" or "From what was said".
    public static func reason(_ source: SpaceSort.Source, personNames: [UUID: String]) -> String {
        switch source {
        case .person(let id): return personNames[id].map { "\($0) spoke most" } ?? "A person in this space spoke most"
        case .model: return "From what was said"
        }
    }
}
