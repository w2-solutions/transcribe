import Foundation

/// Takes a reasoning model's thinking out of its answer. Qwen3, DeepSeek-R1 and others write their reasoning first,
/// between `<think>` and `</think>`, in the same text as the answer (servers that separate it send it in another
/// field, which the stream parser already drops). A summary or a chat answer must never show it.
///
/// Pure: `visible(_:)` maps the raw text so far to what may be shown, so it can run on every snapshot of a stream.
/// - A closed `<think>…</think>` block is removed, wherever it is.
/// - An open `<think>` hides everything after it until it closes.
/// - A `</think>` with no opening tag hides everything before it: some chat templates put the opening tag in the
///   prompt, so the answer starts inside the thinking.
/// - The start of a tag at the very end of the text (`<thi`) is held back, so half a tag never shows while streaming;
///   a `complete` answer keeps it (an answer may end in `<`).
/// - `startsInThinking`: the model is known to begin inside its thinking (`LocalModelTraits.opensInThinking`), so
///   nothing shows until the thinking closes.
enum ThinkFilter {
    static let open = "<think>"
    static let close = "</think>"

    static func visible(_ raw: String, startsInThinking: Bool = false, complete: Bool = false) -> String {
        var text = Substring(raw)
        var out = ""
        if startsInThinking, text.range(of: close) == nil { return "" }
        // A close tag before any open tag: the text began inside the thinking.
        if let firstClose = text.range(of: close) {
            let firstOpen = text.range(of: open)
            if firstOpen == nil || firstClose.lowerBound < firstOpen!.lowerBound {
                text = text[firstClose.upperBound...]
            }
        }
        while let start = text.range(of: open) {
            out += text[..<start.lowerBound]
            guard let end = text.range(of: close, range: start.upperBound..<text.endIndex) else {
                // Still thinking: nothing after the open tag shows yet.
                return tidy(out)
            }
            text = text[end.upperBound...]
        }
        out += text
        return tidy(complete ? out : withoutPartialTag(out))
    }

    /// Whether the text so far is all thinking (or empty): an answer that ends this way gave no answer.
    static func isOnlyThinking(_ raw: String) -> Bool { visible(raw).isEmpty }

    /// Drops a trailing prefix of either tag, such as `<`, `<th` or `</thin`.
    private static func withoutPartialTag(_ text: String) -> String {
        guard let lastOpen = text.lastIndex(of: "<") else { return text }
        let tail = text[lastOpen...]
        guard tail.count < close.count, open.hasPrefix(tail) || close.hasPrefix(tail) else { return text }
        return String(text[..<lastOpen])
    }

    /// The thinking usually ends with blank lines before the answer; the answer itself keeps its inner spacing.
    private static func tidy(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
