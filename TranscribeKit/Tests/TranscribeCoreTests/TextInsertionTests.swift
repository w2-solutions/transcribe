import Foundation
import Testing
import TranscribeCore

/// The Mac chat field's ⇧Return (M16 review): the new line goes where the caret is, in place of a selection, never
/// at the end of the draft unless the caret is there.
@Suite struct TextInsertionTests {
    let question = "What was decided and who agreed?"

    @Test func aNewLineGoesAtTheCaret() {
        let caret = question.range(of: " and")!.lowerBound
        let result = TextInsertion.insert("\n", into: question, replacing: caret..<caret)
        #expect(result.text == "What was decided\n and who agreed?")
        #expect(result.text[..<result.caret] == "What was decided\n")
    }

    @Test func aSelectionIsReplaced() {
        let selected = question.range(of: " and ")!
        let result = TextInsertion.insert("\n", into: question, replacing: selected)
        #expect(result.text == "What was decided\nwho agreed?")
        #expect(result.text[result.caret...] == "who agreed?")
    }

    @Test func atTheStartAndTheEnd() {
        let start = TextInsertion.insert("\n", into: question, replacing: question.startIndex..<question.startIndex)
        #expect(start.text == "\n" + question)
        #expect(start.text[..<start.caret] == "\n")
        let end = TextInsertion.insert("\n", into: question, replacing: question.endIndex..<question.endIndex)
        #expect(end.text == question + "\n")
        #expect(end.caret == end.text.endIndex)
    }

    /// No selection known, or one from a longer text: the end, as typing at the end would.
    @Test func noUsableSelectionAddsAtTheEnd() {
        #expect(TextInsertion.insert("\n", into: "Who spoke?", replacing: nil).text == "Who spoke?\n")
        let longer = "Who spoke first, and when?"
        let stale = longer.range(of: "when")!
        let result = TextInsertion.insert("\n", into: "Who spoke?", replacing: stale)
        #expect(result.text == "Who spoke?\n")
        #expect(result.caret == result.text.endIndex)
    }

    @Test func nonASCIITextKeepsItsCharacters() {
        let text = "Café 👋🏽 plan"
        let caret = text.range(of: " plan")!.lowerBound
        let result = TextInsertion.insert("\n", into: text, replacing: caret..<caret)
        #expect(result.text == "Café 👋🏽\n plan")
        #expect(result.text[result.caret...] == " plan")
    }
}
