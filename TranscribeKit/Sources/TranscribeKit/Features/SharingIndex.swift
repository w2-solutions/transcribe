import Foundation
import SwiftData
import TranscribeCore

/// A tag through which a recording is shared with a person, and that rule's level ("Also shared through 💼 Work").
public struct ShareVia: Hashable, Sendable {
    public var tagID: UUID
    /// The tag as shown: "💼 Work".
    public var tagName: String
    public var level: ShareLevel

    public init(tagID: UUID, tagName: String, level: ShareLevel) {
        self.tagID = tagID; self.tagName = tagName; self.level = level
    }
}

/// One person a recording (or a tag) is shared with: their label, the effective level, the level of the rule on the
/// recording itself (if any), and the tags that share it too.
public struct ShareBadge: Hashable, Sendable, Identifiable {
    public var personID: UUID
    public var name: String
    public var level: ShareLevel
    /// The level of the person's rules on the recording itself; nil when only tags share it.
    public var direct: ShareLevel?
    /// The tags that share it with this person, in display order.
    public var via: [ShareVia]

    public var id: UUID { personID }

    public init(personID: UUID, name: String, level: ShareLevel, direct: ShareLevel? = nil, via: [ShareVia] = []) {
        self.personID = personID; self.name = name; self.level = level; self.direct = direct; self.via = via
    }
}

/// Someone who would lose a copy, or part of one, through a change the owner is about to make: the recording, the
/// level they have now, and the level left (nil: the copy goes).
public struct ShareLoss: Hashable, Sendable {
    public var personID: UUID
    public var name: String
    public var recordingID: UUID
    public var from: ShareLevel
    public var to: ShareLevel?

    public init(personID: UUID, name: String, recordingID: UUID, from: ShareLevel, to: ShareLevel?) {
        self.personID = personID; self.name = name; self.recordingID = recordingID; self.from = from; self.to = to
    }
}

/// A person row of Settings → Sharing: how many recordings reach them and through which tags.
public struct SharePersonSummary: Hashable, Sendable, Identifiable {
    public var id: UUID
    public var label: String
    /// Ready recordings the person gets, through any rule.
    public var recordingCount: Int
    /// The tags shared with them, as shown ("💼 Work"), in display order.
    public var tagNames: [String]

    public init(id: UUID, label: String, recordingCount: Int, tagNames: [String]) {
        self.id = id; self.label = label; self.recordingCount = recordingCount; self.tagNames = tagNames
    }
}

/// Where the owner's share with one person stands, as the person rows and the person detail show it ("Not invited",
/// "Invited", "Accepted", "Paused").
public enum SharePersonStatus: String, Sendable, Equatable, CaseIterable {
    case notInvited, invited, accepted, paused

    /// From the person's zone as this device last saw it (`ShareOwnerCoordinator.ownedZone`): no zone, no share or no
    /// participant is "Not invited"; a participant who accepted "Accepted"; a pending one "Invited". Sync off, or a
    /// share changed outside Transcribe, is "Paused" (nothing reaches the person until it is fixed).
    public static func make(shareExists: Bool, participants: OwnedShareParticipants?, changedOutside: Bool,
                            syncOn: Bool) -> SharePersonStatus {
        if !syncOn || changedOutside { return .paused }
        guard shareExists, let participants, participants.hasOthers else { return .notInvited }
        return participants.accepted > 0 ? .accepted : .invited
    }
}

/// Who each ready recording and each tag is shared with (`sharing-ui.md` "Kit types"), over plain snapshots so it is
/// pure and runs anywhere. It agrees with `LibraryStore.effectiveShares(recordingID:)` (a test pins it): the effective
/// level is the highest of the person's active rules whose target is the recording, one of its tags or its space
/// (V11: a rule on a space reaches recordings by `spaceID`, never by `tagIDs`; `ShareProjector.reaches`), and only
/// ready recordings are shared. The `affectedBy` functions name the people who lose a copy, or part of one, through a change
/// the owner is about to make, so the prompts can ask first.
public struct SharingIndex: Sendable, Equatable {
    public struct Person: Hashable, Sendable {
        public var id: UUID
        public var label: String
        public init(id: UUID, label: String) { self.id = id; self.label = label }
    }

    public struct Recording: Hashable, Sendable {
        public var id: UUID
        public var isReady: Bool
        public var tagIDs: Set<UUID>
        /// The recording's space (V11), or nil. A rule on a space reaches the recording only through this.
        public var spaceID: UUID?
        public init(id: UUID, isReady: Bool, tagIDs: Set<UUID>, spaceID: UUID? = nil) {
            self.id = id; self.isReady = isReady; self.tagIDs = tagIDs; self.spaceID = spaceID
        }
    }

    public struct Tag: Hashable, Sendable {
        public var id: UUID
        /// As shown: "💼 Work".
        public var name: String
        /// Display order (`Folder.displayOrder`): the index in the list it came in.
        public var order: Int
        /// A space (V11): a rule on it reaches the recordings whose `spaceID` it is, never by their tags.
        public var isSpace: Bool
        public init(id: UUID, name: String, order: Int, isSpace: Bool = false) {
            self.id = id; self.name = name; self.order = order; self.isSpace = isSpace
        }
    }

    public var people: [Person]
    public var rules: [ActiveShareRule]
    public var recordings: [UUID: Recording]
    public var tags: [UUID: Tag]

    public init(people: [Person], rules: [ActiveShareRule], recordings: [Recording], tags: [Tag]) {
        self.people = people
        self.rules = rules
        self.recordings = Dictionary(recordings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.tags = Dictionary(tags.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// The store's people (oldest first), active rules, recordings (ids, stage and tags only) and tags in display
    /// order, read on the main actor. Recordings are read with `propertiesToFetch` (id, stage, tags and the folder
    /// relationship), so transcripts, summaries and peaks are never pulled into memory for it.
    @MainActor public static func read(_ store: LibraryStore) throws -> SharingIndex {
        let people = try store.people().map { Person(id: $0.id, label: $0.label) }
        let rules = try store.activeShareRules()
        var light = FetchDescriptor<TranscribeKit.Recording>()
        light.propertiesToFetch = [\.id, \.stageRaw, \.tagIDs, \.spaceID]
        light.relationshipKeyPathsForPrefetching = [\.folder]
        let recordings = try store.context.fetch(light).map {
            Recording(id: $0.id, isReady: $0.stage == .ready, tagIDs: $0.tagIDSet, spaceID: $0.spaceID)
        }
        // A space is shown by its name ("Work", or "🏠 Home" when the user typed an emoji): spaces draw no default emoji.
        let tags = try store.context.fetch(FetchDescriptor<Folder>()).sorted(by: Folder.displayOrder).enumerated().map {
            let f = $0.element
            let name = f.isSpace ? [f.emoji, f.title].compactMap { $0 }.joined(separator: " ")
                                 : f.displayEmoji + " " + f.title
            return Tag(id: f.id, name: name, order: $0.offset, isSpace: f.isSpace)
        }
        return SharingIndex(people: people, rules: rules, recordings: recordings, tags: tags)
    }

    // MARK: Recordings

    /// Each ready recording that is shared, with one badge per person (in people order).
    public func make() -> [UUID: [ShareBadge]] {
        let spaces = spaceIDs
        var out: [UUID: [ShareBadge]] = [:]
        for r in recordings.values where r.isReady {
            let b = badges(r, spaces: spaces)
            if !b.isEmpty { out[r.id] = b }
        }
        return out
    }

    /// The people a recording is shared with (none for a recording that is not ready or not here).
    public func badges(recordingID: UUID) -> [ShareBadge] {
        guard let r = recordings[recordingID], r.isReady else { return [] }
        return badges(r, spaces: spaceIDs)
    }

    /// The tags here that are spaces: a rule on one reaches recordings by `spaceID` (`ShareProjector.reaches`).
    public var spaceIDs: Set<UUID> { Set(tags.values.filter(\.isSpace).map(\.id)) }

    /// The effective level per person of a recording with `tagIDs` in `spaceID` (as `effectiveShares`, for a ready
    /// recording).
    public func levels(recordingID: UUID, tagIDs: Set<UUID>, spaceID: UUID? = nil) -> [UUID: ShareLevel] {
        let spaces = spaceIDs
        var out: [UUID: ShareLevel] = [:]
        for rule in rules {
            guard ShareProjector.reaches(rule.target, recordingID: recordingID, tagIDs: tagIDs, spaceID: spaceID,
                                         spaceIDs: spaces) else { continue }
            out[rule.personID] = max(out[rule.personID] ?? rule.level, rule.level)
        }
        return out
    }

    /// The effective level per person of `r` as it is now.
    private func levels(of r: Recording) -> [UUID: ShareLevel] {
        levels(recordingID: r.id, tagIDs: r.tagIDs, spaceID: r.spaceID)
    }

    /// The ids of the recordings a rule on `tagID` reaches: by `spaceID` when it is a space, else by `tagIDs`.
    private func recordingIDs(reachedBy tagID: UUID) -> [UUID] {
        let isSpace = spaceIDs.contains(tagID)
        return recordings.values.filter { isSpace ? $0.spaceID == tagID : $0.tagIDs.contains(tagID) }.map(\.id)
            .sorted { $0.uuidString < $1.uuidString }
    }

    private func badges(_ recording: Recording, spaces: Set<UUID>) -> [ShareBadge] {
        let id = recording.id
        var direct: [UUID: ShareLevel] = [:]
        var via: [UUID: [UUID: ShareLevel]] = [:]   // person → tag (or space) → level
        for rule in rules {
            switch rule.target {
            case .recording(let r):
                guard r == id else { continue }
                direct[rule.personID] = max(direct[rule.personID] ?? rule.level, rule.level)
            case .tag(let t):
                guard ShareProjector.reaches(rule.target, recordingID: id, tagIDs: recording.tagIDs,
                                             spaceID: recording.spaceID, spaceIDs: spaces) else { continue }
                via[rule.personID, default: [:]][t] = max(via[rule.personID]?[t] ?? rule.level, rule.level)
            }
        }
        return people.compactMap { person in
            let tagLevels = via[person.id] ?? [:]
            let levels = Array(tagLevels.values) + (direct[person.id].map { [$0] } ?? [])
            guard let level = levels.max() else { return nil }
            let throughTags = tagLevels.compactMap { tagID, level in
                tags[tagID].map { (order: $0.order, via: ShareVia(tagID: tagID, tagName: $0.name, level: level)) }
            }.sorted { $0.order < $1.order }.map(\.via)
            return ShareBadge(personID: person.id, name: person.label, level: level, direct: direct[person.id],
                              via: throughTags)
        }
    }

    // MARK: Tags

    /// Each tag with rules, with one badge per person (the highest of their rules on the tag; `via` empty).
    public func tagBadges() -> [UUID: [ShareBadge]] {
        var levels: [UUID: [UUID: ShareLevel]] = [:]   // tag → person → level
        for rule in rules {
            guard case .tag(let t) = rule.target else { continue }
            levels[t, default: [:]][rule.personID] = max(levels[t]?[rule.personID] ?? rule.level, rule.level)
        }
        return levels.mapValues { byPerson in
            people.compactMap { p in byPerson[p.id].map { ShareBadge(personID: p.id, name: p.label, level: $0) } }
        }.filter { !$0.value.isEmpty }
    }

    // MARK: People

    /// Each person with the number of ready recordings they get and the tags shared with them.
    public func personSummaries() -> [SharePersonSummary] {
        let shared = make()
        return people.map { p in
            let count = shared.values.filter { $0.contains { $0.personID == p.id } }.count
            let tagIDs = Set(rules.compactMap { rule -> UUID? in
                guard rule.personID == p.id, case .tag(let t) = rule.target else { return nil }
                return t
            })
            let names = tagIDs.compactMap { tags[$0] }.sorted { $0.order < $1.order }.map(\.name)
            return SharePersonSummary(id: p.id, label: p.label, recordingCount: count, tagNames: names)
        }
    }

    /// Someone gets a ready recording at the audio level: its audio goes to iCloud and on to them even with Sync
    /// audio off (the privacy wording says so).
    public var sharesAudio: Bool {
        make().values.contains { $0.contains { $0.level == .audio } }
    }

    /// People who get at least one ready recording (the privacy wording's count).
    public var peopleSharedWith: Int {
        let shared = make()
        return Set(shared.values.flatMap { $0.map(\.personID) }).count
    }

    /// The person's rule targets with their levels, tags first (display order), then recordings, as the person detail
    /// lists them; a recording's order is left to the caller (by date).
    public func targets(personID: UUID) -> (tags: [(tag: Tag, level: ShareLevel)], recordings: [(id: UUID, level: ShareLevel)]) {
        var tagLevels: [UUID: ShareLevel] = [:], recordingLevels: [UUID: ShareLevel] = [:]
        for rule in rules where rule.personID == personID {
            switch rule.target {
            case .tag(let t): tagLevels[t] = max(tagLevels[t] ?? rule.level, rule.level)
            case .recording(let r): recordingLevels[r] = max(recordingLevels[r] ?? rule.level, rule.level)
            }
        }
        let t = tagLevels.compactMap { id, level in tags[id].map { (tag: $0, level: level) } }.sorted { $0.tag.order < $1.tag.order }
        let r = recordingLevels.map { (id: $0.key, level: $0.value) }.sorted { $0.id.uuidString < $1.id.uuidString }
        return (t, r)
    }

    // MARK: Who loses a copy

    /// Removing `tagID` from `recordingIDs` (any of the three untag paths): each person whose level of a ready
    /// recording drops, unless another rule keeps it.
    public func affectedBy(untagging tagID: UUID, from recordingIDs: [UUID]) -> [ShareLoss] {
        recordingIDs.flatMap { id -> [ShareLoss] in
            guard let r = recordings[id], r.isReady, r.tagIDs.contains(tagID) else { return [] }
            return losses(recordingID: id, before: levels(of: r),
                          after: levels(recordingID: id, tagIDs: r.tagIDs.subtracting([tagID]), spaceID: r.spaceID))
        }
    }

    /// Setting the person's rule on `target` to `level` (nil: Not shared), as a level menu does: each ready recording
    /// whose effective level for that person drops, with the person's other rules (on the recording, or on its other
    /// tags) kept. For a tag, every ready recording carrying it; for a recording, that one. Empty when nothing drops
    /// (a raise, or a lower rule that another rule outranks), so the change applies at once.
    public func affectedBy(setting personID: UUID, target: ShareTarget, to level: ShareLevel?) -> [ShareLoss] {
        var next = self
        next.rules = rules.filter { !($0.personID == personID && $0.target == target) }
        if let level { next.rules.append(ActiveShareRule(id: UUID(), personID: personID, target: target, level: level)) }
        let ids: [UUID]
        switch target {
        case .recording(let id): ids = [id]
        case .tag(let tagID): ids = recordingIDs(reachedBy: tagID)
        }
        return ids.compactMap { id -> ShareLoss? in
            guard let r = recordings[id], r.isReady, let from = levels(of: r)[personID] else { return nil }
            let to = next.levels(of: r)[personID]
            guard to.map({ $0 < from }) ?? true else { return nil }
            let name = people.first { $0.id == personID }?.label ?? ""
            return ShareLoss(personID: personID, name: name, recordingID: id, from: from, to: to)
        }
    }

    /// The ready recordings carrying `tagID`, or in it when it is a space.
    public func readyCount(taggedWith tagID: UUID) -> Int {
        recordingIDs(reachedBy: tagID).filter { recordings[$0]?.isReady == true }.count
    }

    /// Deleting recordings: everyone who has a copy of one loses it.
    public func affectedBy(deleting recordingIDs: [UUID]) -> [ShareLoss] {
        recordingIDs.flatMap { id -> [ShareLoss] in
            guard let r = recordings[id], r.isReady else { return [] }
            return losses(recordingID: id, before: levels(of: r), after: [:])
        }
    }

    /// Deleting a tag: its rules go and it leaves every recording, so each person whose level of a recording drops.
    /// Deleting a space (`deleteSpace`): its rules go and its recordings move to no space.
    public func affectedBy(deletingTag tagID: UUID) -> [ShareLoss] {
        guard spaceIDs.contains(tagID) else { return affectedBy(untagging: tagID, from: recordingIDs(reachedBy: tagID)) }
        return recordingIDs(reachedBy: tagID).flatMap { id -> [ShareLoss] in
            guard let r = recordings[id], r.isReady else { return [] }
            return losses(recordingID: id, before: levels(of: r),
                          after: levels(recordingID: id, tagIDs: r.tagIDs, spaceID: nil))
        }
    }

    /// Merging `loser` into `survivor`: the core moves the loser's rules (keeping the higher level), so nobody loses
    /// anything; these are the people the loser shares with, whom the merge confirmation names.
    public func affectedBy(merging loser: UUID, into survivor: UUID) -> [ShareBadge] {
        tagBadges()[loser] ?? []
    }

    /// The people of `losses`, once each, in people order.
    public func people(of losses: [ShareLoss]) -> [Person] {
        let ids = Set(losses.map(\.personID))
        return people.filter { ids.contains($0.id) }
    }

    private func losses(recordingID: UUID, before: [UUID: ShareLevel], after: [UUID: ShareLevel]) -> [ShareLoss] {
        people.compactMap { p in
            guard let from = before[p.id] else { return nil }
            let to = after[p.id]
            guard to.map({ $0 < from }) ?? true else { return nil }
            return ShareLoss(personID: p.id, name: p.label, recordingID: recordingID, from: from, to: to)
        }
    }
}
