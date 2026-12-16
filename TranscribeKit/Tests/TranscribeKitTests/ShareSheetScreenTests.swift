import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The share sheet screen's small decisions (`ShareSheetScreen.swift`, tranche 2.15): the "They get" segments, what a
/// row says to VoiceOver and the UI tests, the "Change in Work’s sharing" link, and what happens after each invitation
/// Share starts.
@Suite("ShareSheetScreen")
struct ShareSheetScreenTests {
    typealias Person = ShareSheetModel.Person

    let sam = UUID(uuidString: "00000000-0000-0000-0000-00000000005A")!
    let dana = UUID(uuidString: "00000000-0000-0000-0000-0000000000DA")!
    let work = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!

    @Test func theSegmentsAreSummaryTranscriptAudio() {
        #expect(ShareSheetModel.levelOptions == [.summary, .transcript, .audio])
        #expect(ShareSheetModel.levelTitles == ["Summary", "Transcript", "Audio"])
        #expect(ShareSheetModel.levelLines == ["The summary only. Not the transcript or the audio.",
                                               "The transcript and summary. Not the audio.",
                                               "The audio, transcript and summary."])
    }

    @Test func theSegmentIndexFollowsTheLevel() {
        var m = ShareSheetModel(targetTitle: "Site handover with Karan",
                                people: [Person(id: sam, name: "Sam", pairing: .paired)])
        #expect(m.levelIndex == 1)
        m.setLevel(index: 2)
        #expect(m.level == .audio && m.levelIndex == 2 && m.levelChanged)
        m.setLevel(index: 0)
        #expect(m.level == .summary && m.levelIndex == 0)
        m.setLevel(index: 7)
        #expect(m.level == .summary, "an index past the end changes nothing")
    }

    @Test func aRowSaysItsPairingAndWhetherItIsTicked() {
        let samRow = Person(id: sam, name: "Sam", pairing: .paired, currentLevel: .transcript)
        let danaRow = Person(id: dana, name: "Dana", pairing: .notInvited)
        var m = ShareSheetModel(targetTitle: "Site handover with Karan", people: [samRow, danaRow])
        #expect(m.accessibilityValue(for: m.people[0]) == "paired, ticked")
        #expect(m.accessibilityValue(for: m.people[1]) == "notInvited")
        m.toggle(dana)
        #expect(m.accessibilityValue(for: m.people[1]) == "notInvited, ticked")
        #expect(m.accessibilityLabel(for: m.people[1]) == "Dana, Not invited · gets an invite when you share")
        #expect(m.accessibilityLabel(for: m.people[0]) == "Sam, Has the transcript")
    }

    @Test func onlyARowLockedByARuleLinksToThatRule() {
        let locked = Person(id: sam, name: "Sam", pairing: .paired, viaRuleName: "Work", viaLevel: .transcript,
                            viaTarget: .tag(work))
        let own = Person(id: dana, name: "Dana", pairing: .paired, currentLevel: .summary, viaRuleName: "Work",
                         viaLevel: .transcript, viaTarget: .tag(work))
        let m = ShareSheetModel(targetTitle: "Site handover with Karan", people: [locked, own])
        let lockedRow = m.people.first { $0.id == sam }!
        let ownRow = m.people.first { $0.id == dana }!
        #expect(m.changeInLink(for: lockedRow) == "Change in Work’s sharing")
        #expect(m.accessibilityValue(for: lockedRow) == "paired, ticked", "drawn ticked")
        #expect(m.changeInLink(for: ownRow) == nil, "an ordinary row changes with its own box")
    }

    @Test func afterAnInvitationTheSheetGoesOnOrStops() {
        #expect(ShareSheetInviteStep.after(.saved, name: "Dana", platform: .iPhone) == .next)
        #expect(ShareSheetInviteStep.after(.cancelled, name: "Dana", platform: .iPhone) == .stop(error: nil))
        #expect(ShareSheetInviteStep.after(.stoppedSharing, name: "Dana", platform: .mac) == .stop(error: nil))
        #expect(ShareSheetInviteStep.after(.failed, name: "Dana", platform: .iPhone)
                == .stop(error: "Couldn't prepare the invitation. Check your connection and try again."))
        #expect(ShareSheetInviteStep.after(.failed, name: "Dana", platform: .mac)
                == .stop(error: "This Mac couldn't open the invitation window. Invite Dana from Transcribe on your iPhone."))
        #expect(ShareSheetInviteStep.couldNotPrepare
                == .stop(error: "Couldn't prepare the invitation. Check your connection and try again."))
    }
}
