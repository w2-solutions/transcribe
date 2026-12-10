import Foundation
import Testing
@testable import TranscribeLocalModel

/// A reasoning model's thinking never shows in a summary or a chat answer, not even for one snapshot.
@Suite("Think filter")
struct ThinkFilterTests {
    @Test func aClosedBlockIsRemoved() {
        #expect(ThinkFilter.visible("<think>\nThe user wants a summary.\n</think>\n\nThe answer.") == "The answer.")
        #expect(ThinkFilter.visible("Before. <think>hidden</think> After.") == "Before.  After.")
        #expect(ThinkFilter.visible("<think>a</think>One<think>b</think> two") == "One two")
        #expect(ThinkFilter.visible("<think></think>Answer") == "Answer")
    }

    @Test func anOpenBlockHidesTheRest() {
        #expect(ThinkFilter.visible("<think>still going") == "")
        #expect(ThinkFilter.visible("Start. <think>still going, Canberra maybe") == "Start.")
        #expect(ThinkFilter.visible("<think>a</think>Shown <think>more") == "Shown")
        #expect(ThinkFilter.isOnlyThinking("<think>only thinking"))
        #expect(ThinkFilter.isOnlyThinking(""))
        #expect(!ThinkFilter.isOnlyThinking("<think>x</think>y"))
    }

    /// Some templates put the opening tag in the prompt, so the answer starts inside the thinking.
    @Test func aCloseTagWithNoOpeningHidesWhatIsBeforeIt() {
        #expect(ThinkFilter.visible("thinking without an opening tag</think>\nThe answer.") == "The answer.")
        #expect(ThinkFilter.visible("thinking</think>Answer <think>more</think> end") == "Answer  end")
    }

    @Test func aPartialTagAtTheEndIsHeldBack() {
        for tail in ["<", "<t", "<thi", "<think", "</", "</thin", "</think"] {
            #expect(ThinkFilter.visible("Answer " + tail) == "Answer", "\(tail)")
        }
        // Only a prefix of a tag is held, and only at the very end.
        #expect(ThinkFilter.visible("if a < b then") == "if a < b then")
        #expect(ThinkFilter.visible("a < b") == "a < b")
        #expect(ThinkFilter.visible("x <b") == "x <b")
        #expect(ThinkFilter.visible("<tag> text") == "<tag> text")
    }

    @Test func textWithNoTagsIsUnchangedApartFromTrimming() {
        #expect(ThinkFilter.visible("Plain answer.\n\nSecond paragraph.") == "Plain answer.\n\nSecond paragraph.")
        #expect(ThinkFilter.visible("  \n Padded. \n") == "Padded.")
        #expect(ThinkFilter.visible("") == "")
    }

    /// Fed a character at a time, as a stream arrives: no snapshot ever holds thinking text or a piece of a tag,
    /// and the last equals the whole answer filtered.
    @Test func aStreamFedOneCharacterAtATimeNeverShowsThinking() {
        let secret = "SECRETREASONING"
        let raw = "<think>\nLet me think. \(secret) about <b> and a < c.\nMore \(secret).\n</think>\n\n"
            + "The meeting chose the Harbourside Hall. If a < b, the budget holds.\n"
            + "<think>second \(secret) block</think>Then they set the date."
        var text = ""
        var snapshots: [String] = []
        for character in raw {
            text.append(character)
            let shown = ThinkFilter.visible(text)
            snapshots.append(shown)
            #expect(!shown.contains(secret), "\(shown)")
            #expect(!shown.contains("<think") && !shown.contains("</think") && !shown.contains("</thi"), "\(shown)")
            // Never a snapshot ending in the start of a tag (`a <` in the answer is real text and may show).
            for prefix in ["<t", "<th", "<thi", "<thin", "<think", "</", "</t", "</th", "</thi", "</thin", "</think"] {
                #expect(!shown.hasSuffix(prefix), "\(shown)")
            }
        }
        #expect(snapshots.last == ThinkFilter.visible(raw))
        #expect(ThinkFilter.visible(raw)
                == "The meeting chose the Harbourside Hall. If a < b, the budget holds.\nThen they set the date.")
        // The snapshots only ever grow, as a streamed answer must.
        for (earlier, later) in zip(snapshots, snapshots.dropFirst()) {
            #expect(later.hasPrefix(earlier) || earlier.isEmpty, "\(earlier) → \(later)")
        }
    }

    /// A model known to start inside its thinking shows nothing until the thinking closes.
    @Test func startingInThinkingHidesEverythingUntilTheClose() {
        #expect(ThinkFilter.visible("The user asks about the venue", startsInThinking: true) == "")
        #expect(ThinkFilter.visible("reasoning SECRET</think>\n\nThe answer.", startsInThinking: true) == "The answer.")
        #expect(ThinkFilter.visible("reasoning</think>Answer <think>more</think> end", startsInThinking: true)
                == "Answer  end")
        // Without the trait, the same open text shows.
        #expect(ThinkFilter.visible("The user asks about the venue") == "The user asks about the venue")
    }

    /// A finished answer may end in `<`: only a stream in progress holds a tag's start back.
    @Test func aCompleteAnswerKeepsATrailingAngleBracket() {
        #expect(ThinkFilter.visible("Use a <", complete: true) == "Use a <")
        #expect(ThinkFilter.visible("Use a <th", complete: true) == "Use a <th")
        #expect(ThinkFilter.visible("Use a <") == "Use a")
        #expect(ThinkFilter.visible("Use a <th") == "Use a")
        // A whole open tag still hides what follows, complete or not.
        #expect(ThinkFilter.visible("Answer <think>more", complete: true) == "Answer")
    }
}
