import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The values a transcript turn row draws (`TurnRowContent`, M25). The apps' rows are `.equatable()` and compare these
/// values, so a value missing from `==` would leave a row drawn as it was: a shared transcript's row would keep the
/// owner's speaker button and Change speaker when the flag changed, and the other way round.
@Suite struct TurnRowEqualityTests {
    static let karan = TranscriptSpeaker(key: "S2", ordinal: 2, slot: 1, label: .named, name: "Karan")

    static func row(speakerActions: Bool = true, speaker: TranscriptSpeaker? = karan, canPlay: Bool = true,
                    highlights: TurnHighlights = .none) -> TurnRowContent {
        TurnRowContent(index: 3, speaker: speaker, timestamp: "0:07", spokenTime: "7 seconds", text: "Uh yes, testing.",
                       hasMark: false, highlights: highlights, showsSpeaker: true, isPlayingTurn: false, flash: false,
                       canPlay: canPlay, speakerActions: speakerActions)
    }

    @Test func theReadOnlyFlagIsPartOfEquality() {
        #expect(Self.row() == Self.row())
        #expect(Self.row(speakerActions: true) != Self.row(speakerActions: false),
                "a row that turned read-only must draw again")
    }

    @Test func everyDrawnValueCounts() {
        #expect(Self.row(canPlay: true) != Self.row(canPlay: false))
        #expect(Self.row(speaker: nil) != Self.row())
        #expect(Self.row(highlights: TurnHighlights(nowPlaying: 0..<2)) != Self.row())
    }

    @Test func changeSpeakerOnlyOnTheUsersOwnTurnsWithASpeaker() {
        #expect(Self.row().offersChangeSpeaker)
        #expect(!Self.row(speakerActions: false).offersChangeSpeaker, "a shared transcript is read-only")
        #expect(!Self.row(speaker: nil).offersChangeSpeaker)
    }

    /// A shared copy's speakers (`TranscriptSpeaker(shared:)`): the sent name, a recognised one drawn as a guess,
    /// else "Speaker N", in the sender's colour, never with a voice profile.
    @Test func sharedSpeakersAreDrawnFromTheSentNames() {
        let named = TranscriptSpeaker(shared: SharedSpeaker(key: "S1", ordinal: 1, colourSlot: 4, name: "Liam", auto: false))
        let auto = TranscriptSpeaker(shared: SharedSpeaker(key: "S2", ordinal: 2, colourSlot: 1, name: "Karan", auto: true))
        let unnamed = TranscriptSpeaker(shared: SharedSpeaker(key: "S3", ordinal: 3, colourSlot: 2, name: nil, auto: false))
        #expect(named.chipStyle == .filled(recognised: false) && named.name == "Liam" && named.slot == 4)
        #expect(auto.chipStyle == .filled(recognised: true))
        #expect(unnamed.chipStyle == .unnamed && unnamed.name == "Speaker 3")
        #expect([named, auto, unnamed].allSatisfy { $0.profileID == nil && $0.suggestedProfileID == nil })
    }

    /// The withdrawal notices (`sharing-ui.md` "Withdrawn"): one copy names it; a whole sender is worded so the user's
    /// own Stop Receiving on another device does not read as the sender's choice.
    @Test func withdrawalNotices() {
        let one = SharedRemovalNotice(senderName: "Sam", keys: ["k1"], wholeSender: false)
        let all = SharedRemovalNotice(senderName: "Sam", keys: ["k1", "k2"], wholeSender: true)
        #expect(SharedTranscriptModel.withdrawalNotice(one, title: "Weekly sync") == "Sam stopped sharing “Weekly sync”.")
        #expect(SharedTranscriptModel.withdrawalNotice(one, title: "Weekly sync", inPlace: true)
                == "Sam stopped sharing this recording.")
        #expect(SharedTranscriptModel.withdrawalNotice(all, title: "Weekly sync")
                == "Recordings from Sam are no longer shared with you.")
        #expect(SharedTranscriptModel.withdrawalNotice(SharedRemovalNotice(senderName: nil, keys: [], wholeSender: true),
                                                       title: "x") == "Recordings from someone are no longer shared with you.")
        let found = SharedTranscriptModel.removal(of: ["k2"], in: [one, all])
        #expect(found?.0 == all && found?.1 == "k2")
        #expect(SharedTranscriptModel.removal(of: ["k9"], in: [one, all]) == nil)
    }
}
