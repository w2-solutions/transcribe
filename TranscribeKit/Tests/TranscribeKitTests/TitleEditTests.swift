import Testing
@testable import TranscribeKit

/// Ending an edit of the transcript's title (`TitleEdit.outcome`, `summaries-ui.md` "Decisions: titles and rows").
@Suite struct TitleEditTests {
    /// The field of an untitled recording starts empty (the automatic title is the placeholder): leaving it empty, or
    /// with spaces only, saves nothing, so the automatic title keeps showing.
    @Test func emptyFieldUnchangedOnUntitled() {
        #expect(TitleEdit.outcome(original: nil, typed: "") == .unchanged)
        #expect(TitleEdit.outcome(original: nil, typed: "   \n") == .unchanged)
        #expect(TitleEdit.outcome(original: nil, typed: "").newTitle == nil)
    }

    /// Typing exactly the automatic title makes it the user's own title (it then survives a remade summary).
    @Test func typingTheAutoTitleOnAnUntitledRecordingSetsIt() {
        #expect(TitleEdit.outcome(original: nil, typed: "Testing the transcription app")
                == .set("Testing the transcription app"))
        #expect(TitleEdit.outcome(original: nil, typed: "Testing the transcription app").newTitle
                == "Testing the transcription app")
    }

    /// Emptying a typed title clears it, so the automatic title (or the date) shows again.
    @Test func emptyClears() {
        #expect(TitleEdit.outcome(original: "Planning the week", typed: "") == .clear)
        #expect(TitleEdit.outcome(original: "Planning the week", typed: "  ") == .clear)
        #expect(TitleEdit.outcome(original: "Planning the week", typed: "").newTitle == nil)
    }

    /// Spaces around the text are dropped, and the same title after trimming changes nothing.
    @Test func trimmed() {
        #expect(TitleEdit.outcome(original: nil, typed: "  Standup \n") == .set("Standup"))
        #expect(TitleEdit.outcome(original: "Standup", typed: " Standup ") == .unchanged)
        #expect(TitleEdit.outcome(original: "Standup", typed: "Standup two") == .set("Standup two"))
    }
}
