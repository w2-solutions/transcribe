import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The transcript header's people chips (`transcript-redesign.md` "Header"): order of first speaking, how each kind is
/// drawn (a discarded voice never as needing a name), each kind's menu, and "Play Karan's turns".
@Suite("Transcript chips")
struct TranscriptChipsTests {
    static let karanID = UUID()

    static func speaker(_ key: SpeakerKey, ordinal: Int, label: SpeakerLabelState, name: String,
                        profileID: UUID? = nil, suggested: String? = nil, discarded: Bool = false,
                        source: SpeakerSource = .mic) -> TranscriptSpeaker {
        TranscriptSpeaker(key: key, ordinal: ordinal, slot: ordinal - 1, label: label, name: name, profileID: profileID,
                          suggestedProfileID: suggested == nil ? nil : UUID(), suggestedName: suggested,
                          cleanSeconds: 20, totalSeconds: 30, source: source, isDiscarded: discarded)
    }

    static let karan = speaker("S1", ordinal: 1, label: .autoLabelled, name: "Karan", profileID: karanID)
    static let liam = speaker("S2", ordinal: 2, label: .named, name: "Liam", profileID: UUID())
    static let priya = speaker("S3", ordinal: 3, label: .suggested, name: "Speaker 3", suggested: "Priya")
    static let unnamed = speaker("S4", ordinal: 4, label: .unnamed, name: "Speaker 4")
    static let gone = speaker("S5", ordinal: 5, label: .unnamed, name: "Speaker 5", discarded: true)

    static func turn(_ key: SpeakerKey?, _ start: TimeInterval, _ end: TimeInterval) -> Turn {
        Turn(id: UUID(), speakerKey: key, range: TimeRange(start: start, end: end), words: [])
    }

    /// One chip per speaker heard, in order of first speaking; a speaker with no turn is left out.
    @Test func chipsFollowTheOrderOfFirstSpeaking() {
        let chips = TranscriptChips.chips(speakers: [Self.liam, Self.karan, Self.priya, Self.unnamed],
                                          turnKeys: ["S1", "S2", nil, "S1", "S3", "S2"])
        #expect(chips.map(\.key) == ["S1", "S2", "S3"])
        #expect(chips.map(\.title) == ["Karan", "Liam", "Priya?"])
        #expect(chips.map(\.accessibilityValue) == ["autoLabelled", "named", "suggested"])
    }

    /// A discarded voice keeps "Speaker 5" and is never drawn dashed, asked about or offered for discard again.
    @Test func aDiscardedVoiceNeverLooksLikeItNeedsAName() {
        let chip = TranscriptChips.chip(Self.gone)
        #expect(chip.kind == .discarded)
        #expect(chip.title == "Speaker 5")
        #expect(chip.tapAction == nil)
        #expect(chip.menu.map(\.action) == [.name, .playTurns])
        #expect(!chip.menu.contains { $0.action == .discard })
        #expect(chip.accessibilityLabel == "Speaker 5, discarded")
    }

    @Test func aPersonOffersRenameNotThemPlayAndOpen() {
        let chip = TranscriptChips.chip(Self.karan)
        #expect(chip.kind == .autoLabelled)
        #expect(chip.profileID == Self.karanID)
        #expect(chip.menu.map(\.title) == ["Rename…", "This isn’t Karan", "Play Karan’s turns", "Open Karan"])
        #expect(chip.menu.map(\.macTitle) == ["Rename…", "This Isn’t Karan", "Play Karan’s Turns", "Open Karan"])
        #expect(chip.menu.map(\.slug) == ["rename", "notThem", "play", "open"])
        #expect(chip.menu.last?.action == .open(profileID: Self.karanID))
        #expect(chip.accessibilityLabel == "Karan, recognised automatically")
    }

    /// A name kept as text (Remember off) has no person page to open.
    @Test func aNameWithoutAVoiceHasNoOpen() {
        let kept = Self.speaker("S6", ordinal: 6, label: .named, name: "Dana")
        #expect(TranscriptChips.chip(kept).menu.map(\.slug) == ["rename", "notThem", "play"])
    }

    @Test func anUnnamedVoiceOffersNamePlayAndDiscard() {
        let chip = TranscriptChips.chip(Self.unnamed)
        #expect(chip.kind == .unnamed)
        #expect(chip.menu.map(\.title) == ["Name…", "Play Speaker 4’s turns", "Discard Voice…"])
        #expect(chip.menu.last?.isDestructive == true)
    }

    /// A suggestion opens the Name sheet at once; its name is never used as a name in a menu or label.
    @Test func aSuggestionOpensTheNameSheet() {
        let chip = TranscriptChips.chip(Self.priya)
        #expect(chip.kind == .suggested)
        #expect(chip.tapAction == .name)
        #expect(chip.menu.isEmpty)
        #expect(chip.name == "Speaker 3")
        #expect(chip.accessibilityLabel == "Priya?, suggested")
    }

    @Test func discardWording() {
        #expect(TranscriptChips.discardTitle("Speaker 4") == "Discard “Speaker 4”?")
        #expect(TranscriptChips.discardedToast("Speaker 4") == "Discarded “Speaker 4”")
        #expect(TranscriptChips.discardMessage("Speaker 4").hasPrefix("Discard keeps “Speaker 4” in this transcript"))
        #expect(TranscriptSpeakerPlayback.playingLine("Karan") == "Playing Karan’s turns")
    }

    // MARK: Play Karan's turns

    static let turns = [turn("S1", 0, 5), turn("S2", 5, 9), turn("S1", 9, 14), turn("S2", 14, 20), turn(nil, 20, 22)]

    @Test func playingStartsAtTheirFirstTurn() {
        #expect(TranscriptSpeakerPlayback.start(for: "S2", in: Self.turns) == 5)
        #expect(TranscriptSpeakerPlayback.start(for: "S1", in: Self.turns) == 0)
        #expect(TranscriptSpeakerPlayback.start(for: "S1", in: Self.turns, from: 10) == 10)
        #expect(TranscriptSpeakerPlayback.start(for: "S1", in: Self.turns, from: 15) == nil)
        #expect(TranscriptSpeakerPlayback.start(for: "S9", in: Self.turns) == nil)
    }

    /// Entering someone else's turn jumps to their next one; after their last, playback stops.
    @Test func otherTurnsAreSkipped() {
        #expect(TranscriptSpeakerPlayback.step(enteringTurn: 0, at: 0, key: "S1", turns: Self.turns) == .keepPlaying)
        #expect(TranscriptSpeakerPlayback.step(enteringTurn: 1, at: 5, key: "S1", turns: Self.turns) == .seek(9))
        #expect(TranscriptSpeakerPlayback.step(enteringTurn: 3, at: 14, key: "S1", turns: Self.turns) == .stop)
        #expect(TranscriptSpeakerPlayback.step(enteringTurn: 2, at: 9, key: "S2", turns: Self.turns) == .seek(14))
        #expect(TranscriptSpeakerPlayback.step(enteringTurn: 4, at: 20, key: "S2", turns: Self.turns) == .stop)
        #expect(TranscriptSpeakerPlayback.step(enteringTurn: nil, at: 3, key: "S2", turns: Self.turns) == .seek(5))
    }

    /// A turn of theirs that overlaps the other speaker's and already holds the playhead keeps playing.
    @Test func anOverlappingTurnOfTheirsKeepsPlaying() {
        let overlap = [Self.turn("S1", 0, 6), Self.turn("S2", 4, 10)]
        #expect(TranscriptSpeakerPlayback.step(enteringTurn: 0, at: 5, key: "S2", turns: overlap) == .keepPlaying)
    }
}
