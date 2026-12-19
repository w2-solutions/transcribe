import Foundation

// New Contact… (Settings → Sharing and the share sheet, 2026-12-19 at Liam's request: "it should be highly encouraged
// for people to share via a contact in apple, and allow them to create someone and add their number, name, company
// easily"; `contact-sharing-new.md`). The form's rules, pure: what it needs before Save, what it says when something is
// missing, and the contact it writes to Apple Contacts. The contact then goes to Invite like a picked one.

/// What the user typed in New Contact….
public struct NewContactDraft: Sendable, Equatable {
    public var givenName: String
    public var familyName: String
    public var organisation: String
    public var phone: String
    public var email: String

    public init(givenName: String = "", familyName: String = "", organisation: String = "", phone: String = "",
                email: String = "") {
        self.givenName = givenName
        self.familyName = familyName
        self.organisation = organisation
        self.phone = phone
        self.email = email
    }

    /// Why Save is not ready yet, in the order the form shows them.
    public enum Problem: Equatable, Sendable {
        /// Neither a first nor a last name.
        case noName
        /// Neither a mobile number nor an email: Invite would have nowhere to send to.
        case noAddress
        /// A number with fewer than 6 digits, or letters in it.
        case badPhone
        /// An email without one "@" and a dot after it.
        case badEmail
    }

    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The draft with every field trimmed: what is saved.
    public var trimmed: NewContactDraft {
        NewContactDraft(givenName: Self.trim(givenName), familyName: Self.trim(familyName),
                        organisation: Self.trim(organisation), phone: Self.trim(phone), email: Self.trim(email))
    }

    /// The first problem, nil when Save can go.
    public var problem: Problem? {
        let d = trimmed
        if d.givenName.isEmpty, d.familyName.isEmpty { return .noName }
        if d.phone.isEmpty, d.email.isEmpty { return .noAddress }
        if !d.phone.isEmpty, !Self.isPhone(d.phone) { return .badPhone }
        if !d.email.isEmpty, !Self.isEmail(d.email) { return .badEmail }
        return nil
    }

    public var canSave: Bool { problem == nil }

    /// Digits with the usual separators ("+61 412 555 018", "(02) 5550-1234"), at least 6 digits.
    static func isPhone(_ s: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "0123456789+-() .")
        guard s.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        return s.filter(\.isNumber).count >= 6
    }

    /// One "@" with something before it, and a dot inside the part after it; no spaces.
    static func isEmail(_ s: String) -> Bool {
        guard !s.contains(where: \.isWhitespace) else { return false }
        let parts = s.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1]
        guard let dot = domain.lastIndex(of: "."), dot != domain.startIndex,
              domain.index(after: dot) != domain.endIndex else { return false }
        return true
    }

    /// The contact as Contacts will hold it (identifier filled in by the store): the number as "mobile", the email as
    /// "work" when there is a company, else "home".
    public func card(identifier: String) -> ContactCard {
        let d = trimmed
        return ContactCard(identifier: identifier, givenName: d.givenName, familyName: d.familyName,
                           organisation: d.organisation,
                           phones: d.phone.isEmpty ? [] : [ContactAddress(label: "mobile", value: d.phone)],
                           emails: d.email.isEmpty ? [] : [ContactAddress(label: d.organisation.isEmpty ? "home" : "work",
                                                                           value: d.email)])
    }
}

/// Why a new contact could not be saved.
public enum NewContactError: Error, Equatable, Sendable {
    /// Contacts access is off (or was never granted).
    case accessDenied
    /// Contacts refused the save.
    case saveFailed
}

public enum NewContactCopy {
    public static let button = "New Contact…"
    public static let title = "New Contact"
    public static let save = "Save"
    public static let cancel = "Cancel"
    public static let givenName = "First name"
    public static let familyName = "Last name"
    public static let organisation = "Company"
    public static let phone = "Mobile"
    public static let email = "Email"
    public static let nameHeading = "Name"
    public static let reachHeading = "How to reach them"
    public static let footer = "Saved to your Contacts. Next, choose what they get and send the invite."
    public static let addWithoutContact = "Add Without a Contact…"
    /// Settings → Sharing, under the people: why Contacts comes first.
    public static let encourage = "Add people from Contacts so invites go to the right number or email and stay up to date."
    public static let savedFailed = "Couldn't save the contact. Try again."

    public static func message(_ problem: NewContactDraft.Problem) -> String {
        switch problem {
        case .noName: "Add a first or last name."
        case .noAddress: "Add a mobile number or email, so the invite has somewhere to go."
        case .badPhone: "That mobile number doesn't look right."
        case .badEmail: "That email address doesn't look right."
        }
    }
}
