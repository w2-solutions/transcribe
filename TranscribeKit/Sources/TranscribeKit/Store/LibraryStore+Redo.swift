import Foundation
import SwiftData
import TranscribeCore

// Redo Summary, Tags and Space (`redo-pass.md`, Liam 2026-12-18 chose "Replace, with Undo"): the writes a pass by hand
// makes, through the ordinary tag and space paths so they sync like the user's own, and the Undo that puts back what
// it replaced. Any library recording, whichever device made it (the user asked); shared copies live in `Sharing.store`
// and never reach here.
public extension LibraryStore {
    /// The recording's tags without the spaces an older build put in the list (those are never touched by a redo).
    func redoTagIDs(_ recordingID: UUID) throws -> Set<UUID> {
        let r = try recording(recordingID)
        let index = try tagIndex()
        return currentTagIDs(of: r).filter { index[$0]?.isSpace != true }
    }

    /// Replaces the recording's tags with `tagIDs` (each a tag on this device that is not a space, at most
    /// `TagSuggester.maxTags`, in the order given), keeping any space in the list. Returns the tags before and after,
    /// or nil when nothing changed (the picks are the tags it has, or none was valid).
    @discardableResult
    func replaceTagsByRedo(_ tagIDs: [UUID], recordingID: UUID) throws -> (before: Set<UUID>, after: Set<UUID>)? {
        let r = try recording(recordingID)
        let index = try tagIndex()
        var picked: [UUID] = []
        for id in tagIDs where picked.count < TagSuggester.maxTags && !picked.contains(id) {
            guard let tag = index[id], !tag.isSpace else { continue }
            picked.append(id)
        }
        guard !picked.isEmpty else { return nil }
        let current = currentTagIDs(of: r)
        let spacesInList = current.filter { index[$0]?.isSpace == true }
        let before = current.subtracting(spacesInList)
        let after = Set(picked)
        guard before != after else { return nil }
        if changeTags(of: r, to: spacesInList.union(after), index: index) { try context.save() }
        return (before, after)
    }

    /// The spaces a redo may pick from (space order) and the recording as the person rule reads it, counted as a
    /// candidate whatever its space now (the user asked for the space to be picked again).
    func redoSpaceInput(_ recordingID: UUID) throws -> (spaces: [SpaceItem], recording: SpaceSort.Recording,
                                                       current: UUID?, byHand: Bool) {
        let r = try recording(recordingID)
        let spaces = filingSpaces()
        let known = Set(spaces.map(\.id))
        let input = filingInput(for: r, trigger: .ready, spaces: spaces)
        let candidate = SpaceSort.Recording(id: r.id, title: r.displayTitle, createdAt: r.createdAt, spaceID: nil,
                                            setByHand: false, speakers: input.speakers,
                                            meProfileID: input.meProfileID)
        return (spaces, candidate, r.spaceID.flatMap { known.contains($0) ? $0 : nil }, r.isSpaceSetByHand)
    }

    /// Moves the recording to `spaceID` as filing would (not by hand, so a later rule may move it), even when the user
    /// had put it somewhere by hand: they asked for it to be picked again, and Undo puts it back. Returns the space and
    /// by-hand flag before, or nil when it was already there (or the space has gone).
    @discardableResult
    func moveByRedo(to spaceID: UUID, recordingID: UUID) throws -> (space: UUID?, byHand: Bool)? {
        let r = try recording(recordingID)
        guard filingSpaces().contains(where: { $0.id == spaceID }), r.spaceID != spaceID else { return nil }
        let before = (r.spaceID, r.isSpaceSetByHand)
        r.setSpace(spaceID, byHand: false)
        try context.save()
        return before
    }

    /// Undo of a redo: the tags go back while they are still the ones the redo set, and the space goes back while the
    /// recording is still in the space the redo picked and nobody placed it by hand since. One save. Returns whether
    /// anything was put back.
    @discardableResult
    func undoRedo(_ undo: RedoUndo) throws -> Bool {
        guard let r = try? recording(undo.recordingID) else { return false }
        var changed = false
        if let before = undo.tagsBefore, let after = undo.tagsAfter {
            let index = try tagIndex()
            let current = currentTagIDs(of: r)
            let spacesInList = current.filter { index[$0]?.isSpace == true }
            if current.subtracting(spacesInList) == after {
                changed = changeTags(of: r, to: spacesInList.union(before), index: index) || changed
            }
        }
        if let before = undo.spaceBefore, let after = undo.spaceAfter, r.spaceID == after, !r.isSpaceSetByHand {
            r.setSpace(before.id, byHand: before.byHand)
            changed = true
        }
        if changed { try context.save() }
        return changed
    }
}
