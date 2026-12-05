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

    // MARK: Where times play (the transcript's `playAt` and the panel read these, so the rules are tested here)

    /// What choosing a time in an answer does.
    public enum Choice: Equatable, Sendable {
        /// A recording runs: nothing happens (times are not links then).
        case ignore
        /// The audio is not on this device: the bottom slot pulses and VoiceOver reads where the audio is.
        case cannotPlay
        /// Play the recording from that time.
        case play
    }

    /// What choosing a time does, given whether the recording's audio can play here and whether a recording runs.
    public static func choice(canPlay: Bool, recorderActive: Bool) -> Choice {
        if recorderActive { return .ignore }
        return canPlay ? .play : .cannotPlay
    }

    /// Whether an answer's times are links: only while choosing one would play (`attributed`'s `linked`).
    public static func isLinked(canPlay: Bool, recorderActive: Bool) -> Bool {
        choice(canPlay: canPlay, recorderActive: recorderActive) == .play
    }

    /// How far before the end a time at the very end starts, so the player does not take it as finished and start
    /// again from 0:00 (`PlaybackController` restarts from the start within 50 ms of the end).
    public static let endLead: TimeInterval = 1

    /// Where a time plays from in a recording of `duration` seconds: the time itself, at least 0, and at most
    /// `endLead` before the end, so "[0:20]" on a 0:20 recording plays its last second.
    public static func playStart(_ time: TimeInterval, duration: TimeInterval) -> TimeInterval {
        Swift.min(Swift.max(0, time), Swift.max(0, duration - endLead))
    }

    /// The iPhone chat header's play/pause shows while the recording at `url` is the one loaded, no voice sample clip
    /// plays, no recording runs, and it plays or was paused part-way.
    public static func showsPlayPause(recorderActive: Bool, loadedURL: URL?, url: URL, playingClipID: String?,
                                      isPlaying: Bool, currentTime: TimeInterval) -> Bool {
        !recorderActive && loadedURL == url && playingClipID == nil && (isPlaying || currentTime > 0)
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
