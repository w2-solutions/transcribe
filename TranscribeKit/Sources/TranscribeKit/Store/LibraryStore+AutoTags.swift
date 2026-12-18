import Foundation
import SwiftData
import TranscribeCore

/// Automatic tags (`auto-tags.md`): the tags a model may pick from, whether a recording already has tags, and the write
/// of the picked ones through the ordinary tag path (`changeTags`), so they sync exactly like tags the user chose. No new
/// field and no marker: a recording gets automatic tags only when its first summary is written here and it has none.
public extension LibraryStore {
    /// The user's tags a model may pick from: every tag on this device that is not a space and has a title, one per
    /// title (the oldest of tags that share one, `Folder.olderFirst`, as the store's own name matching picks), in display
    /// order (`Folder.displayOrder`), each as its id and its title without the emoji.
    func autoTagChoices() throws -> [AutoTagChoice] {
        let tags = try context.fetch(FetchDescriptor<Folder>())
            .filter { !$0.isSpace && !Folder.titleKey($0.name).isEmpty }
            .sorted(by: Folder.olderFirst)
        var byTitle: [String: Folder] = [:]
        for tag in tags where byTitle[Folder.titleKey(tag.name)] == nil { byTitle[Folder.titleKey(tag.name)] = tag }
        return byTitle.values.sorted(by: Folder.displayOrder).map {
            AutoTagChoice(id: $0.id, title: $0.title, description: $0.tagDescription)
        }
    }

    /// Whether the recording carries a tag: any id in its list (or its folder, written or derived, or a folder that has
    /// not arrived) other than a space this device knows. A tag that has not arrived here counts: the user chose it on
    /// another device.
    func recordingHasTags(_ recordingID: UUID) throws -> Bool {
        let r = try recording(recordingID)
        return hasTags(r, index: try tagIndex())
    }

    /// Adds the picked tags (at most `TagSuggester.maxTags`, each a tag on this device that is not a space, in the order
    /// given) to the recording in one save, only while it still has no tags (`recordingHasTags`): a tag the user chose
    /// meanwhile always wins. Returns the ids written; empty when nothing was written.
    @discardableResult
    func applyAutoTags(_ tagIDs: [UUID], toRecording recordingID: UUID) throws -> [UUID] {
        let r = try recording(recordingID)
        let index = try tagIndex()
        guard !hasTags(r, index: index) else { return [] }
        var picked: [UUID] = []
        for id in tagIDs where picked.count < TagSuggester.maxTags && !picked.contains(id) {
            guard let tag = index[id], !tag.isSpace else { continue }
            picked.append(id)
        }
        guard !picked.isEmpty else { return [] }
        // A space an older build put in the list stays where it is; the picked tags join it.
        if changeTags(of: r, to: currentTagIDs(of: r).union(picked), index: index) { try context.save() }
        return picked
    }

    /// `recordingHasTags` over a tag index already read.
    internal func hasTags(_ r: Recording, index: [UUID: Folder]) -> Bool {
        currentTagIDs(of: r).contains { index[$0]?.isSpace != true }
    }
}
