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

    /// A message of a chat: its text, and the name and arguments of each tool it called.
    static func message(_ message: OpenAIWire.Message) -> Int {
        let calls = (message.toolCalls ?? []).reduce(0) { $0 + tokens($1.name) + tokens($1.arguments) + perMessage }
        return Self.message(message.content ?? "") + calls
    }

    /// The tools of a request as the server is sent them (their JSON); the chat template writes them into the
    /// prompt in some form of about that size.
    static func tools(_ tools: [OpenAIWire.Tool]) -> Int {
        guard !tools.isEmpty else { return 0 }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(tools) else { return 0 }
        return message(String(decoding: data, as: UTF8.self))
    }
}
