import Foundation
import Observation
import TranscribeCore

// Chat while recording (Mac; glass build of 2026-12-19, decision 5; board M-Recording-Chat): the chat panel over the
// live text so far. It uses the first ready model on this Mac exactly as a transcript's chat does
// (`ModelRanking.chatPick`), sees only the live text (no speaker names: speakers are separated after Stop), is never
// saved, and never touches the recorder.
//
// The live text has no times (`LiveText` is two strings), so `LiveChatContext` stamps the confirmed text against the
// recorder's elapsed time as it grows; a chat's transcript is replaced before each question
// (`TranscriptChat.replaceTranscript`), so an answer reads what had been said when it was asked.

/// The times of a growing text: each piece of confirmed live text with the span of the recording it arrived in. Pure.
struct LiveTextStamps: Equatable, Sendable {
    /// One arrival: `length` characters from `start`, said between `from` and `to` (seconds of the recording).
    struct Chunk: Equatable, Sendable {
        var start: Int
        var length: Int
        var from: TimeInterval
        var to: TimeInterval
    }

    /// The live step confirms text about this long after it was said (`FluidLiveRecording.liveConfig`'s lookahead).
    static let lag: TimeInterval = 1
    /// The live text arrives in steps of about this long.
    static let step: TimeInterval = 2
    /// Slow speech, in characters a second: a piece of text is never stamped as longer than this makes it. It bounds
    /// a piece that arrives after a silence (its time is when it was said, not when the silence began), while text
    /// first seen long after it was said (a chat opened mid-recording) still spreads over the time before it.
    static let slowestCharactersPerSecond: Double = 5

    private(set) var text = ""
    private(set) var chunks: [Chunk] = []

    /// The time the stamped text reaches.
    var coveredUpTo: TimeInterval { chunks.last?.to ?? 0 }

    /// Notes the confirmed text at `elapsed`. Returns whether anything changed. Text that grew gets a new chunk; text
    /// that was rewritten (the confirmed text is replaced from some point) keeps the stamps of what stayed.
    @discardableResult
    mutating func note(confirmed: String, elapsed: TimeInterval) -> Bool {
        guard confirmed != text else { return false }
        let old = Array(text)
        let new = Array(confirmed)
        var common = 0
        let limit = min(old.count, new.count)
        while common < limit, old[common] == new[common] { common += 1 }
        if common < old.count { truncate(to: common) }
        let added = new.count - common
        if added > 0 {
            let previous = coveredUpTo
            let to = max(previous, max(0, elapsed.isFinite ? elapsed - Self.lag : 0))
            let longest = Double(added) / Self.slowestCharactersPerSecond + Self.step
            let from = min(to, max(previous, to - longest))
            chunks.append(Chunk(start: common, length: added, from: from, to: to))
        }
        text = confirmed
        return true
    }

    /// Keeps the stamps of the first `count` characters.
    private mutating func truncate(to count: Int) {
        while let last = chunks.last, last.start >= count { chunks.removeLast() }
        guard var last = chunks.last, last.start + last.length > count else { return }
        let to = time(at: count)
        last.length = count - last.start
        last.to = to
        chunks[chunks.count - 1] = last
    }

    /// When the character at `offset` was said: within its chunk, in proportion to its place. An offset at or past
    /// the end reads `coveredUpTo`.
    func time(at offset: Int) -> TimeInterval {
        guard let chunk = chunks.last(where: { $0.start <= offset }) else { return chunks.first?.from ?? 0 }
        guard chunk.length > 0 else { return chunk.to }
        let place = min(1, max(0, Double(offset - chunk.start) / Double(chunk.length)))
        return chunk.from + (chunk.to - chunk.from) * place
    }

    /// A line is cut at a sentence end once it is this long (about 15 s of talk), so a cited time is near what it cites.
    static let lineLength = 220
    /// Text with no sentence end is cut at a space once a line is this long.
    static let longestLine = 440

    /// The text as lines: sentences grouped to about `lineLength` characters, each with the time of its first and
    /// last character.
    func lines() -> [(start: TimeInterval, end: TimeInterval, text: String)] {
        let characters = Array(text)
        var out: [(start: TimeInterval, end: TimeInterval, text: String)] = []
        var lineStart = 0
        var previous: Character?
        func close(_ end: Int) {
            let piece = String(characters[lineStart..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { out.append((start: time(at: lineStart), end: time(at: end), text: piece)) }
            lineStart = end
        }
        for (index, character) in characters.enumerated() {
            let length = index + 1 - lineStart
            if character.isWhitespace || character.isNewline {
                let endsSentence = previous.map { ".?!…。？！".contains($0) } ?? false
                if (endsSentence && length >= Self.lineLength) || length >= Self.longestLine { close(index + 1) }
            }
            previous = character
        }
        if lineStart < characters.count { close(characters.count) }
        return out
    }
}

/// The live text of one recording as a chat reads it: stamped as it grows, and made into a `ChatTranscript` on demand.
@MainActor @Observable
public final class LiveChatContext {
    public let recordingID: UUID
    public let title: String
    public let startedAt: Date
    /// The recording's pinned language (ISO 639-1), or nil when automatic.
    public let language: String?

    /// The time the stamped live text reaches ("Live · up to 12:01").
    public private(set) var coveredUpTo: TimeInterval = 0
    /// Counts the changes of the text: a chat's transcript is replaced only when this has moved.
    public private(set) var revision = 0

    @ObservationIgnored private var stamps = LiveTextStamps()
    @ObservationIgnored private var elapsed: TimeInterval = 0

    /// What a live line's speaker reads as: never a person's name, since speakers are separated after Stop (the name
    /// the chat already gives a turn with no speaker).
    public nonisolated static let speakerLabel = SummaryInputs.unknownSpeakerName

    public init(recordingID: UUID, title: String, startedAt: Date, language: String?) {
        self.recordingID = recordingID; self.title = title; self.startedAt = startedAt; self.language = language
    }

    /// Call on every change of `recorder.liveText.confirmed`: stamps the new text with a time. Cheap string work.
    public func note(confirmed: String, elapsed: TimeInterval) {
        if elapsed.isFinite { self.elapsed = max(self.elapsed, elapsed) }
        guard stamps.note(confirmed: confirmed, elapsed: elapsed) else { return }
        coveredUpTo = stamps.coveredUpTo
        revision += 1
    }

    /// The live text so far as a chat's transcript: one line per group of sentences, each starting at its stamp, the
    /// speaker never a person's name, filler words removed as in every chat. Its length is the recording's so far.
    public func transcript() -> ChatTranscript {
        let turns = stamps.lines().map { line -> (start: TimeInterval, end: TimeInterval?, speaker: String, text: String) in
            (start: line.start, end: Optional(line.end), speaker: Self.speakerLabel, text: line.text)
        }
        return ChatTranscript(id: recordingID.uuidString, title: title, date: startedAt,
                              duration: max(elapsed, coveredUpTo), lines: ChatTranscript.lines(turns: turns),
                              language: language)
    }
}

/// The chat of the recording that is running: makes the chat, follows the live text and gives the chat the text so
/// far before each question. It only reads the recorder (`recordingID`, `startedAt`, `elapsed`, `liveText`); it never
/// pauses, stops or changes a recording. Nothing is saved: `end()`, or dropping the session, ends the chat.
@MainActor @Observable
public final class LiveChatSession {
    @ObservationIgnored private let env: AppEnvironment
    /// Made by `open()`; the first ready model on this Mac, as a transcript's chat. nil before `open()`, after
    /// `end()`, with no recording running, and in a build with no language models.
    public private(set) var chat: TranscriptChat?
    private var context: LiveChatContext?
    /// The context's revision the chat's transcript was made from.
    @ObservationIgnored private var sentRevision = -1

    public init(env: AppEnvironment) {
        self.env = env
    }

    /// The time the live text the chat can read reaches.
    public var coveredUpTo: TimeInterval { context?.coveredUpTo ?? 0 }

    /// Makes the chat for the running recording (once), over the live text so far.
    public func open() {
        follow()
        guard chat == nil, let context else { return }
        makeChat(context)
    }

    /// Notes the recorder's text now. Call from the view's `onChange` of `recorder.liveText` (and it is safe to call
    /// at any time): a recording that ended ends the chat, and a new recording starts a new context.
    public func follow() {
        let recorder = env.recorder
        guard let id = recorder.recordingID, recorder.isActive else {
            if context != nil { end() }
            return
        }
        if context?.recordingID != id {
            end()
            context = LiveChatContext(recordingID: id, title: LiveChatCopy.recordingTitle,
                                      startedAt: recorder.startedAt ?? env.clock.now,
                                      language: Self.languageCode(env.settings.language))
        }
        context?.note(confirmed: recorder.liveText.confirmed, elapsed: recorder.elapsed)
    }

    /// Call before `chat.send`: the chat gets the live text as it is now. While an answer is being made nothing
    /// changes (the chat sends nothing then either).
    public func refreshBeforeSend() {
        follow()
        guard let chat, let context, context.revision != sentRevision else { return }
        if chat.replaceTranscript(context.transcript()) { sentRevision = context.revision }
    }

    /// New Chat: ends this chat and makes another over the live text so far, with the model the list picks now.
    public func newChat() {
        chat?.stop()
        chat = nil
        follow()
        if let context { makeChat(context) }
    }

    /// An empty chat picks its model again when the list or a model's availability changes
    /// (`TranscriptChat.wantsNewPick`), as a transcript's chat does.
    public func repickIfEmpty() {
        guard let chat, chat.wantsNewPick else { return }
        newChat()
    }

    /// Ends the chat (the recording stopped, or the pane went): an answer in flight stops, and nothing is kept.
    public func end() {
        chat?.stop()
        chat = nil
        context = nil
        sentRevision = -1
    }

    private func makeChat(_ context: LiveChatContext) {
        let transcript = context.transcript()
        if let ranking = env.ranking {
            chat = TranscriptChat(transcript: transcript, summary: nil, ranking: ranking, jobs: env.summaries)
        } else if let providers = env.providers {
            chat = TranscriptChat(transcript: transcript, summary: nil, provider: providers.onDevice,
                                  jobs: env.summaries)
        } else {
            chat = nil
            return
        }
        sentRevision = context.revision
    }

    static func languageCode(_ hint: LanguageHint) -> String? {
        switch hint {
        case .automatic: nil
        case .language(let code): code
        }
    }
}

/// The live chat panel's words.
public enum LiveChatCopy {
    public static let title = "Chat while recording"

    /// "Live · up to 12:01".
    public static func live(upTo: String) -> String { "Live · up to \(upTo)" }

    /// `live(upTo:)` from seconds, written as the recording's clock writes them.
    public static func live(upToSeconds seconds: TimeInterval) -> String { live(upTo: DisplayFormat.duration(seconds)) }

    public static let intro = "Ask about what has been said so far. Answers follow the recording as it grows."
    public static let namesLater = "Names come after you stop, when speakers are separated."
    public static let suggestions = ["Summarise so far", "Any open questions?", "What should I ask next?"]
    /// Under the field. It names no place: the chat uses the first ready model of the user's list, which may be a
    /// model on this Mac or a Claude model with their own key. The chat ends with the recording (the board's "stays
    /// open after you stop" is not built).
    public static let footnote = "Answers are made from the live text so far, by the model your chats use. Recording carries on while you chat. The chat ends when you stop; chats aren’t saved."
    /// The Chat button on the recording pane, and its key.
    public static let button = "Chat"
    public static let buttonKey = "⌘J"
    /// The transcript's title a live chat's model is told (a recording has no title of its own until it is named).
    public static let recordingTitle = "Recording in progress"
}
