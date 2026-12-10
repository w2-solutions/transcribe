import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Every summary and chat string, verbatim (`summaries-ui.md` "Wording"), and the Copy summary text.
@Suite struct SummaryCopyTests {
    static let phone = SummaryCopy(platform: .iPhone)
    static let pad = SummaryCopy(platform: .iPad)
    static let mac = SummaryCopy(platform: .mac)

    static func by(_ channel: String = "mac") -> RecordingSummary.Provenance {
        RecordingSummary.Provenance(device: UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!, channel: channel,
                                    provider: "apple", model: "apple.core3", inputs: "h", promptVersion: 1,
                                    madeAt: Date(timeIntervalSince1970: 1_795_000_000), how: .auto)
    }

    @Test func sectionStrings() {
        #expect(SummaryCopy.sectionTitle == "Summary")
        #expect(SummaryCopy.updating == "Updating…")
        #expect(SummaryCopy.willUpdate == "Will update")
        #expect(SummaryCopy.keyPoints == "Key points")
        #expect(SummaryCopy.decisions == "Decisions")
        #expect(SummaryCopy.actionItems == "Action items")
        #expect(SummaryCopy.owner("Karan") == " — Karan")
        #expect(SummaryCopy.partialNote == "Part of this conversation couldn't be summarised.")
        #expect(SummaryCopy.checkDetails == " Check important details in the transcript.")
        #expect(SummaryCopy.collapsed == "Collapsed" && SummaryCopy.expanded == "Expanded")
        #expect(SummaryCopy.rowOverview("Liam went through the list.") == "Summary: Liam went through the list.")
        #expect(SummaryCopy.tooShort == "Too short to summarise.")
        #expect(SummaryCopy.newer == "Update Transcribe to read this summary.")
        #expect(SummaryCopy.unreadable == "This summary can't be read.")
        #expect(SummaryCopy.off == "Automatic summaries are off.")
        #expect(SummaryCopy.summarise == "Summarise")
        #expect(Self.phone.tryAgain == "Try again" && Self.pad.tryAgain == "Try again" && Self.mac.tryAgain == "Try Again")
    }

    @Test func summarisingProgress() {
        #expect(SummaryCopy.summarising(.preparing) == "Summarising…")
        #expect(SummaryCopy.summarising(.reading(part: 2, of: 5)) == "Summarising… part 2 of 5")
        #expect(SummaryCopy.summarising(.reading(part: 1, of: 1)) == "Summarising…")
        #expect(SummaryCopy.summarising(.combining) == "Summarising…")
        #expect(SummaryCopy.summarising(.finishing) == "Summarising…")
    }

    @Test func holds() {
        for c in [Self.phone, Self.mac] {
            #expect(c.hold(.busy) == "The summary will be made in a moment.")
            #expect(c.hold(.inLine) == "The summary will be made in a moment.")
            #expect(c.hold(.lowPower) == "The summary waits while Low Power Mode is on.")
            #expect(c.hold(.namesChanging) == "The summary will update in a moment.")
            #expect(c.hold(.inFrontOnly) == "The summary is made while Transcribe is open.")
        }
        #expect(Self.phone.hold(.hot) == "The summary waits until your iPhone cools down.")
        #expect(Self.mac.hold(.hot) == "The summary waits until your Mac cools down.")
    }

    @Test func localReasons() {
        #expect(Self.phone.notHere(.appleIntelligenceOff)
                == "Turn on Apple Intelligence in Settings to make summaries on this iPhone.")
        #expect(Self.pad.notHere(.appleIntelligenceOff)
                == "Turn on Apple Intelligence in Settings to make summaries on this iPad.")
        #expect(Self.mac.notHere(.appleIntelligenceOff)
                == "Turn on Apple Intelligence in System Settings to make summaries on this Mac.")
        #expect(Self.phone.notHere(.modelNotReady)
                == "Apple Intelligence is still getting ready on this iPhone. Summaries start when it's done.")
        #expect(Self.mac.notHere(.modelNotReady)
                == "Apple Intelligence is still getting ready on this Mac. Summaries start when it's done.")
        // Fallbacks (`resolve` never sends these to the section).
        #expect(Self.phone.notHere(.deviceNotEligible) == "This iPhone can't make summaries.")
        #expect(Self.mac.notHere(.notSetUp) == "This model isn't set up yet.")
        #expect(Self.mac.notHere(.unsupportedLanguage) == "Summaries aren't available in this recording's language.")
    }

    @Test func declinedAndFailed() {
        #expect(SummaryCopy.declined(.refused) == "The model wouldn't summarise this conversation.")
        #expect(SummaryCopy.declined(.guardrail) == "The model wouldn't summarise this conversation.")
        #expect(SummaryCopy.declined(nil) == "The model wouldn't summarise this conversation.")
        #expect(SummaryCopy.declined(.language) == "Summaries aren't available in this recording's language.")
        #expect(SummaryCopy.failed(.model) == "Couldn't make a summary.")
        #expect(SummaryCopy.failed(.unknown) == "Couldn't make a summary.")
    }

    @Test func menusAndToast() {
        #expect(Self.phone.summariseAgain == "Summarise again" && Self.mac.summariseAgain == "Summarise Again")
        #expect(Self.phone.chatAboutThisRecording == "Chat about this recording")
        #expect(Self.mac.chatAboutThisRecording == "Chat About This Recording")
        #expect(Self.phone.copySummary == "Copy summary" && Self.mac.copySummary == "Copy Summary")
        #expect(SummaryCopy.summaryCopied == "Summary copied")
        #expect(SummaryCopy.chatToolbar == "Chat")
        #expect(SummaryCopy.chatToolbarHelp == "Chat about this recording (⌘J)")
        #expect(SummaryCopy.showChat == "Show Chat" && SummaryCopy.hideChat == "Hide Chat")
    }

    @Test func chatStrings() {
        #expect(SummaryCopy.chatTitle == "Chat")
        #expect(SummaryCopy.chatPrompt == "Ask about this conversation")
        #expect(SummaryCopy.send == "Send" && SummaryCopy.stop == "Stop" && SummaryCopy.done == "Done")
        #expect(Self.phone.newChat == "New chat" && Self.mac.newChat == "New Chat")
        #expect(Self.phone.chatNote == "Answers are made on this iPhone from this transcript. Chats aren't saved.")
        #expect(Self.mac.chatNote == "Answers are made on this Mac from this transcript. Chats aren't saved.")
        #expect(SummaryCopy.suggestions == ["What was decided?", "Who agreed to do what?"])
        #expect(Self.phone.chatUnavailable(.deviceNotEligible) == "Chat isn't available on this iPhone: it needs Apple Intelligence.")
        #expect(Self.pad.chatUnavailable(.deviceNotEligible) == "Chat isn't available on this iPad: it needs Apple Intelligence.")
        #expect(Self.phone.chatUnavailable(.appleIntelligenceOff) == "Turn on Apple Intelligence to chat about this transcript.")
        #expect(Self.phone.chatUnavailable(.modelNotReady) == "Apple Intelligence is still getting ready.")
        #expect(Self.mac.chatUnavailable(.notSetUp) == "This model isn't set up yet.")
        #expect(SummaryCopy.openSettings == "Open Settings")
        #expect(Self.phone.chatUnavailable(.unsupportedLanguage) == "Chat isn't available in this recording's language.")
        #expect(SummaryCopy.noText == "There's nothing to chat about in this recording.")
        #expect(SummaryCopy.answering == "Answering")
        #expect(SummaryCopy.stopped == "Stopped")
        #expect(SummaryCopy.couldNotAnswer == "Couldn't answer that.")
        #expect(SummaryCopy.cutShort == "The answer was cut short.")
        #expect(SummaryCopy.play == "Play" && SummaryCopy.pause == "Pause")
    }

    /// The three reasons the detection milestone adds each have their own words: "Not on this Mac" no longer stands
    /// for both a cloud model and an address that is not on this Mac.
    @Test func localModelReasonsHaveTheirOwnWords() {
        #expect(Self.mac.notHere(.notLoaded) == "The model isn't loaded in LM Studio. Summaries start when it is.")
        #expect(Self.mac.notHere(.notOnThisMac)
                == "This is a cloud model that doesn't run on this Mac, so Transcribe doesn't use it.")
        #expect(Self.mac.notHere(.addressRefused)
                == "The model server's address isn't on this Mac, so Transcribe doesn't use it.")
        #expect(Self.mac.chatUnavailable(.notLoaded) == "The model isn't loaded in LM Studio.")
        #expect(Self.mac.chatUnavailable(.notOnThisMac) == Self.mac.notHere(.notOnThisMac))
        #expect(Self.mac.chatUnavailable(.addressRefused) == Self.mac.notHere(.addressRefused))
        #expect(SummaryCopy.localStatus(.unavailable(.notLoaded)) == "Not loaded in LM Studio")
        #expect(SummaryCopy.localStatus(.unavailable(.notOnThisMac)) == "Cloud model: not on this Mac")
        #expect(SummaryCopy.localStatus(.unavailable(.addressRefused)) == "Not an address on this Mac")
        #expect(Self.mac.modelValue(.unavailable(.notOnThisMac)) != Self.mac.modelValue(.unavailable(.addressRefused)))
        for reason in [LanguageUnavailableReason.notLoaded, .notOnThisMac, .addressRefused] {
            #expect(Self.mac.notHere(reason) != Self.mac.notHere(.notSetUp), "\(reason)")
            #expect(Self.mac.chatUnavailable(reason) != Self.mac.chatUnavailable(.notSetUp), "\(reason)")
        }
    }

    @Test func settingsStrings() {
        #expect(SummaryCopy.settingsTitle == "Summaries")
        #expect(SummaryCopy.autoSwitch == "Summarise recordings automatically")
        #expect(SummaryCopy.modelRow == "Model")
        #expect(Self.phone.modelValue(.available) == "Apple Intelligence")
        #expect(Self.phone.modelValue(.unavailable(.appleIntelligenceOff)) == "Turn on Apple Intelligence")
        #expect(Self.phone.modelValue(.unavailable(.modelNotReady)) == "Getting ready")
        #expect(Self.phone.modelValue(.unavailable(.deviceNotEligible)) == "Not available on this iPhone")
        #expect(Self.mac.modelValue(.unavailable(.deviceNotEligible)) == "Not available on this Mac")
        #expect(Self.mac.modelValue(.unavailable(.notSetUp)) == "Not set up")
        #expect(SummaryCopy.providerOption(.apple) == "Apple (on this Mac)")
        #expect(SummaryCopy.providerOption(.localServer) == "Local model server")
        #expect(SummaryCopy.providerOption(.remoteAPI) == "Hosted model (API key)")
        #expect(SummaryCopy.localServerField == "Server address")
        #expect(SummaryCopy.modelNameField == "Model name")
        #expect(SummaryCopy.apiKeyField == "API key")
        #expect(SummaryCopy.apiKeyNote == "Kept until Transcribe quits.")
        #expect(SummaryCopy.stubStatus == "Not set up. Connecting to other models isn't available in this version.")
        #expect(Self.phone.footnote
                == "Summaries and titles are made on this iPhone by Apple's on-device model; nothing is sent anywhere to make them. With Sync with iCloud on, they sync to your other devices, and a device that can't make them gets them from one that can. Turning this off keeps the summaries you have; a recording can still be summarised from its transcript.")
        #expect(Self.mac.footnote.hasPrefix("Summaries and titles are made on this Mac by Apple's on-device model;"))
        #expect(Self.phone.ineligibleFootnote
                == "This iPhone can't run Apple's on-device model. With Sync with iCloud on, summaries made on your Mac or another iPhone sync here.")
    }

    /// No summary or chat string says "end-to-end", on any platform.
    @Test func noStringSaysEndToEnd() {
        for c in [Self.phone, Self.pad, Self.mac] {
            var texts = [c.tryAgain, c.summariseAgain, c.chatAboutThisRecording, c.copySummary, c.newChat, c.chatNote,
                         c.footnote, c.ineligibleFootnote]
            texts += SummaryHold.allCases.map(c.hold)
            texts += LanguageUnavailableReason.allCases.map(c.notHere)
            texts += LanguageUnavailableReason.allCases.map(c.chatUnavailable)
            for text in texts { #expect(!text.contains("end-to-end"), "\(text)") }
        }
    }

    /// The text Copy summary puts on the clipboard.
    @Test func plainTextCopyFormat() {
        let s = RecordingSummary.ready(
            title: "Testing the transcription app", overview: "Karan and Liam tested the app.",
            keyPoints: ["Speakers separate well", "Names stick"], decisions: ["Ship on Friday"],
            actionItems: [.init(text: "Send the drawings", owner: "Liam"), .init(text: "Book the room")],
            partial: true, method: .structured, by: Self.by())
        #expect(SummaryCopy.plainText(s, title: "Testing the transcription app") == """
        Testing the transcription app

        Karan and Liam tested the app.

        Key points
        - Speakers separate well
        - Names stick

        Decisions
        - Ship on Friday

        Action items
        - Send the drawings — Liam
        - Book the room

        Part of this conversation couldn't be summarised.
        """)
        // Empty lists, no title and a complete summary: the overview alone.
        let plain = RecordingSummary.ready(title: nil, overview: "  Only an overview. ", method: .plainText, by: Self.by())
        #expect(SummaryCopy.plainText(plain, title: nil) == "Only an overview.")
        #expect(SummaryCopy.plainText(plain, title: " \n ") == "Only an overview.")
        // A declined summary has no text.
        #expect(SummaryCopy.plainText(.declined(.refused, method: .structured, by: Self.by()), title: "A title") == nil)
    }

    /// The title at the top is the one the recording shows: a typed title wins over the summary's automatic one, and
    /// it is put on one line.
    @Test func plainTextUsesTheShownTitle() {
        let s = RecordingSummary.ready(title: "Testing the transcription app", overview: "Karan and Liam tested the app.",
                                       method: .structured, by: Self.by())
        #expect(SummaryCopy.plainText(s, title: "Supplier call with Karan")
            == "Supplier call with Karan\n\nKaran and Liam tested the app.")
        #expect(SummaryCopy.plainText(s, title: "Supplier call\n  with Karan ")
            == "Supplier call with Karan\n\nKaran and Liam tested the app.")
        #expect(SummaryCopy.plainText(s, title: nil) == "Karan and Liam tested the app.",
                "with no title shown, none is copied")
    }
}
