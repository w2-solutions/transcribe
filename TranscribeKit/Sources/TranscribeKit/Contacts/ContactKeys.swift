import CryptoKit
import Foundation

/// Fingerprints of a contact (schema V12, `contact-sync.md`), so a voice's contact link reaches the user's other
/// devices although Apple's `CNContact.identifier` differs on every device: the voice syncs these
/// (`VoiceProfile.contactKeys`) and each device finds the contact in its own Contacts by them (`ContactBook.reconcile`).
///
/// A key is a kind letter and the first 32 hex digits of the SHA-256 of a fixed namespace, the kind and the normalised
/// value: `e:` for each email address (trimmed, lowercased), `p:` for each phone number (its last 9 digits, so
/// "+61 412 555 018" and "0412 555 018" agree; numbers under 6 digits are skipped), and `n:` for the full name, or the
/// organisation when there is no name (lowercased, accents and extra spaces dropped). No detail is ever kept in readable
/// form, and only Link and Unlink write keys: reading Contacts never does.
///
/// Finding a contact (`bestMatch`) needs a shared email or phone whenever the keys hold one, so two people who only
/// share a name are never mixed up; the name alone finds a contact only when the linked one had no email or phone.
/// Keeping a link (`score`) needs any shared key, so editing a linked contact's number or name on one device does not
/// lose the link there.
public enum ContactKeys {
    static let namespace = "ai.w2solutions.transcribe.contact.v1"
    /// Digits of a phone number that count: enough to tell numbers apart, few enough that a country or trunk prefix
    /// never does.
    static let phoneDigits = 9
    static let minPhoneDigits = 6

    /// The contact's keys, sorted and unique. Empty only for a contact with no email, phone or name.
    public static func make(_ card: ContactCard) -> [String] {
        var keys = Set<String>()
        for email in card.emails {
            let value = email.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !value.isEmpty { keys.insert(key("e", value)) }
        }
        for phone in card.phones {
            if let digits = phoneValue(phone.value) { keys.insert(key("p", digits)) }
        }
        if let name = nameValue(card) { keys.insert(key("n", name)) }
        return keys.sorted()
    }

    /// How many of `keys` the contact has, its name included (0: not the same person). What keeps a link.
    public static func score(_ card: ContactCard, keys: [String]) -> Int {
        guard !keys.isEmpty else { return 0 }
        return Set(make(card)).intersection(keys).count
    }

    /// Whether these keys may find this contact: a shared email or phone when the keys hold one, else the name.
    public static func canFind(_ card: ContactCard, keys: [String]) -> Bool {
        let shared = Set(make(card)).intersection(keys)
        let strong = keys.contains { isStrong($0) }
        return strong ? shared.contains { isStrong($0) } : !shared.isEmpty
    }

    static func isStrong(_ key: String) -> Bool { key.hasPrefix("e:") || key.hasPrefix("p:") }

    /// The contact these keys name among `cards`: of those `canFind` allows, the one with the most keys in common, then
    /// the first by full name, then by identifier, so every run picks the same one. nil when none.
    public static func bestMatch(in cards: [ContactCard], keys: [String]) -> ContactCard? {
        let scored = cards.filter { canFind($0, keys: keys) }.map { (card: $0, score: score($0, keys: keys)) }
        return scored.min { a, b in
            if a.score != b.score { return a.score > b.score }
            let an = a.card.fullName.lowercased(), bn = b.card.fullName.lowercased()
            if an != bn { return an < bn }
            return a.card.identifier < b.card.identifier
        }?.card
    }

    /// A list as stored or received: the unlink marker (`SyncSchema.noTagsMarker`) and anything that is not a key
    /// dropped, sorted and unique. `[]` means unlinked.
    public static func normalised(_ list: [String]) -> [String] {
        Set(list.filter(isKey)).sorted()
    }

    static func isKey(_ s: String) -> Bool {
        let parts = s.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, ["e", "p", "n"].contains(parts[0]), parts[1].count == 32 else { return false }
        return parts[1].allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    static func key(_ kind: String, _ value: String) -> String {
        let digest = SHA256.hash(data: Data("\(namespace)|\(kind)|\(value)".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "\(kind):\(hex.prefix(32))"
    }

    static func phoneValue(_ raw: String) -> String? {
        let digits = raw.filter { $0.isASCII && $0.isNumber }
        guard digits.count >= minPhoneDigits else { return nil }
        return String(digits.suffix(phoneDigits))
    }

    static func nameValue(_ card: ContactCard) -> String? {
        let parts = [card.givenName, card.familyName].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let raw = parts.isEmpty ? card.organisation : parts.joined(separator: " ")
        let folded = raw.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let words = folded.split(whereSeparator: { $0.isWhitespace })
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}
