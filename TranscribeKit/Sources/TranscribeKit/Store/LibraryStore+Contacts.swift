import Foundation
import SwiftData
import TranscribeCore

// A voice's Apple Contacts link (release 2, tranche 4.2; `contact-sharing.md`, `schema-v11.md`; synced from V12,
// `contact-sync.md`). Two fields: `VoiceProfile.contactIdentifier`, this device's `CNContact.identifier` (device only:
// in no sync group, the projector or the codec, so writing it alone queues nothing), and `VoiceProfile.contactKeys`
// (V12), the contact's fingerprints (`ContactKeys`), which sync so the other devices find the same person. Link and
// Unlink write both; `ContactBook.reconcile()` writes only the identifier (or, once, the keys of a link made before
// V12). Called through `ContactBook`.

public extension LibraryStore {
    /// Links `identifier` to the voice, or unlinks it (nil or empty), on this device only: the identifier, never the
    /// synced keys. One contact is linked to one voice on this device: any other voice that held it lets it go in the
    /// same save. Writes nothing that is already so.
    func setContact(_ identifier: String?, forProfile profileID: UUID) throws {
        let target = try profile(profileID)
        let value = identifier.flatMap { $0.isEmpty ? nil : $0 }
        if try writeContact(value, to: target) { try context.save() }
    }

    /// Link a Contact… (and From Contacts…, and a speaker's Invite…): the identifier here and the contact's keys for the
    /// user's other devices, in one save. Another voice that held the contact here lets it go, and its keys are cleared
    /// (`[]`, which syncs), since the contact is now this voice's.
    func linkContact(_ identifier: String, keys: [String], toProfile profileID: UUID) throws {
        let target = try profile(profileID)
        guard !identifier.isEmpty else { return try unlinkContact(profile: profileID) }
        var changed = false
        for other in try context.fetch(FetchDescriptor<VoiceProfile>())
        where other.id != profileID && other.contactIdentifier == identifier {
            other.contactIdentifier = nil
            if other.contactKeys != nil, other.contactKeys != [] { other.contactKeys = [] }
            changed = true
        }
        if try writeContact(identifier, to: target) { changed = true }
        // No keys (a contact this device cannot read now, as one outside a limited grant): the keys are left unknown
        // here, which never syncs, so no older link is found again over this one; `reconcile()` writes them once the
        // contact reads.
        let sorted: [String]? = ContactKeys.normalised(keys).isEmpty ? nil : ContactKeys.normalised(keys)
        if target.contactKeys != sorted {
            target.contactKeys = sorted
            changed = true
        }
        if changed { try context.save() }
    }

    /// Unlink Contact: here, and on the user's other devices (the keys become `[]`, which syncs as the unlink).
    func unlinkContact(profile profileID: UUID) throws {
        let target = try profile(profileID)
        // Nothing to unlink here or elsewhere: write nothing, so nothing syncs.
        guard target.contactIdentifier != nil || !(target.contactKeys ?? []).isEmpty else { return }
        target.contactIdentifier = nil
        target.contactKeys = []
        try context.save()
    }

    /// The keys of a link made before V12 (or by Invite, or carried by a merge), written once by
    /// `ContactBook.reconcile()` so the link reaches the other devices. Writes nothing when the voice already has keys
    /// (even `[]`) or `keys` is empty.
    func setContactKeysIfUnset(_ keys: [String], forProfile profileID: UUID) throws {
        let target = try profile(profileID)
        let sorted = ContactKeys.normalised(keys)
        guard target.contactKeys == nil, !sorted.isEmpty else { return }
        target.contactKeys = sorted
        try context.save()
    }

    /// The voice linked to this contact on this device, if any.
    func profileID(linkedTo identifier: String) throws -> UUID? {
        guard !identifier.isEmpty else { return nil }
        let wanted: String? = identifier
        var descriptor = FetchDescriptor<VoiceProfile>(predicate: #Predicate { $0.contactIdentifier == wanted })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first?.id
    }

    /// Every saved voice, for `ContactBook.reconcile()`.
    func profilesForContacts() throws -> [VoiceProfile] {
        try context.fetch(FetchDescriptor<VoiceProfile>(sortBy: [SortDescriptor(\.createdAt)]))
    }

    /// Writes the identifier (nil unlinks) with the one-contact-per-voice rule; does not save. Returns whether anything
    /// changed.
    private func writeContact(_ value: String?, to target: VoiceProfile) throws -> Bool {
        var changed = false
        if let value {
            for other in try context.fetch(FetchDescriptor<VoiceProfile>())
            where other.id != target.id && other.contactIdentifier == value {
                other.contactIdentifier = nil
                changed = true
            }
        }
        if target.contactIdentifier != value {
            target.contactIdentifier = value
            changed = true
        }
        return changed
    }
}
