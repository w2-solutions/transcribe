import Foundation
import SwiftData
import TranscribeCore

// Sort Into Spaces (`spaces.md` "Sort into spaces", `Features/SpaceSort.swift`): what the sort reads from the library,
// and the one write that applies the reviewed picks, with what Undo needs. Every library recording is read, whichever
// device made it (the user starts the sort; new recordings still file only on the device that made them). Shared
// copies live in `Sharing.store` and are never read here.

/// What Undo of a sort puts back.
public struct SpaceSortUndo: Equatable, Sendable {
    /// The recordings filed, each with the space it was given.
    public var recordings: [UUID: UUID]
    /// The people given spaces, each with the spaces added.
    public var people: [UUID: Set<UUID>]

    public init(recordings: [UUID: UUID] = [:], people: [UUID: Set<UUID>] = [:]) {
        self.recordings = recordings; self.people = people
    }

    public var isEmpty: Bool { recordings.isEmpty && people.isEmpty }
}

public extension LibraryStore {
    /// The spaces (in space order), the saved people and the finished library recordings, as the sort reads them. A
    /// recording whose space is not here reads as in no space.
    func spaceSortInputs() throws -> (spaces: [SpaceItem], people: [SpaceSort.Person], recordings: [SpaceSort.Recording]) {
        let spaces = filingSpaces()
        let known = Set(spaces.map(\.id))
        let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
        let people = profiles.map { p in
            SpaceSort.Person(id: p.id, name: p.name, isMe: p.isMe, spaceIDs: p.tagIDSet.intersection(known))
        }
        let recordings = try readyRecordings().map { r -> SpaceSort.Recording in
            let input = filingInput(for: r, trigger: .ready, spaces: spaces)
            return SpaceSort.Recording(id: r.id, title: r.displayTitle, createdAt: r.createdAt,
                                       spaceID: r.spaceID.flatMap { known.contains($0) ? $0 : nil },
                                       setByHand: r.isSpaceSetByHand, speakers: input.speakers,
                                       meProfileID: input.meProfileID)
        }
        return (spaces, people, recordings)
    }

    /// What the model reads for one recording (`SpaceSort.modelText`): its summary's text, else the start of its
    /// transcript with speaker names, as summaries read it. nil when it has neither.
    func spaceSortText(recordingID: UUID) throws -> String? {
        let r = try recording(recordingID)
        let input = SummaryInputs.make(SummaryInputs.source(r))
        var summary: RecordingSummary?
        if case .ready(let s) = r.storedSummary { summary = s }
        return SpaceSort.modelText(summary: summary, transcriptLines: input.lines.map(\.rendered))
    }

    /// Applies the reviewed picks in one save: each person gains the spaces picked for them (keeping the others), and
    /// each recording still in no space and not placed by hand goes into its picked space, as filing writes it (not by
    /// hand, so a later naming may still move it). Picks naming a space, person or recording that has gone are passed
    /// over. Returns what Undo needs (only what was written).
    @discardableResult
    func applySpaceSort(people: [SpaceSort.PersonPick], recordings: [SpaceSort.RecordingPick]) throws -> SpaceSortUndo {
        let known = Set(filingSpaces().map(\.id))
        var undo = SpaceSortUndo()
        var changed = false
        if !people.isEmpty {
            let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
            let byID = Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for pick in people {
                guard let p = byID[pick.id] else { continue }
                let added = Set(pick.spaceIDs).intersection(known).subtracting(p.tagIDSet)
                guard !added.isEmpty else { continue }
                if changeVoiceTags(of: p, to: p.tagIDSet.union(added)) {
                    undo.people[p.id] = added
                    changed = true
                }
            }
        }
        for pick in recordings where known.contains(pick.spaceID) {
            guard let r = try? recording(pick.id), !r.isSpaceSetByHand,
                  r.spaceID.map({ !known.contains($0) }) ?? true else { continue }
            r.setSpace(pick.spaceID, byHand: false)
            undo.recordings[r.id] = pick.spaceID
            changed = true
        }
        if changed { try context.save() }
        return undo
    }

    /// Undoes a sort: each recording still in the space the sort gave it, and not placed by hand since, goes back to no
    /// space; each person loses the spaces the sort added. One save. (A recording from before spaces had its space
    /// fields unwritten; it is left "filed by the app, in no space", since a cleared field never syncs.)
    func undoSpaceSort(_ undo: SpaceSortUndo) throws {
        var changed = false
        for (id, space) in undo.recordings {
            guard let r = try? recording(id), r.spaceID == space, !r.isSpaceSetByHand else { continue }
            r.setSpace(nil, byHand: false)
            changed = true
        }
        if !undo.people.isEmpty {
            let profiles = try context.fetch(FetchDescriptor<VoiceProfile>())
            for p in profiles {
                guard let added = undo.people[p.id] else { continue }
                changed = changeVoiceTags(of: p, to: p.tagIDSet.subtracting(added)) || changed
            }
        }
        if changed { try context.save() }
    }
}
