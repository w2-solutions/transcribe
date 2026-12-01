import CryptoKit
import Foundation
import TranscribeCore

/// Why a word or a fix was refused (`LibraryStoring`'s dictation word methods). Nothing changes when one is thrown.
public enum DictationWordError: Error, Sendable, Equatable {
    /// Nothing but spaces.
    case empty
    /// More than one line.
    case multipleLines
    /// Longer than `DictationWordRules.maxLength` characters.
    case tooLong
    /// The list already holds `DictationWordRules.maxWords` words.
    case listFull
}

/// One misheard form of a word ("Neve" for "Niamh"), with when it was learned.
public struct LearnedAlias: Sendable, Equatable {
    public var text: String
    public var learnedAt: Date
    public init(text: String, learnedAt: Date) { self.text = text; self.learnedAt = learnedAt }
}

/// One word of the list as the screens show it.
public struct DictationWordItem: Sendable, Equatable, Identifiable {
    public var id: UUID
    /// The word as written ("Niamh", "TestFlight").
    public var text: String
    /// Its misheard forms, oldest first.
    public var aliases: [String]
    public init(id: UUID, text: String, aliases: [String]) { self.id = id; self.text = text; self.aliases = aliases }
}

/// What `learnDictationFix` changed in the word list: what its Undo (`undoLearnedFix`) may take back or put back.
public struct LearnedFix: Sendable, Equatable {
    /// The word the fix was for (listed before or added now).
    public var wordID: UUID
    /// Whether the word was added to the list by this fix.
    public var addedWord: Bool
    /// The heard form learned as a new alias; nil when none was (see `learnDictationFix`).
    public var learnedAlias: String?
    /// The oldest aliases dropped to keep `DictationWordRules.maxAliasesPerWord`, oldest first, each with when it was
    /// learned; empty when none was.
    public var droppedAliases: [LearnedAlias]
    /// The store's clock at the fix, read once: the added word's `createdAt` and `editedAt`, and the learned alias's
    /// time.
    public var learnedAt: Date
    public init(wordID: UUID, addedWord: Bool, learnedAlias: String?, droppedAliases: [LearnedAlias], learnedAt: Date) {
        self.wordID = wordID; self.addedWord = addedWord; self.learnedAlias = learnedAlias
        self.droppedAliases = droppedAliases; self.learnedAt = learnedAt
    }
}

/// The dictation word list's rules (schema V6 `DictationWord`): identity, limits and how aliases are kept.
public enum DictationWordRules {
    /// The most words the list holds. Adding a new word to a full list is refused; learning an alias never is.
    public static let maxWords = 300
    /// The most misheard forms one word keeps; learning one more drops the oldest.
    public static let maxAliasesPerWord = 8
    /// The longest word or misheard form, in characters.
    public static let maxLength = 40
    /// Prefixed to a key before hashing it into a record id, so these ids never collide with another derived id.
    static let idNamespace = "ai.w2solutions.transcribe.dictation-word:"

    /// A spelling's identity: trimmed, inner runs of spaces collapsed to one, case-folded (full Unicode folding, the
    /// same in every locale: "STRASSE" and "Straße" match) and in canonical composition (NFC), so a decomposed accent
    /// matches a precomposed one. Diacritics are kept: "Sinéad" and "Sinead" are two words.
    public static func key(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: .caseInsensitive, locale: nil)
            .precomposedStringWithCanonicalMapping
    }

    /// The record id of the word with `key`: the first 16 bytes of SHA-256 over `idNamespace` and the key's UTF-8,
    /// marked as an RFC 9562 version 8 UUID. The same word added on two devices therefore gets one id and one record
    /// name (`dw.<UUID>`) instead of two records.
    public static func id(forKey key: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data((idNamespace + key).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80   // version 8
        bytes[8] = (bytes[8] & 0x3F) | 0x80   // RFC 9562 variant
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// `text` trimmed, as a word to store. Throws `.empty`, `.multipleLines` or `.tooLong` (over `maxLength`
    /// characters after trimming).
    public static func validatedText(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DictationWordError.empty }
        guard !trimmed.contains(where: \.isNewline) else { throw DictationWordError.multipleLines }
        guard trimmed.count <= maxLength else { throw DictationWordError.tooLong }
        return trimmed
    }

    /// `heard` trimmed, when it can be a misheard form: one word (no space inside) that `validatedText` accepts.
    public static func validatedAlias(_ heard: String) -> String? {
        guard let text = try? validatedText(heard), !text.contains(where: \.isWhitespace) else { return nil }
        return text
    }

    /// `aliases` (oldest first) with `alias` appended, keeping the newest `maxAliasesPerWord`; also returns the aliases
    /// dropped to make room, oldest first (one at most, unless the list was already over the limit).
    static func appending(_ alias: LearnedAlias, to aliases: [LearnedAlias]) -> (aliases: [LearnedAlias], dropped: [LearnedAlias]) {
        var out = aliases + [alias]
        let overflow = max(0, out.count - maxAliasesPerWord)
        let dropped = Array(out.prefix(overflow))
        out.removeFirst(overflow)
        return (out, dropped)
    }

    /// One word's synced values, as a merge sees them.
    struct WordValue: Equatable {
        var text: String
        var createdAt: Date
        var editedAt: Date
        var aliases: [LearnedAlias]
    }

    /// A word both devices changed since they last agreed (sync's `MergePolicy.Action.mergeWord`). Aliases are the
    /// union of both sides: one per key (the earlier learned is kept; learned at the same moment, the text that sorts
    /// first), oldest first by learned time then key, and only the newest `maxAliasesPerWord`. The spelling is the
    /// newer edit's (`editedAt`; on a tie the text that sorts first), and the creation is the earlier. The result does
    /// not depend on which side is local, so two devices merging at once write the same word.
    static func merged(_ a: WordValue, _ b: WordValue) -> WordValue {
        var byKey: [String: LearnedAlias] = [:]
        for alias in a.aliases + b.aliases {
            let k = key(alias.text)
            if let kept = byKey[k], (kept.learnedAt, kept.text) <= (alias.learnedAt, alias.text) { continue }
            byKey[k] = alias
        }
        let union = byKey.sorted { ($0.value.learnedAt, $0.key) < ($1.value.learnedAt, $1.key) }.map(\.value)
        let spelling = (a.editedAt, b.text) > (b.editedAt, a.text) ? a : b
        return WordValue(text: spelling.text, createdAt: min(a.createdAt, b.createdAt), editedAt: spelling.editedAt,
                         aliases: Array(union.suffix(maxAliasesPerWord)))
    }
}
