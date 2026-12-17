import Foundation

/// The address an invite goes to and Apple is asked to find an Apple Account by (release 2, `contact-sharing.md`
/// "Release 2: Invite a contact"): one of the contact's phone numbers or email addresses, as Contacts gave it. Never
/// logged, never stored: the share's participant is what CloudKit keeps.
public enum InviteAddress: Sendable, Hashable {
    case phone(String)
    case email(String)

    /// The address as Contacts gave it, for the row ("+61 412 555 018", "karan@northside.build").
    public var display: String {
        switch self {
        case .phone(let s), .email(let s): s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// The form Apple is asked to look up, and two addresses compare by: an email trimmed and lower-cased; a phone
    /// number's digits, with a leading "+" kept when it had one ("+61412555018"). Empty when nothing is left.
    public var lookupValue: String {
        switch self {
        case .email(let s):
            return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        case .phone(let s):
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            let digits = trimmed.filter { $0.isASCII && $0.isNumber }
            return trimmed.hasPrefix("+") && !digits.isEmpty ? "+" + digits : digits
        }
    }

    /// Something Apple could look up: a phone number with at least 3 digits, an email with something on both sides of
    /// one "@".
    public var isUsable: Bool {
        switch self {
        case .phone: return lookupValue.filter(\.isNumber).count >= 3
        case .email:
            let parts = lookupValue.split(separator: "@", omittingEmptySubsequences: false)
            return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !lookupValue.contains(" ")
        }
    }

    public var isPhone: Bool { if case .phone = self { true } else { false } }

    /// The same person's address however Contacts spelled it ("+61 412 555 018" and "+61412555018").
    public func sameAddress(as other: InviteAddress) -> Bool {
        isPhone == other.isPhone && lookupValue == other.lookupValue
    }
}

/// What adding someone to a person's share by address did (`ShareTransport.inviteParticipant`).
public enum ShareInviteResult: Sendable, Equatable {
    /// They are on the share now, pending (or were already): the share as saved, with its link.
    case added(ShareStatus)
    /// Apple found no Apple Account for the address: nothing was saved (decision 5: never a public link instead).
    case noAppleAccount
    /// Someone else has already accepted this person's share: nothing was changed (an accepted participant is never
    /// replaced from an invite; one person per zone, `sharing.md`).
    case alreadyAccepted(ShareStatus)
}
