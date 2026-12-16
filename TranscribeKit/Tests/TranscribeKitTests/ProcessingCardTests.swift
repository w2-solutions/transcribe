import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The redesigned processing card (`transcript-redesign.md` "After you stop"; `ProcessingCard`).
@Suite("ProcessingCard")
struct ProcessingCardTests {
    @Test func stepValuesAndSymbols() {
        #expect(ProcessingCard.value(.done) == "done")
        #expect(ProcessingCard.value(.active(fraction: 0.6)) == "running")
        #expect(ProcessingCard.value(.active(fraction: nil)) == "running")
        #expect(ProcessingCard.value(.waiting) == "waiting")
        #expect(ProcessingCard.value(.skipped("Identify speakers is off")) == "skipped")
        #expect(ProcessingCard.indicator(.active(fraction: nil)) == .running)
        #expect(ProcessingCard.spokenState(.active(fraction: 0.2)) == "in progress")
        #expect(ProcessingCard.titleIsStrong(.done))
        #expect(ProcessingCard.titleIsStrong(.active(fraction: nil)))
        #expect(!ProcessingCard.titleIsStrong(.waiting))
        #expect(!ProcessingCard.titleIsStrong(.skipped("off")))
    }

    @Test func theNewLayoutShowsTheWaitingReasonInPlaceOfTheSteps() {
        #expect(!ProcessingCard.showsSteps(.waiting(.modelsNotReady), newLayout: true))
        #expect(!ProcessingCard.showsSteps(.waiting(.pausedForRecording), newLayout: true))
        #expect(!ProcessingCard.showsSteps(.waiting(.pausedByBackgroundExpiry), newLayout: true))
        #expect(ProcessingCard.showsSteps(.waiting(.waitingForTurn), newLayout: true))
        #expect(ProcessingCard.showsSteps(.running, newLayout: true))
        #expect(ProcessingCard.showsSteps(.failed("Couldn't finish processing"), newLayout: true))
    }

    @Test func theOldLayoutAlwaysListsTheSteps() {
        #expect(ProcessingCard.showsSteps(.waiting(.modelsNotReady), newLayout: false))
        #expect(ProcessingCard.showsSteps(.running, newLayout: false))
    }

    @Test func theIPhoneLeavesOrShowsTheTranscript() {
        let running = ProcessingCard.buttons(platform: .iPhone, newLayout: true, waitingForSetup: false, setupFailed: false)
        #expect(running == .init(retry: false, leave: "Continue in background", collapse: "Show transcript now"))
        let waiting = ProcessingCard.buttons(platform: .iPhone, newLayout: true, waitingForSetup: true, setupFailed: false)
        #expect(waiting.leave == "Back to Recordings")
        let old = ProcessingCard.buttons(platform: .iPhone, newLayout: false, waitingForSetup: false, setupFailed: false)
        #expect(old == running)
    }

    @Test func theMacsNewLayoutOnlyHides() {
        let new = ProcessingCard.buttons(platform: .mac, newLayout: true, waitingForSetup: false, setupFailed: false)
        #expect(new == .init(retry: false, leave: nil, collapse: "Hide"))
        let waiting = ProcessingCard.buttons(platform: .mac, newLayout: true, waitingForSetup: true, setupFailed: false)
        #expect(waiting.leave == nil)
    }

    @Test func theMacsOldLayoutKeepsBothButtons() {
        let old = ProcessingCard.buttons(platform: .mac, newLayout: false, waitingForSetup: false, setupFailed: false)
        #expect(old == .init(retry: false, leave: "Continue in background", collapse: "Show transcript now"))
    }

    @Test func aFailedSetupOffersTryAgainInPlaceOfLeaving() {
        let phone = ProcessingCard.buttons(platform: .iPhone, newLayout: true, waitingForSetup: true, setupFailed: true)
        #expect(phone == .init(retry: true, leave: nil, collapse: "Show transcript now"))
        let mac = ProcessingCard.buttons(platform: .mac, newLayout: true, waitingForSetup: true, setupFailed: true)
        #expect(mac == .init(retry: true, leave: nil, collapse: "Hide"))
    }
}
