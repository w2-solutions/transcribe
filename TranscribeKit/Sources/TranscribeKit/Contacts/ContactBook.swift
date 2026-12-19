import Foundation
import Observation
import TranscribeCore

/// Contacts as the app's screens use them (release 2, tranches 4.1 and 4.2; `contact-sharing.md`; the Mac and synced
/// links from V12, `contact-sync.md`): reads a voice's linked contact live through `ContactsAccess`, links and unlinks
/// it (`VoiceProfile.contactIdentifier` on this device, `VoiceProfile.contactKeys` for the others), finds the contact a
/// link made on another device names (`reconcile()`), and tells views when Contacts changed so what they show stays up
/// to date. `AppEnvironment.contacts`; nil in test runs that do not ask for contacts.
///
/// Nothing here stores a detail of a contact: every read goes to Contacts; only the identifier is kept, on the voice,
/// on this device, and the fingerprints, which name no detail in readable form.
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

    /// Contacts changed outside Transcribe (an edit, a deletion, a new limited grant): what is shown is read again, and
    /// links from other devices that found no contact here are looked for again.
    public func contactsChanged() {
        authorization = access.authorization
        revision += 1
        unresolved = [:]
        reconcile()
    }

    /// Asks iOS for access when it was never asked; says what is granted now.
    @discardableResult
    public func requestAccess() async -> ContactsAuthorization {
        let result = await access.requestAccess()
        authorization = result
        revision += 1
        unresolved = [:]
        reconcile()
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

    // MARK: New Contact…

    /// Saves a new contact to Contacts, asking for access first when it was never asked, and returns it as Contacts
    /// holds it. Throws `NewContactError.accessDenied` when access is off.
    public func createContact(_ draft: NewContactDraft) async throws -> ContactCard {
        if access.authorization == .notDetermined { await requestAccess() }
        authorization = access.authorization
        guard authorization == .full || authorization == .limited else { throw NewContactError.accessDenied }
        let card = try access.createContact(draft)
        revision += 1
        return card
    }

    // MARK: Linking (device only)

    /// Links `identifier` to the voice (any other voice linked to it lets it go, in the same save), here and, through
    /// the contact's fingerprints, on the user's other devices.
    public func link(_ identifier: String, toProfile profileID: UUID) throws {
        let keys = access.contact(identifier: identifier).map(ContactKeys.make) ?? []
        try store.linkContact(identifier, keys: keys, toProfile: profileID)
        unresolved[profileID] = nil
        revision += 1
    }

    /// Unlink Contact, here and on the user's other devices: the voice keeps everything else.
    public func unlink(profile profileID: UUID) throws {
        try store.unlinkContact(profile: profileID)
        unresolved[profileID] = nil
        revision += 1
    }

    // MARK: Links from other devices (V12)

    /// Keys this device already looked for and found no contact for, by voice, until Contacts or access changes, so a
    /// link naming someone who is not in this device's Contacts is not looked for after every sync.
    @ObservationIgnored private var unresolved: [UUID: [String]] = [:]

    /// Brings this device's links in line with the synced fingerprints (`contact-sync.md`). Runs at launch, after each
    /// sync fetch, and when Contacts or access changes; never asks for access, and reads nothing without it. For each
    /// saved voice:
    /// - no keys yet (a link made before V12, by Invite, or carried by a merge): a link here whose contact reads writes
    ///   its keys once, so it reaches the other devices;
    /// - `[]` (unlinked on a device): the link here goes too;
    /// - keys: a link here whose contact shares one is kept; otherwise the contact here that shares the most (none
    ///   already linked to another voice) is linked, here only; when none does and the link here reads, it names
    ///   someone else now, so it goes. A link here whose contact no longer reads is left as it is.
    /// Returns whether anything changed.
    @discardableResult
    public func reconcile() -> Bool {
        authorization = access.authorization
        guard authorization == .full || authorization == .limited,
              let profiles = try? store.profilesForContacts() else { return false }
        var taken = Set(profiles.compactMap(\.contactIdentifier))
        var everyone: [ContactCard]?
        var changed = false
        for profile in profiles {
            let id = profile.id
            let local = profile.contactIdentifier.flatMap { access.contact(identifier: $0) }
            switch profile.contactKeys {
            case nil:
                guard let local else { continue }
                let keys = ContactKeys.make(local)
                if !keys.isEmpty, (try? store.setContactKeysIfUnset(keys, forProfile: id)) != nil { changed = true }
            case let keys? where keys.isEmpty:
                guard let current = profile.contactIdentifier else { continue }
                if (try? store.setContact(nil, forProfile: id)) != nil {
                    taken.remove(current)
                    changed = true
                }
            case let keys?:
                if let local, ContactKeys.score(local, keys: keys) > 0 { continue }
                if unresolved[id] == keys { continue }
                if everyone == nil { everyone = access.everyContact() }
                let free = (everyone ?? []).filter { !taken.contains($0.identifier) }
                if let match = ContactKeys.bestMatch(in: free, keys: keys) {
                    if (try? store.setContact(match.identifier, forProfile: id)) != nil {
                        if let old = profile.contactIdentifier { taken.remove(old) }
                        taken.insert(match.identifier)
                        changed = true
                    }
                } else {
                    unresolved[id] = keys
                    if let old = profile.contactIdentifier, local != nil,
                       (try? store.setContact(nil, forProfile: id)) != nil {
                        taken.remove(old)
                        changed = true
                    }
                }
            }
        }
        if changed { revision += 1 }
        return changed
    }
}
