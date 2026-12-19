import Foundation
import TranscribeCore
import TranscribeKit

/// Contacts for tests and UI tests (release 2, `contact-sharing.md`): a scripted address book with an authorization
/// state, behind `ContactsAccess`. It never touches the device's Contacts. Picking with it shows Transcribe's own list
/// (`usesSystemPicker` false).
///
/// UI tests choose it with `TRANSCRIBE_CONTACTS` (`FakeContactsScenario`): `canvas` (full access to the people below),
/// `canvas-linked` (the same, with the canvas seed's voice Karan linked to Karan Mehta), `ask` (not asked yet; asking
/// grants full access), `limited` (limited access holding Karan Mehta only), `denied`.
@MainActor
public final class FakeContacts: ContactsAccess {
    public var authorization: ContactsAuthorization
    /// What `requestAccess()` grants when access was never asked.
    public var grantOnRequest: ContactsAuthorization
    /// Every contact in the fake address book.
    public var people: [ContactCard]
    /// With limited access: the identifiers chosen for Transcribe.
    public var limitedTo: Set<String>
    public var onChange: (@MainActor () -> Void)?
    public private(set) var requests = 0

    public var usesSystemPicker: Bool { false }

    public init(people: [ContactCard] = FakeContacts.canvasPeople, authorization: ContactsAuthorization = .full,
                grantOnRequest: ContactsAuthorization = .full, limitedTo: Set<String> = []) {
        self.people = people
        self.authorization = authorization
        self.grantOnRequest = grantOnRequest
        self.limitedTo = limitedTo
    }

    public func requestAccess() async -> ContactsAuthorization {
        requests += 1
        if authorization == .notDetermined { authorization = grantOnRequest }
        return authorization
    }

    public func contact(identifier: String) -> ContactCard? {
        readable.first { $0.identifier == identifier }
    }

    public func contacts(matching query: String) -> [ContactCard] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = q.isEmpty ? readable : readable.filter {
            $0.fullName.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return found.sorted { $0.fullName.localizedCaseInsensitiveCompare($1.fullName) == .orderedAscending }
    }

    /// Every contact Transcribe may read (V12 reconcile), counted in `everyContactReads`.
    public func everyContact() -> [ContactCard] {
        everyContactReads += 1
        return readable
    }

    /// New Contact…: adds the contact (and, with limited access, to what Transcribe may read).
    public func createContact(_ draft: NewContactDraft) throws -> ContactCard {
        guard authorization == .full || authorization == .limited else { throw NewContactError.accessDenied }
        created += 1
        let card = draft.card(identifier: "fake-contact-new-\(created)")
        people.append(card)
        if authorization == .limited { limitedTo.insert(card.identifier) }
        onChange?()
        return card
    }

    /// How many contacts `createContact` made.
    public private(set) var created = 0

    /// How many times `everyContact()` was read (a link that found no contact is not looked for again each sync).
    public private(set) var everyContactReads = 0

    /// Changes a contact as if it were edited in Contacts, and says so.
    public func edit(_ identifier: String, _ change: (inout ContactCard) -> Void) {
        guard let i = people.firstIndex(where: { $0.identifier == identifier }) else { return }
        change(&people[i])
        onChange?()
    }

    /// Deletes a contact as if in Contacts, and says so.
    public func delete(_ identifier: String) {
        people.removeAll { $0.identifier == identifier }
        onChange?()
    }

    private var readable: [ContactCard] {
        switch authorization {
        case .full: people
        case .limited: people.filter { limitedTo.contains($0.identifier) }
        case .notDetermined, .denied: []
        }
    }

    // MARK: The canvas address book (boards SH-iPhone-Contacts, SH-iPhone-Linked)

    public enum ID {
        public static let karanMehta = "fake-contact-karan-mehta"
        public static let karanSingh = "fake-contact-karan-singh"
        public static let karanjitDhillon = "fake-contact-karanjit-dhillon"
        public static let priyaNair = "fake-contact-priya-nair"
        public static let samCarter = "fake-contact-sam-carter"
        public static let danaWhite = "fake-contact-dana-white"
    }

    public static let canvasPeople: [ContactCard] = [
        ContactCard(identifier: ID.karanMehta, givenName: "Karan", familyName: "Mehta", organisation: "Northside Build",
                    jobTitle: "Site lead",
                    phones: [ContactAddress(label: "mobile", value: "+61 412 555 018")],
                    emails: [ContactAddress(label: "work", value: "karan@northside.build")]),
        ContactCard(identifier: ID.karanSingh, givenName: "Karan", familyName: "Singh",
                    phones: [ContactAddress(label: "mobile", value: "+61 413 555 207")]),
        ContactCard(identifier: ID.karanjitDhillon, givenName: "Karanjit", familyName: "Dhillon",
                    organisation: "Harbour Physio",
                    emails: [ContactAddress(label: "work", value: "karanjit@harbourphysio.example")]),
        ContactCard(identifier: ID.priyaNair, givenName: "Priya", familyName: "Nair", organisation: "Harbour Physio",
                    jobTitle: "Physiotherapist",
                    phones: [ContactAddress(label: "work", value: "+61 2 5550 1234"),
                             ContactAddress(label: "mobile", value: "+61 414 555 321")],
                    emails: [ContactAddress(label: "work", value: "priya@harbourphysio.example")]),
        ContactCard(identifier: ID.samCarter, givenName: "Sam", familyName: "Carter",
                    emails: [ContactAddress(label: "home", value: "sam.carter@example.com")]),
        ContactCard(identifier: ID.danaWhite, givenName: "Dana", familyName: "White",
                    phones: [ContactAddress(label: "mobile", value: "+61 415 555 642")]),
    ]
}

/// `TRANSCRIBE_CONTACTS` in UI-test and fake-engine runs (`Composition.contactsAccess`).
public struct FakeContactsScenario: Sendable, Equatable {
    public var authorization: ContactsAuthorization
    public var limitedTo: Set<String>
    /// The canvas seed's voice Karan is linked to Karan Mehta once the seed is applied (`Seeds.linkCanvasContacts`).
    public var linksCanvasVoices: Bool

    /// nil for an unset or unknown value: no contacts at all in that run (the contact rows stay hidden).
    public init?(_ raw: String?) {
        let key = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "canvas": self.init(authorization: .full, limitedTo: [], linksCanvasVoices: false)
        case "canvas-linked": self.init(authorization: .full, limitedTo: [], linksCanvasVoices: true)
        case "ask": self.init(authorization: .notDetermined, limitedTo: [], linksCanvasVoices: false)
        case "limited": self.init(authorization: .limited, limitedTo: [FakeContacts.ID.karanMehta], linksCanvasVoices: false)
        case "denied": self.init(authorization: .denied, limitedTo: [], linksCanvasVoices: false)
        default: return nil
        }
    }

    public init(authorization: ContactsAuthorization, limitedTo: Set<String>, linksCanvasVoices: Bool) {
        self.authorization = authorization
        self.limitedTo = limitedTo
        self.linksCanvasVoices = linksCanvasVoices
    }

    @MainActor
    public func makeContacts() -> FakeContacts {
        FakeContacts(authorization: authorization, grantOnRequest: .full, limitedTo: limitedTo)
    }
}
