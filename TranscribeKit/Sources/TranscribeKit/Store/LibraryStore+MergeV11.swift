import Foundation
import SwiftData
import TranscribeCore

// Merging two people, the V11 part (`people.md`, `schema-v11.md` "Notes for the features that use these fields"):
// `mergeProfiles(source:into:)` calls `carryV11Links(from:into:)` before it deletes the merged voice, so the survivor
// keeps the merged voice's contact and the people you share with stay joined to a voice. Spaces need nothing here: they
// are in `VoiceProfile.tagIDs`, which the merge already unions.

extension LibraryStore {
    /// Carries what joins the merged voice `source` to other things over to the survivor `target`. Does not save; the
    /// merge's own save writes it.
    ///
    /// - `contactIdentifier` (device only, never synced): the survivor takes the merged voice's when it has none; a
    ///   survivor's own contact always wins. Its synced fingerprints (`contactKeys`, V12) follow the same rule: the
    ///   survivor takes the merged voice's only when it has no link of its own, so the merge reaches the other devices.
    /// - Every `SharePerson` linked to `source` is linked to `target` instead (`linkedVoiceProfileID`, which syncs as the
    ///   person's `voiceProfileID`). A person already linked to `target` is left as it is, so two people can end up
    ///   joined to one voice (neither is unlinked: that would lose what the user chose).
    func carryV11Links(from source: VoiceProfile, into target: VoiceProfile) throws {
        let targetHadKeys = !(target.contactKeys ?? []).isEmpty
        if target.contactIdentifier == nil, let contact = source.contactIdentifier {
            target.contactIdentifier = contact
        }
        if !targetHadKeys, let keys = source.contactKeys, !keys.isEmpty,
           target.contactIdentifier == nil || target.contactIdentifier == source.contactIdentifier {
            target.contactKeys = keys
        }
        let sourceID = source.id, targetID = target.id
        for person in try context.fetch(FetchDescriptor<SharePerson>())
        where person.linkedVoiceProfileID == sourceID {
            person.linkedVoiceProfileID = targetID
        }
    }
}
