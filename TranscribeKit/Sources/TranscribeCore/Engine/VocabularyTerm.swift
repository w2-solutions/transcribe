import Foundation

/// A word dictation should prefer (Mac): a name or term from the user's word list, as it is written, with the
/// misheard forms learned from the user's fixes. The engine rescores a dictation towards these words when it can; a
/// misheard form only lets that one heard word be considered, and the audio must still match the word.
public struct VocabularyTerm: Sendable, Hashable, Codable {
    /// The word as the user writes it ("Niamh", "TestFlight").
    public var text: String
    /// Single heard words this word was fixed from ("Neave"). Never the word itself.
    public var aliases: [String]

    public init(text: String, aliases: [String] = []) {
        self.text = text
        self.aliases = aliases
    }
}
