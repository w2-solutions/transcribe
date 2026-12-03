import Testing
import TranscribeCore
@testable import TranscribeKit

/// Which one-word fixes in a corrected dictation are learned as misheard forms. The first group is ported from
/// OpenWhispr's `correctionLearner` tests; the rest are Transcribe's own rules: only one word for one word, and never a
/// date, number, case or punctuation edit.
@Suite struct DictationFixesTests {
    static func fixes(_ dictated: String, _ corrected: String, words: [VocabularyTerm] = []) -> [DictationFix] {
        DictationFixes.fixes(dictated: dictated, corrected: corrected, wordList: words)
    }

    static func newWord(_ heard: String, _ meant: String) -> DictationFix {
        DictationFix(heard: heard, meant: meant, isExistingWord: false)
    }

    /// True when the edit distance alone would let the pair through, so another rule must be what stops it.
    static func closeEnough(_ heard: String, _ meant: String) -> Bool {
        DictationFixes.normalisedDistance(heard, meant) <= DictationFixes.maximumDistance
    }

    // MARK: Ported from OpenWhispr

    @Test func emptyTextsLearnNothing() {
        #expect(Self.fixes("", "hello").isEmpty)
        #expect(Self.fixes("hello", "").isEmpty)
        #expect(Self.fixes("…", "Sinead").isEmpty)
    }

    @Test func identicalTextsLearnNothing() {
        #expect(Self.fixes("hello world", "hello world").isEmpty)
    }

    @Test func aPhoneticMishearingIsLearned() {
        #expect(Self.fixes("Hey Shunade how are you", "Hey Sinead how are you") == [Self.newWord("Shunade", "Sinead")])
    }

    @Test func aFixToAWordInTheListIsReportedAsExistingIgnoringCase() {
        let existing = [DictationFix(heard: "Shunade", meant: "Sinead", isExistingWord: true)]
        let dictated = "Hey Shunade how are you", corrected = "Hey Sinead how are you"
        #expect(Self.fixes(dictated, corrected, words: [VocabularyTerm(text: "Sinead")]) == existing)
        #expect(Self.fixes(dictated, corrected, words: [VocabularyTerm(text: "sinead")]) == existing)
    }

    @Test func aFixIsNewWhenTheListHoldsOnlyOtherWords() {
        let fixes = Self.fixes("We store vectors in Quadrant now", "We store vectors in Qdrant now",
                               words: [VocabularyTerm(text: "Parakeet", aliases: ["Paraket"])])
        #expect(fixes == [Self.newWord("Quadrant", "Qdrant")])
    }

    @Test func aWholesaleRewriteLearnsNothing() {
        #expect(Self.fixes("the cat sat on the mat", "a dog stood under a rug").isEmpty)
    }

    @Test func twoLetterCorrectionsAreNotLearned() {
        #expect(Self.fixes("I went to see XX today", "I went to see Al today").isEmpty)
        // "Ed" alone would pass every other rule.
        #expect(Self.closeEnough("Ted", "Ed"))
        #expect(Self.fixes("Tell Ted the news", "Tell Ed the news").isEmpty)
    }

    @Test func unrelatedWordsAreTooFarApartToBeAMishearing() {
        #expect(!Self.closeEnough("cat", "elephant"))
        #expect(Self.fixes("I saw a cat yesterday", "I saw a elephant yesterday").isEmpty)
    }

    @Test func swappingOneEverydayWordForAnotherIsAContentEdit() {
        #expect(Self.closeEnough("why", "what"))
        #expect(Self.closeEnough("why", "where"))
        #expect(Self.fixes("This is why I'm speaking", "This is what I'm speaking").isEmpty)
        #expect(Self.fixes("This is why I'm speaking", "This is where I'm speaking").isEmpty)
    }

    @Test func theSameFixTwiceIsLearnedOnce() {
        #expect(Self.fixes("Shunade said hi to Shunade", "Sinead said hi to Sinead") == [Self.newWord("Shunade", "Sinead")])
    }

    // MARK: Transcribe's rules

    @Test func aMisspelledNameIsLearned() {
        #expect(Self.fixes("Can you ask Karen about it", "Can you ask Karan about it") == [Self.newWord("Karen", "Karan")])
    }

    @Test func twoSeparateFixesInOneSentenceAreBothLearnedInTextOrder() {
        #expect(Self.fixes("Hey Shunade, ask Karen to call", "Hey Sinead, ask Karan to call")
                == [Self.newWord("Shunade", "Sinead"), Self.newWord("Karen", "Karan")])
    }

    @Test func aWordFixedIntoALongerWordIsLearned() {
        #expect(Self.fixes("the old code", "the old Xcode") == [Self.newWord("code", "Xcode")])
    }

    @Test func aRewriteLearnsNothingEvenWhenOneOfItsWordsLooksLikeAFix() {
        let dictated = "Karen sent us old files and notes"
        #expect(Self.fixes(dictated, "Karan sent us old files and notes") == [Self.newWord("Karen", "Karan")])
        #expect(Self.fixes(dictated, "Karan sent me new files or texts").isEmpty)
    }

    @Test func onlyOneWordReplacedByOneWordIsAFix() {
        // "flight" to "TestFlight" alone would pass every other rule.
        #expect(Self.closeEnough("flight", "TestFlight"))
        #expect(Self.fixes("I uploaded it to test flight yesterday", "I uploaded it to TestFlight yesterday").isEmpty)
        #expect(Self.fixes("Open Xcode now", "Open X code now").isEmpty)
    }

    @Test(arguments: [
        ("Tuesday", "Wednesday"), ("Thursday", "Tuesday"), ("March", "May"), ("Jan", "Jun"), ("Thurs", "Tues"),
        ("fifteen", "sixteen"), ("seven", "eleven"), ("thirty", "forty"), ("million", "billion"), ("ninth", "tenth"),
    ])
    func dateAndNumberWordEditsAreNotLearned(heard: String, meant: String) {
        #expect(Self.closeEnough(heard, meant))
        #expect(Self.fixes("See you on \(heard) at noon", "See you on \(meant) at noon").isEmpty)
    }

    @Test(arguments: [("2025", "2026"), ("2pm", "3pm"), ("first", "1st")])
    func correctionsWithDigitsAreNotLearned(heard: String, meant: String) {
        #expect(Self.closeEnough(heard, meant))
        #expect(Self.fixes("It was the \(heard) one", "It was the \(meant) one").isEmpty)
    }

    /// A common word as a misheard form would be checked against the word at every hearing, and a word that sounds the
    /// same ("Monday", "Mundy") can win that check: the audio cannot tell them apart.
    @Test(arguments: [("Monday", "Mundy"), ("where", "Ware"), ("seven", "Sevan")])
    func aCommonWordIsNeverLearnedAsAMisheardForm(heard: String, meant: String) {
        #expect(Self.closeEnough(heard, meant))
        #expect(Self.fixes("I spoke to her \(heard) about it", "I spoke to her \(meant) about it").isEmpty)
    }

    @Test func caseAndPunctuationChangesAreNotLearned() {
        #expect(Self.fixes("send it to karan", "send it to Karan").isEmpty)
        #expect(Self.fixes("Karan, send it.", "Karan send it!").isEmpty)
        // "it's" alone would pass every other rule: only the apostrophe changed.
        #expect(Self.closeEnough("its", "it's"))
        #expect(Self.fixes("Tell him its ready", "Tell him it's ready").isEmpty)
    }

    @Test func aHeardWordThatIsInTheListIsNotAMishearing() {
        let dictated = "Can you ask Karen about it", corrected = "Can you ask Karan about it"
        #expect(Self.fixes(dictated, corrected, words: [VocabularyTerm(text: "Karen")]).isEmpty)
        #expect(Self.fixes(dictated, corrected, words: [VocabularyTerm(text: "karen")]).isEmpty)
    }

    @Test func aMisheardFormAlreadyLearnedIsNotLearnedAgain() {
        let dictated = "Can you ask Karen about it", corrected = "Can you ask Karan about it"
        #expect(Self.fixes(dictated, corrected, words: [VocabularyTerm(text: "Karan", aliases: ["karen"])]).isEmpty)
        // A misheard form of another word does not stop it.
        #expect(Self.fixes(dictated, corrected, words: [VocabularyTerm(text: "Niamh", aliases: ["Karen"])])
                == [Self.newWord("Karen", "Karan")])
    }

    @Test func wordsLoseEdgePunctuationAndKeepInnerPunctuation() {
        #expect(DictationFixes.words("\"Hello,\" said O'Brien — (really) to my_var at 2pm!")
                == ["Hello", "said", "O'Brien", "really", "to", "my_var", "at", "2pm"])
    }
}
