import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// A Library row's speaker line, tag chips, VoiceOver summary and status (redesign §5.3).
@Suite("Library row")
struct LibraryRowTests {
    static func s(_ name: String, _ label: SpeakerLabelState, _ ordinal: Int, seconds: Double = 20) -> RowSpeaker {
        RowSpeaker(name: name, label: label, cleanSeconds: seconds, ordinal: ordinal)
    }

    @Test func speakersNoSpeakersIsEmpty() {
        #expect(LibraryRowText.speakers([]) == "")
    }

    @Test(arguments: [
        ([Self.s("Liam", .named, 1)], "Liam"),
        ([Self.s("Liam", .named, 1), Self.s("Karan", .autoLabelled, 2)], "Liam and Karan"),
        ([Self.s("Liam", .named, 1), Self.s("Speaker 2", .unnamed, 2)], "Liam and 1 other"),
        ([Self.s("Liam", .named, 1), Self.s("Speaker 2", .unnamed, 2), Self.s("Speaker 3", .suggested, 3)], "Liam and 2 others"),
        ([Self.s("Liam", .named, 1), Self.s("Karan", .named, 2), Self.s("Speaker 3", .unnamed, 3)], "Liam, Karan and 1 other"),
        ([Self.s("Liam", .named, 1), Self.s("Karan", .named, 2), Self.s("Priya", .named, 3), Self.s("Tom", .autoLabelled, 4),
          Self.s("Speaker 5", .unnamed, 5)], "Liam, Karan and 3 others"),
        ([Self.s("Speaker 1", .unnamed, 1)], "1 voice"),
        ([Self.s("Speaker 1", .unnamed, 1), Self.s("Speaker 2", .suggested, 2)], "2 voices"),
    ])
    func speakersOutputs(_ speakers: [RowSpeaker], _ expected: String) {
        #expect(LibraryRowText.speakers(speakers) == expected)
    }

    /// Round 3: the speaker line as parts (each named person with their colour) joins to exactly the string.
    @Test func speakerPartsJoinToTheSameString() {
        let p = { (n: String, l: SpeakerLabelState, o: Int, slot: Int) in
            RowSpeaker(name: n, label: l, cleanSeconds: 20, ordinal: o, slot: slot, profileID: UUID())
        }
        let lists: [[RowSpeaker]] = [
            [], [p("Liam", .named, 1, 0)], [p("Liam", .named, 1, 0), p("Karan", .autoLabelled, 2, 7)],
            [p("Liam", .named, 1, 0), p("Speaker 2", .unnamed, 2, 1)],
            [p("Liam", .named, 1, 0), p("Karan", .named, 2, 1), p("Priya", .named, 3, 2), p("Speaker 4", .suggested, 4, 3)],
            [p("Speaker 1", .unnamed, 1, 0)], [p("Speaker 1", .unnamed, 1, 0), p("Speaker 2", .suggested, 2, 1)],
            [p("Karan", .autoLabelled, 2, 5), p("Speaker 1", .unnamed, 1, 0), p("Liam", .named, 3, 0)],
        ]
        for list in lists {
            #expect(LibraryRowText.speakerParts(list).map(\.string).joined() == LibraryRowText.speakers(list))
        }
        let parts = LibraryRowText.speakerParts(lists[4])
        #expect(parts.count == 4)
        #expect(parts.map(\.string) == ["Liam", ", ", "Karan", " and 2 others"])
        guard case .person(_, let slot, _) = parts[2] else { Issue.record("not a person"); return }
        #expect(slot == 1)
        #expect(LibraryRowText.speakerParts(lists[6]) == [.text("2 voices")])
        // A suggestion's name is never a person part.
        #expect(LibraryRowText.speakerParts([p("Karan", .suggested, 1, 1)]) == [.text("1 voice")])
    }

    @Test func speakersNamedFirstTwoInOrdinalOrder() {
        let out = LibraryRowText.speakers([Self.s("Karan", .autoLabelled, 2), Self.s("Speaker 1", .unnamed, 1), Self.s("Liam", .named, 3)])
        #expect(out == "Karan, Liam and 1 other")
    }

    @Test func speakersSuggestionIsNeverPrinted() {
        // The caller passes the display name ("Speaker 2"); even a name in a suggested speaker's slot is an "other".
        #expect(LibraryRowText.speakers([Self.s("Liam", .named, 1), Self.s("Karan", .suggested, 2)]) == "Liam and 1 other")
        #expect(LibraryRowText.speakers([Self.s("Karan", .suggested, 1)]) == "1 voice")
    }

    @Test func speakersOthersNeedEnoughSpeechToIdentify() {
        let minimum = MatchPolicy.default.minIdentifySeconds
        #expect(minimum == 3)
        #expect(LibraryRowText.speakers([Self.s("Liam", .named, 1), Self.s("Speaker 2", .unnamed, 2, seconds: minimum - 0.1)]) == "Liam")
        #expect(LibraryRowText.speakers([Self.s("Liam", .named, 1), Self.s("Speaker 2", .unnamed, 2, seconds: minimum)]) == "Liam and 1 other")
        #expect(LibraryRowText.speakers([Self.s("Speaker 1", .unnamed, 1, seconds: 1)]) == "")
        // A named speaker counts whatever its speech.
        #expect(LibraryRowText.speakers([Self.s("Liam", .named, 1, seconds: 0.5)]) == "Liam")
    }

    @Test func tagsShowTheFirstTwoAndCountTheRest() {
        #expect(LibraryRowText.tags([]) == ([], 0))
        #expect(LibraryRowText.tags(["Work"]) == (["Work"], 0))
        #expect(LibraryRowText.tags(["Ideas", "Work"]) == (["Ideas", "Work"], 0))
        #expect(LibraryRowText.tags(["Ideas", "Personal", "Work"]) == (["Ideas", "Personal"], 1))
        #expect(LibraryRowText.tags(["A", "B", "C", "D"], max: 1) == (["A"], 3))
    }

    @Test func accessibilitySummarySample() {
        let text = LibraryRowText.accessibilitySummary(title: "Weekly sync", spokenDuration: "12 minutes 48 seconds",
                                                       speakers: "Liam and 1 other", tags: ["Ideas", "Work", "Zebra"],
                                                       isNew: true)
        #expect(text == "Weekly sync, 12 minutes 48 seconds, Liam and 1 other, tagged Ideas, Work and 1 more. New.")
    }

    @Test func accessibilitySummaryLeavesOutEmptyParts() {
        #expect(LibraryRowText.accessibilitySummary(title: "Weekly sync", spokenDuration: "20 seconds",
                                                    speakers: "", tags: [], isNew: false)
                == "Weekly sync, 20 seconds.")
        #expect(LibraryRowText.accessibilitySummary(title: "Weekly sync", spokenDuration: "20 seconds",
                                                    speakers: "2 voices", tags: ["Work"], isNew: true)
                == "Weekly sync, 20 seconds, 2 voices, tagged Work. New.")
        #expect(LibraryRowText.tagFilterLabel("Work") == "Filter by tag Work")
    }

    // MARK: Status

    static func make(_ stage: RecordingStage, reason: QueueReason? = nil, unseen: Bool = false,
                     setupFailed: Bool = false) -> LibraryRowStatus {
        LibraryRowStatus.make(stage: stage, queueReason: reason, hasUnseenResult: unseen, snapshot: nil,
                              setupFailed: setupFailed)
    }

    @Test func statusCapturingIsRecording() {
        #expect(Self.make(.capturing) == .recording)
        #expect(Self.make(.capturing).text == "Recording")
    }

    @Test func statusFailedIsFailed() {
        #expect(Self.make(.failed) == .failed)
        #expect(Self.make(.failed).text == "Couldn't process")
    }

    @Test func statusWaitingForSetup() {
        #expect(Self.make(.queued, reason: .modelsNotReady) == .waiting(text: "Waiting for setup"))
        #expect(Self.make(.queued, reason: .modelsNotReady, setupFailed: true) == .waiting(text: "Setup couldn't finish"))
        // Setup failed with the recording queued behind another: it cannot start either.
        #expect(Self.make(.queued, reason: .waitingForTurn, setupFailed: true) == .waiting(text: "Setup couldn't finish"))
    }

    @Test func statusOtherProcessingShowsTheCardTextAndProgress() {
        let status = Self.make(.transcribing)
        let state = ProcessingViewState(stage: .transcribing, queueReason: nil, snapshot: nil)
        #expect(status == .processing(text: state.cardText, fraction: state.overall))
        #expect(status.text == "Transcribing… 1/3")
        #expect(Self.make(.separating).text == "Separating speakers… 2/3")
    }

    @Test func statusReadyIsNewUntilSeen() {
        #expect(Self.make(.ready, unseen: true) == .ready(isNew: true))
        #expect(Self.make(.ready) == .ready(isNew: false))
        #expect(Self.make(.ready).text == nil)
    }

    @Test func statusAccessibilityValues() {
        let all: [LibraryRowStatus] = [.recording, .processing(text: "x", fraction: 0.5), .waiting(text: "y"), .failed,
                                       .ready(isNew: true), .ready(isNew: false)]
        #expect(all.map(\.accessibilityValue) == ["recording", "processing", "waiting", "failed", "new", "ready"])
    }
}
