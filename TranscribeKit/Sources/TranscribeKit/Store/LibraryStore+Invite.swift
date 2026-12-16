import Foundation
import SwiftData
import TranscribeCore

/// Joining an invited person to a voice and a contact (release 2, `contact-sharing-invite.md`). One save.
public extension LibraryStore {
    /// Links the person to the voice (`SharePerson.linkedVoiceProfileID`, synced) and gives the voice the contact
    /// (`VoiceProfile.contactIdentifier`, this device only) when it has none, in one save. A voice that is gone is
    /// skipped (the person stays unlinked); a voice already linked to another contact keeps it; a nil voice changes
    /// nothing about the person's link. Writes nothing that is already so.
    func linkInvitedPerson(_ personID: UUID, voiceProfileID: UUID?, contactIdentifier: String?) throws {
        let p = try person(personID)
        guard let voiceID = voiceProfileID, let voice = try? profile(voiceID) else { return }
        var changed = false
        if p.linkedVoiceProfileID != voiceID { p.linkedVoiceProfileID = voiceID; changed = true }
        if voice.contactIdentifier == nil, let contact = contactIdentifier, !contact.isEmpty {
            voice.contactIdentifier = contact
            changed = true
        }
        if changed { try context.save() }
    }
}
