import Foundation

/// Times in chat answers that play (O2, `summaries-ui.md` "Decisions: chat UI"). The chat's instructions ask the model
/// to add the time of anything it refers to as `[m:ss]`; here those times become links that the panel turns into
/// "play from here". A time is linked only when it is written `[m:ss]` or `[h:mm:ss]` (minutes and seconds two digits,
/// under 60) and lies within the recording; "[12:34pm]", "[1:2]" and a time past the end stay as written. A link shows
/// without its brackets ("0:04") and points to `transcribe-time://<seconds>`, a scheme that only the panel's own
/// `openURL` handler reads (it is never registered with the system).
public enum ChatCitations {
    /// The scheme of a citation's link.
    public static let scheme = "transcribe-time"

    /// One time in an answer.
    public struct Citation: Equatable, Sendable {
        /// Where `[m:ss]` is in the answer, brackets included.
        public let range: Range<String.Index>
        /// What the link shows: the time without its brackets, as the model wrote it ("0:04", "1:02:03").
        public let text: String
        /// Where it plays from, in whole seconds from the recording's start.
        public let seconds: Int
    }

    /// Every time in `text` that lies within a recording of `duration` seconds, in order. A recording with no length
    /// has none.
    public static func parse(_ text: String, duration: TimeInterval) -> [Citation] {
        guard duration > 0 else { return [] }
        var citations: [Citation] = []
        var index = text.startIndex
        while let open = text[index...].firstIndex(of: "[") {
            let afterOpen = text.index(after: open)
            // The closing bracket of this one, if it comes before another opening one ("[[0:04]" links its inner
            // "[0:04]").
            guard let close = text[afterOpen...].firstIndex(where: { $0 == "]" || $0 == "[" }) else { break }
            if text[close] == "[" {
                index = close
                continue
            }
            let inner = String(text[afterOpen..<close])
            if let seconds = seconds(of: inner), TimeInterval(seconds) <= duration {
                citations.append(Citation(range: open..<text.index(after: close), text: inner, seconds: seconds))
            }
            index = text.index(after: close)
        }
        return citations
    }

    /// The answer as the panel shows it. With `linked` (the recording's audio is on this device and no recording is
    /// running) each time within the recording is a link to play from it, without its brackets; otherwise the text
    /// is unchanged and nothing is a link.
    public static func attributed(_ text: String, duration: TimeInterval, linked: Bool) -> AttributedString {
        guard linked else { return AttributedString(text) }
        let citations = parse(text, duration: duration)
        guard !citations.isEmpty else { return AttributedString(text) }
        var result = AttributedString()
        var cursor = text.startIndex
        for citation in citations {
            result += AttributedString(String(text[cursor..<citation.range.lowerBound]))
            var link = AttributedString(citation.text)
            link.link = url(seconds: citation.seconds)
            result += link
            cursor = citation.range.upperBound
        }
        result += AttributedString(String(text[cursor...]))
        return result
    }

    /// The link of a time.
    public static func url(seconds: Int) -> URL {
        URL(string: "\(scheme)://\(seconds)")!
    }

    /// The time a citation's link plays from; nil for any other link.
    public static func seconds(from url: URL) -> TimeInterval? {
        guard url.scheme == scheme, let host = url.host(), let seconds = Int(host), seconds >= 0 else { return nil }
        return TimeInterval(seconds)
    }

    /// `m:ss` or `h:mm:ss` in seconds: the first part one to three digits, each later part exactly two digits under
    /// 60. Nil for anything else ("12:34pm", "1:2", "0:04 and", "1:2:3:4").
    static func seconds(of inner: String) -> Int? {
        let parts = inner.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        guard let first = parts.first, (1...3).contains(first.count), first.allSatisfy(\.isASCIIDigit),
              let lead = Int(first) else { return nil }
        var total = lead
        for part in parts.dropFirst() {
            guard part.count == 2, part.allSatisfy(\.isASCIIDigit), let value = Int(part), value < 60 else { return nil }
            total = total * 60 + value
        }
        return total
    }
}
