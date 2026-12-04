import Foundation
import TranscribeCore

/// Highlights inside one turn's text (Character offsets into the displayed text): the now-playing phrase, Find's
/// matches and the current match.
public struct TurnHighlights: Equatable, Sendable {
    public var nowPlaying: Range<Int>?
    public var searchHits: [Range<Int>]
    public var currentHit: Range<Int>?

    public init(nowPlaying: Range<Int>? = nil, searchHits: [Range<Int>] = [], currentHit: Range<Int>? = nil) {
        self.nowPlaying = nowPlaying; self.searchHits = searchHits; self.currentHit = currentHit
    }

    public static let none = TurnHighlights()
}

/// Everything one transcript turn row draws, as values (`TurnRow` in the apps). The list applies `.equatable()` to its
/// rows, so a row redraws only when one of these changed: every value that changes what the row shows or offers must be
/// part of `==`, the read-only flag of a shared transcript included (M25: `speakerActions`).
public struct TurnRowContent: Equatable, Sendable {
    public var index: Int
    public var speaker: TranscriptSpeaker?
    public var timestamp: String
    /// The turn's start for VoiceOver ("7 seconds").
    public var spokenTime: String
    public var text: String
    public var hasMark: Bool
    public var highlights: TurnHighlights
    /// Whether the header names the speaker: only when the speaker differs from the previous turn's.
    public var showsSpeaker: Bool
    /// The turn that holds the playback position.
    public var isPlayingTurn: Bool
    /// The 0.25 s pressed flash after a tap.
    public var flash: Bool
    /// False when the audio is not on this device or a recording is running: the time is plain text, and a tap does
    /// not play.
    public var canPlay: Bool
    /// False on a shared transcript (`sharing-ui.md` "Read-only turns"): the speaker's name is plain text (no chip
    /// button) and there is no Change speaker.
    public var speakerActions: Bool

    public init(index: Int, speaker: TranscriptSpeaker?, timestamp: String, spokenTime: String, text: String,
                hasMark: Bool, highlights: TurnHighlights, showsSpeaker: Bool, isPlayingTurn: Bool, flash: Bool,
                canPlay: Bool, speakerActions: Bool) {
        self.index = index; self.speaker = speaker; self.timestamp = timestamp; self.spokenTime = spokenTime
        self.text = text; self.hasMark = hasMark; self.highlights = highlights; self.showsSpeaker = showsSpeaker
        self.isPlayingTurn = isPlayingTurn; self.flash = flash; self.canPlay = canPlay
        self.speakerActions = speakerActions
    }

    /// Change speaker is offered: the turn has a speaker and the transcript is the user's own.
    public var offersChangeSpeaker: Bool { speakerActions && speaker != nil }
}
