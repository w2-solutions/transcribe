import Foundation
import Observation
import TranscribeCore

/// Contacts as the app's screens use them (release 2, tranches 4.1 and 4.2; `contact-sharing.md`): reads a voice's
/// linked contact live through `ContactsAccess`, links and unlinks it (`VoiceProfile.contactIdentifier`, device only),
/// and tells views when Contacts changed so what they show stays up to date. `AppEnvironment.contacts`; nil on the Mac
/// (decision 6) and in test runs that do not ask for contacts.
///
/// Nothing here stores a detail of a contact: every read goes to Contacts, and only the identifier is kept, on the
/// voice, on this device.
@MainActor @Observable
public final class ContactBook {
    @ObservationIgnored public let access: any ContactsAccess
    @ObservationIgnored private let store: LibraryStore
    /// Bumped when Contacts changes (or access does): views that read a contact through this book read it again.
    public private(set) var revision = 0
    /// What iOS lets Transcribe read, as last read.
    public private(set) var authorization: ContactsAuthorization

    public init(access: any ContactsAccess, store: LibraryStore) {
        self.access = access
        self.store = store
        self.authorization = access.authorization
        access.onChange = { [weak self] in self?.contactsChanged() }
    }

    /// Contacts changed outside Transcribe (an edit, a deletion, a new limited grant).
    public func contactsChanged() {
        authorization = access.authorization
        revision += 1
    }

    /// Asks iOS for access when it was never asked; says what is granted now.
    @discardableResult
    public func requestAccess() async -> ContactsAuthorization {
        let result = await access.requestAccess()
        authorization = result
        revision += 1
        return result
    }

    /// What a pick shows first for `query` (`ContactPickStep.decide`).
    public func pickStep(query: String) -> ContactPickStep {
        authorization = access.authorization
        let matches = authorization == .limited ? access.contacts(matching: query).count : 0
        return ContactPickStep.decide(authorization: authorization, usesSystemPicker: access.usesSystemPicker,
                                      accessibleMatches: matches)
    }

    // MARK: Reading (live)

    /// One contact by identifier, read now; nil when it was deleted or can no longer be read.
    public func card(identifier: String) -> ContactCard? {
        _ = revision
        return access.contact(identifier: identifier)
    }

    /// A voice's linked contact, read now; nil when the voice has none, or its contact reads as none.
    public func card(for profile: VoiceProfile) -> ContactCard? {
        guard let id = profile.contactIdentifier, !id.isEmpty else { return nil }
        return card(identifier: id)
    }

    /// The contacts Transcribe may read that match `query`.
    public func contacts(matching query: String) -> [ContactCard] {
        _ = revision
        return access.contacts(matching: query)
    }

    /// Each linked voice's contact's full name ("Karan Mehta · in Contacts" in the share sheet), by voice id.
    public func contactNames(for profiles: [VoiceProfile]) -> [UUID: String] {
        var out: [UUID: String] = [:]
        for profile in profiles {
            if let name = card(for: profile)?.fullName, !name.isEmpty { out[profile.id] = name }
        }
        return out
    }

    /// The voice this contact is linked to on this device, if any.
    public func profileID(forContact identifier: String) -> UUID? {
        try? store.profileID(linkedTo: identifier)
    }

    // MARK: Linking (device only)

    /// Links `identifier` to the voice (any other voice linked to it lets it go, in the same save).
    public func link(_ identifier: String, toProfile profileID: UUID) throws {
        try store.setContact(identifier, forProfile: profileID)
        revision += 1
    }

    /// Unlink Contact: the voice keeps everything else.
    public func unlink(profile profileID: UUID) throws {
        try store.setContact(nil, forProfile: profileID)
        revision += 1
    }
}
