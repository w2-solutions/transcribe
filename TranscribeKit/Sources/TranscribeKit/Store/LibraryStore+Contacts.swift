import Foundation
import SwiftData
import TranscribeCore

// A voice's Apple Contacts link (release 2, tranche 4.2; `contact-sharing.md`, `schema-v11.md`):
// `VoiceProfile.contactIdentifier`, device only. It is in no sync group, the projector or the codec, so writing it
// queues nothing (`SyncSpaceFieldsTests.aVoicesContactIdentifierNeverSyncs`). Called through `ContactBook`.

public extension LibraryStore {
    /// Links `identifier` to the voice, or unlinks it (nil or empty). One contact is linked to one voice on this
    /// device: any other voice that held it lets it go in the same save. Writes nothing that is already so.
    func setContact(_ identifier: String?, forProfile profileID: UUID) throws {
        let target = try profile(profileID)
        let value = identifier.flatMap { $0.isEmpty ? nil : $0 }
        var changed = false
        if let value {
            for other in try context.fetch(FetchDescriptor<VoiceProfile>())
            where other.id != profileID && other.contactIdentifier == value {
                other.contactIdentifier = nil
                changed = true
            }
        }
        if target.contactIdentifier != value {
            target.contactIdentifier = value
            changed = true
        }
        if changed { try context.save() }
    }

    /// The voice linked to this contact on this device, if any.
    func profileID(linkedTo identifier: String) throws -> UUID? {
        guard !identifier.isEmpty else { return nil }
        let wanted: String? = identifier
        var descriptor = FetchDescriptor<VoiceProfile>(predicate: #Predicate { $0.contactIdentifier == wanted })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first?.id
    }
}
