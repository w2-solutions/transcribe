import Foundation

/// A cautious count of the tokens in a text, for servers that offer no tokenizer (the OpenAI-compatible API has
/// none). The summariser and the chat fit their prompts to the model's context by these counts, and a server that
/// receives more than its context cuts the prompt without saying so, so the estimate must err on the high side.
///
/// English prose is about 4 characters a token on the tokenizers local models use (0.25 a character); transcripts
/// with names, numbers and times run a little higher. This counts 1 token per 3 characters of ASCII (0.33) and 1.5
/// per other character (Chinese, Japanese and Korean text is about one token a character or more, and accented
/// letters often split), plus a few tokens per message for the chat template's own markers.
enum LocalTokenEstimate {
    /// Tokens the chat template adds around each message (role markers, separators).
    static let perMessage = 8

    static func tokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var ascii = 0
        var other = 0
        for scalar in text.unicodeScalars {
            if scalar.isASCII { ascii += 1 } else { other += 1 }
        }
        return Int((Double(ascii) / 3 + Double(other) * 1.5).rounded(.up))
    }

    /// One message as the server sees it.
    static func message(_ text: String) -> Int { tokens(text) + perMessage }
}
