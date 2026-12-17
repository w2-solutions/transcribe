import Foundation
import SwiftData
import TranscribeCore
import TranscribeKit

// Contacts on the canvas seed (release 2, `contact-sharing.md` "Seed"): `TRANSCRIBE_CONTACTS=canvas-linked` links the
// voice Karan to the fake contact Karan Mehta (board SH-iPhone-Linked), after the seed is applied. The link is the
// voice's local-only `contactIdentifier`, as a pick would write it.
public extension Seeds {
    @MainActor static func linkCanvasContacts(context: ModelContext) throws {
        let karan = Seeds.ID.karan
        var descriptor = FetchDescriptor<VoiceProfile>(predicate: #Predicate { $0.id == karan })
        descriptor.fetchLimit = 1
        guard let profile = try context.fetch(descriptor).first else { return }
        profile.contactIdentifier = FakeContacts.ID.karanMehta
        try context.save()
    }
}
