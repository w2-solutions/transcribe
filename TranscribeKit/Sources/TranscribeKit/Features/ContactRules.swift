import Foundation
import TranscribeCore

// The deciding logic of contacts on a person (release 2, tranches 4.1 and 4.2; `contact-sharing.md`). Pure: the views in
// `Apps/Shared/Sources/Contacts/` and `People/PersonContactCard.swift` only draw what these say. Nothing here stores a
// contact's details: a `ContactCard` is read live each time and dropped.

// MARK: A contact's names and lines

public extension ContactCard {
    /// The name the contact itself carries: the given and family names, else the nickname, else the organisation; nil
    /// with none of these. A contact that has one is never asked for a name (Liam, 2026-12-19).
    var ownName: String? {
        let parts = [givenName, familyName].map(Self.clean).filter { !$0.isEmpty }
        if !parts.isEmpty { return parts.joined(separator: " ") }
        return [nickname, organisation].map(Self.clean).first { !$0.isEmpty }
    }

    /// "Karan Mehta": `ownName`, else the first email address, then the first phone number; "" for a contact with
    /// none of these.
    var fullName: String {
        if let ownName { return ownName }
        if let email = emails.first.map({ Self.clean($0.value) }), !email.isEmpty { return email }
        if let phone = phones.first.map({ Self.clean($0.value) }), !phone.isEmpty { return phone }
        return ""
    }

    /// The name a new voice or a person you share with takes first: the given name, else the full name.
    var shortName: String {
        let given = Self.clean(givenName)
        return given.isEmpty ? fullName : given
    }

    /// "Site lead · Northside Build": the job title and the organisation, either alone; nil with neither. An
    /// organisation that is already the full name (a company card) is not repeated.
    var detailLine: String? {
        let job = Self.clean(jobTitle)
        var org = Self.clean(organisation)
        if !org.isEmpty, org == fullName { org = "" }
        switch (job.isEmpty, org.isEmpty) {
        case (false, false): return "\(job) · \(org)"
        case (false, true): return job
        case (true, false): return org
        case (true, true): return nil
        }
    }

    /// The organisation for People's subtitle ("Northside Build · In 12 recordings"); nil when there is none.
    var company: String? {
        let org = Self.clean(organisation)
        return org.isEmpty ? nil : org
    }

    /// The number Invite chooses first: the first labelled mobile or iPhone number, else the first number.
    var preferredPhone: ContactAddress? {
        phones.first { address in
            let label = address.label.lowercased()
            return label.contains("mobile") || label.contains("iphone")
        } ?? phones.first
    }

    private static func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
}

public extension InviteRecipient {
    /// The recipient for Invite: the linked voice's name (a speaker's "Invite…", or a contact already linked to a
    /// voice), else the contact's given name; the number and address Invite chooses first; the contact's identifier.
    static func make(card: ContactCard, voiceName: String? = nil) -> InviteRecipient {
        let voice = voiceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return InviteRecipient(name: voice.isEmpty ? card.shortName : voice,
                               phone: card.preferredPhone?.value,
                               email: card.emails.first?.value,
                               contactIdentifier: card.identifier)
    }
}

// MARK: Picking a contact

/// What a pick shows first (`contact-sharing.md` "Picking").
public enum ContactPickStep: Equatable, Sendable {
    /// Transcribe's own list of the contacts it may read (the fake's only picker; with limited access, the contacts
    /// already chosen for Transcribe that match, with "Choose More Contacts…" when `offersMore`).
    case list(offersMore: Bool)
    /// Never asked: ask iOS first, then decide again.
    case askAccess
    /// Limited access: Apple's contact access picker, its search prefilled.
    case accessPicker
    /// Full access: Apple's contact picker (one contact).
    case systemPicker
    /// Denied: "Contacts access is off. You can turn it on in Settings." with Open Settings.
    case denied

    /// - `accessibleMatches`: how many contacts Transcribe may already read that match the pick's search (only read
    ///   with limited access: the contacts the user already chose for Transcribe).
    public static func decide(authorization: ContactsAuthorization, usesSystemPicker: Bool,
                              accessibleMatches: Int) -> ContactPickStep {
        switch authorization {
        case .notDetermined: return .askAccess
        case .denied: return .denied
        case .full: return usesSystemPicker ? .systemPicker : .list(offersMore: false)
        case .limited:
            guard usesSystemPicker else { return .list(offersMore: false) }
            // Contacts already chosen for Transcribe are picked from its own list ("Choose More Contacts…" opens Apple's
            // picker); with none that match, Apple's picker opens straight away.
            return accessibleMatches > 0 ? .list(offersMore: true) : .accessPicker
        }
    }
}

/// What Apple's contact access picker left: the contacts the user just added for Transcribe.
public enum ContactPickOutcome: Equatable, Sendable {
    /// One contact: picked.
    case picked(ContactCard)
    /// Several: the user chooses one of them in Transcribe's list.
    case choose([ContactCard])
    /// None (cancelled, or nothing new): nothing happens.
    case nothing

    public static func afterAccessPicker(_ added: [ContactCard]) -> ContactPickOutcome {
        switch added.count {
        case 0: .nothing
        case 1: .picked(added[0])
        default: .choose(added)
        }
    }
}

// MARK: Naming a speaker from a contact

/// The Name sheet's "From Contacts…" (`people.md` "Name a speaker"): what goes in the name field.
public enum ContactNaming {
    public struct Voice: Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var contactIdentifier: String?
        public init(id: UUID, name: String, contactIdentifier: String? = nil) {
            self.id = id; self.name = name; self.contactIdentifier = contactIdentifier
        }
    }

    /// - A saved voice already linked to this contact: its name (so its pill is chosen: it is that person).
    /// - Else the contact's given name, or the full name when another saved voice already has that given name (so the
    ///   new person is never merged into someone else by name).
    public static func fieldName(for card: ContactCard, voices: [Voice]) -> String {
        if let linked = voices.first(where: { $0.contactIdentifier == card.identifier }) { return linked.name }
        let short = card.shortName
        let taken = voices.contains { Self.same($0.name, short) }
        return taken ? card.fullName : short
    }

    /// The voice the pick should link the contact to after Save: the one Save named (`NameResult.profileID`), only
    /// while the field still holds the name the pick put there (`pickedName`, case and accents aside). Nil when Save
    /// stored no voice (Remember off), or the user changed the name or chose another saved voice after picking (the
    /// contact is then not this person's).
    public static func voiceToLink(savedProfileID: UUID?, fieldName: String, pickedName: String) -> UUID? {
        guard let id = savedProfileID,
              !fieldName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              same(fieldName, pickedName) else { return nil }
        return id
    }

    static func same(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines)
            .compare(b.trimmingCharacters(in: .whitespacesAndNewlines),
                     options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}

// MARK: The person page's Contact card (SH-iPhone-Linked)

public struct PersonContactSection: Equatable, Sendable {
    public enum Kind: String, Sendable { case phone, email }

    public struct Row: Equatable, Sendable, Identifiable {
        public var kind: Kind
        /// Counted per kind: `person.contact.phone.<index>`, `person.contact.email.<index>`.
        public var index: Int
        public var value: String
        public var label: String
        public var id: String { "\(kind.rawValue).\(index)" }
        /// "+61 412 555 018, mobile".
        public var spoken: String { label.isEmpty ? value : "\(value), \(label)" }
    }

    /// The page's title: the contact's full name ("Karan Mehta"; the voice's own name "Karan" stays the label in
    /// transcripts), else the voice's name.
    public var title: String
    /// "Site lead · Northside Build", or nil.
    public var subtitle: String?
    /// Each phone number, then each email address.
    public var rows: [Row]
    /// Edit's "Use “Karan Mehta” as the name": the full name, only when it differs from the voice's name.
    public var useAsName: String?

    public static func make(card: ContactCard, voiceName: String) -> PersonContactSection {
        let full = card.fullName
        var rows: [Row] = []
        for (i, phone) in card.phones.enumerated() {
            rows.append(Row(kind: .phone, index: i, value: phone.value, label: phone.label))
        }
        for (i, email) in card.emails.enumerated() {
            rows.append(Row(kind: .email, index: i, value: email.value, label: email.label))
        }
        let differs = !full.isEmpty && !ContactNaming.same(full, voiceName)
        return PersonContactSection(title: full.isEmpty ? voiceName : full, subtitle: card.detailLine, rows: rows,
                                    useAsName: differs ? full : nil)
    }
}

// MARK: The person page's Sharing section (SH-iPhone-Linked)

public struct PersonSharingSection: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        /// "Site handover with Karan", "💼 Work".
        public var title: String
        /// "Transcript and summary".
        public var level: String
        /// "Waiting", "Not sent", "Paused"; nil once they are paired.
        public var state: String?
        public init(title: String, level: String, state: String?) {
            self.title = title; self.level = level; self.state = state
        }
    }

    public enum Action: Equatable, Sendable {
        /// "Invite Karan…": never invited.
        case invite
        /// "Send Invite Again…": invited, not yet accepted.
        case sendAgain
    }

    public var personID: UUID
    public var items: [Item]
    /// The line under the card.
    public var line: String?
    public var action: Action?
    public var actionTitle: String?

    /// - `items`: what the person gets directly or through a tag or space, in the order to show.
    /// - `acceptedOn`: when they accepted, when known (nothing records it today, so the line says "Paired.").
    public static func make(personID: UUID, name: String, status: SharePersonStatus,
                            items: [(title: String, level: ShareLevel)], acceptedOn: Date? = nil,
                            locale: Locale = .current, timeZone: TimeZone = .current) -> PersonSharingSection {
        let state: String? = switch status {
        case .invited: ContactCopy.stateWaiting
        case .notInvited: ContactCopy.stateNotSent
        case .paused: ContactCopy.statePaused
        case .accepted: nil
        }
        let line: String = switch status {
        case .invited: ContactCopy.waitingLine(name)
        case .accepted:
            ContactCopy.pairedLine(name, since: acceptedOn.map { DisplayFormat.dayMonth($0, locale: locale,
                                                                                          timeZone: timeZone) })
        case .notInvited: SharingCopy.inviteLine(name)
        case .paused: ContactCopy.pausedLine(name)
        }
        let action: Action? = switch status {
        case .invited: .sendAgain
        case .notInvited: .invite
        case .accepted, .paused: nil
        }
        let title: String? = switch action {
        case .sendAgain?: SharingCopy.sendInviteAgain
        case .invite?: SharingCopy.invite(name)
        case nil: nil
        }
        return PersonSharingSection(personID: personID,
                                    items: items.map { Item(title: $0.title, level: SharingCopy.level($0.level),
                                                            state: state) },
                                    line: line, action: action, actionTitle: title)
    }
}

// MARK: Words

public enum ContactCopy {
    public static let fromContacts = "From Contacts…"
    public static let contactHeading = "Contact"
    public static let keptUpToDate = "From Contacts · kept up to date"
    public static let editInContacts = "Edit in Contacts…"
    public static let linkContact = "Link a Contact…"
    public static let unlinkContact = "Unlink Contact"
    public static func useAsName(_ name: String) -> String { "Use \u{201C}\(name)\u{201D} as the name" }
    public static func linkedToast(_ name: String) -> String { "Linked to \(name)" }
    public static let unlinkedToast = "Contact unlinked"
    public static let deniedTitle = "Contacts access is off"
    public static let deniedMessage = "Contacts access is off. You can turn it on in Settings."
    public static let openSettings = "Open Settings"
    public static let notNow = "Not Now"
    public static let pickerTitle = "Contacts"
    public static let pickerSearch = "Search"
    public static let pickerEmpty = "No contacts to show."
    public static let chooseMore = "Choose More Contacts…"
    public static let cancel = "Cancel"
    public static let sharingHeading = "Sharing"
    public static let voiceHeading = "Voice"
    /// "5 samples · 12 recordings" (the Voice heading's count on a linked person).
    public static func voiceSummary(samples: Int, recordings: Int) -> String {
        "\(samples) \(samples == 1 ? "sample" : "samples") · \(recordings) \(recordings == 1 ? "recording" : "recordings")"
    }
    public static let stateWaiting = "Waiting"
    public static let stateNotSent = "Not sent"
    public static let statePaused = "Paused"
    public static func waitingLine(_ name: String) -> String {
        "Waiting for \(name) to accept. After that, \(name) is paired and the next share is one tap."
    }
    public static func pairedLine(_ name: String, since: String?) -> String {
        if let since { return "Paired since \(since). Shares reach \(name) straight away." }
        return "Paired. Shares reach \(name) straight away."
    }
    public static func pausedLine(_ name: String) -> String {
        "Sharing with \(name) is paused. Shares reach \(name) once it resumes."
    }
}
