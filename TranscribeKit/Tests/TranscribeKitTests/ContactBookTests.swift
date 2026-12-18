import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// A voice's contact (release 2, tranches 4.1 and 4.2; `contact-sharing.md`): `ContactBook` over `FakeContacts` and a
/// real store. Only the identifier is kept, on the voice, on this device; every detail is read live, a deleted
/// contact reads as no contact and nothing else changes, one contact belongs to one voice.
@Suite("ContactBook")
@MainActor
struct ContactBookTests {
    private func harness(_ contacts: FakeContacts = FakeContacts()) throws -> (WP3Harness, ContactBook, FakeContacts) {
        let h = try WP3Harness()
        try h.seed(.library)
        return (h, ContactBook(access: contacts, store: h.store), contacts)
    }

    private func profile(_ h: WP3Harness, _ id: UUID) throws -> VoiceProfile {
        var descriptor = FetchDescriptor<VoiceProfile>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try #require(try h.context.fetch(descriptor).first)
    }

    @Test func linkingKeepsOnlyTheIdentifierAndReadsLive() throws {
        let (h, book, contacts) = try harness()
        defer { h.cleanup() }
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.karan)
        let karan = try profile(h, Seeds.ID.karan)
        #expect(karan.contactIdentifier == FakeContacts.ID.karanMehta)
        #expect(book.card(for: karan)?.fullName == "Karan Mehta")
        #expect(karan.name == "Karan", "linking never renames")

        let before = book.revision
        contacts.edit(FakeContacts.ID.karanMehta) { $0.organisation = "Harbour Build" }
        #expect(book.revision == before + 1, "a change in Contacts tells the views")
        #expect(book.card(for: karan)?.company == "Harbour Build")
    }

    @Test func aDeletedContactReadsAsNoneAndChangesNothingElse() throws {
        let (h, book, contacts) = try harness()
        defer { h.cleanup() }
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.karan)
        contacts.delete(FakeContacts.ID.karanMehta)
        let karan = try profile(h, Seeds.ID.karan)
        #expect(book.card(for: karan) == nil)
        #expect(karan.contactIdentifier == FakeContacts.ID.karanMehta, "the link stays; it reads as no contact")
        #expect(karan.name == "Karan")
        #expect(book.contactNames(for: [karan]).isEmpty)
    }

    @Test func unlinkClearsTheIdentifierOnly() throws {
        let (h, book, _) = try harness()
        defer { h.cleanup() }
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.karan)
        let samples = try profile(h, Seeds.ID.karan).sortedSamples.count
        try book.unlink(profile: Seeds.ID.karan)
        let karan = try profile(h, Seeds.ID.karan)
        #expect(karan.contactIdentifier == nil)
        #expect(karan.sortedSamples.count == samples)
        #expect(book.card(for: karan) == nil)
    }

    @Test func oneContactBelongsToOneVoice() throws {
        let (h, book, _) = try harness()
        defer { h.cleanup() }
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.karan)
        #expect(book.profileID(forContact: FakeContacts.ID.karanMehta) == Seeds.ID.karan)
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.liam)
        #expect(try profile(h, Seeds.ID.karan).contactIdentifier == nil)
        #expect(try profile(h, Seeds.ID.liam).contactIdentifier == FakeContacts.ID.karanMehta)
        #expect(book.profileID(forContact: FakeContacts.ID.karanMehta) == Seeds.ID.liam)
        #expect(book.profileID(forContact: FakeContacts.ID.danaWhite) == nil)
        #expect(book.profileID(forContact: "") == nil)
    }

    @Test func anEmptyIdentifierUnlinksAndAnUnknownVoiceThrows() throws {
        let (h, book, _) = try harness()
        defer { h.cleanup() }
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.karan)
        try h.store.setContact("", forProfile: Seeds.ID.karan)
        #expect(try profile(h, Seeds.ID.karan).contactIdentifier == nil)
        #expect(throws: (any Error).self) { try book.link(FakeContacts.ID.karanMehta, toProfile: UUID()) }
    }

    @Test func theShareSheetsContactNamesAreByVoice() throws {
        let (h, book, _) = try harness()
        defer { h.cleanup() }
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.karan)
        let profiles = try h.context.fetch(FetchDescriptor<VoiceProfile>())
        #expect(book.contactNames(for: profiles) == [Seeds.ID.karan: "Karan Mehta"])
    }

    @Test func limitedAccessReadsOnlyWhatWasChosen() throws {
        let contacts = FakeContacts(authorization: .limited, limitedTo: [FakeContacts.ID.karanMehta])
        let (h, book, _) = try harness(contacts)
        defer { h.cleanup() }
        #expect(book.contacts(matching: "").map(\.identifier) == [FakeContacts.ID.karanMehta])
        #expect(book.card(identifier: FakeContacts.ID.priyaNair) == nil)
        // The fake is no system picker: its own list, never Apple's.
        #expect(book.pickStep(query: "Karan") == .list(offersMore: false))
        try book.link(FakeContacts.ID.priyaNair, toProfile: Seeds.ID.karan)
        let karan = try profile(h, Seeds.ID.karan)
        #expect(book.card(for: karan) == nil, "outside the grant reads as no contact")
        contacts.limitedTo.insert(FakeContacts.ID.priyaNair)
        contacts.onChange?()
        #expect(book.card(for: karan)?.fullName == "Priya Nair")
    }

    @Test func accessIsAskedOnlyWhenNeverAsked() async throws {
        let contacts = FakeContacts(authorization: .notDetermined)
        let (h, book, _) = try harness(contacts)
        defer { h.cleanup() }
        #expect(book.pickStep(query: "") == .askAccess)
        #expect(book.contacts(matching: "").isEmpty)
        #expect(await book.requestAccess() == .full)
        #expect(book.authorization == .full)
        #expect(book.pickStep(query: "") == .list(offersMore: false))
        _ = await book.requestAccess()
        #expect(contacts.requests == 2)
        #expect(contacts.authorization == .full)

        let denied = FakeContacts(authorization: .denied)
        let (h2, book2, _) = try harness(denied)
        defer { h2.cleanup() }
        #expect(book2.pickStep(query: "Karan") == .denied)
        #expect(await book2.requestAccess() == .denied, "denied is never turned into a grant")
    }

    @Test func theFakeSearchesByNameIgnoringCaseAndAccents() {
        let contacts = FakeContacts()
        #expect(contacts.contacts(matching: "karan").map(\.fullName) == ["Karan Mehta", "Karan Singh", "Karanjit Dhillon"])
        #expect(contacts.contacts(matching: "PRÍYA").map(\.fullName) == ["Priya Nair"])
        #expect(contacts.contacts(matching: "").count == FakeContacts.canvasPeople.count)
    }

    @Test func theCanvasLinkSeedLinksKaranToKaranMehta() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.library)
        try Seeds.linkCanvasContacts(context: h.context)
        #expect(try profile(h, Seeds.ID.karan).contactIdentifier == FakeContacts.ID.karanMehta)
    }

    // MARK: Fingerprints (V12, `contact-sync.md`)

    @Test func linkWritesTheContactsFingerprintsAndUnlinkClearsThem() throws {
        let (h, book, _) = try harness()
        defer { h.cleanup() }
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.karan)
        #expect(try profile(h, Seeds.ID.karan).contactKeys == ContactKeys.make(FakeContacts.canvasPeople[0]))
        try book.unlink(profile: Seeds.ID.karan)
        let karan = try profile(h, Seeds.ID.karan)
        #expect(karan.contactKeys == [] && karan.contactIdentifier == nil, "[] is the unlink the other devices get")
        // Moving a contact to another voice clears the first voice's keys too.
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.karan)
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.liam)
        #expect(try profile(h, Seeds.ID.karan).contactKeys == [])
        #expect(try profile(h, Seeds.ID.liam).contactKeys == ContactKeys.make(FakeContacts.canvasPeople[0]))
    }

    /// A contact this device cannot read (outside a limited grant) links with unknown keys, so reconcile never moves
    /// the voice back to the contact it had before; the keys are written once it reads.
    @Test func anUnreadableContactLinksWithUnknownKeys() throws {
        let contacts = FakeContacts(authorization: .limited, limitedTo: [FakeContacts.ID.karanMehta])
        let (h, book, _) = try harness(contacts)
        defer { h.cleanup() }
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.karan)
        try book.link(FakeContacts.ID.priyaNair, toProfile: Seeds.ID.karan)
        #expect(try profile(h, Seeds.ID.karan).contactKeys == nil)
        #expect(!book.reconcile())
        #expect(try profile(h, Seeds.ID.karan).contactIdentifier == FakeContacts.ID.priyaNair)
        contacts.limitedTo.insert(FakeContacts.ID.priyaNair)
        contacts.onChange?()
        #expect(try profile(h, Seeds.ID.karan).contactKeys == ContactKeys.make(FakeContacts.canvasPeople[3]))
    }

    /// Editing the linked contact's number on this device keeps the link: the name still matches.
    @Test func editingTheLinkedContactKeepsTheLink() throws {
        let (h, book, contacts) = try harness()
        defer { h.cleanup() }
        try book.link(FakeContacts.ID.karanMehta, toProfile: Seeds.ID.karan)
        contacts.edit(FakeContacts.ID.karanMehta) {
            $0.phones = [ContactAddress(label: "mobile", value: "0400 999 888")]
            $0.emails = []
        }
        #expect(try profile(h, Seeds.ID.karan).contactIdentifier == FakeContacts.ID.karanMehta)
    }
}
