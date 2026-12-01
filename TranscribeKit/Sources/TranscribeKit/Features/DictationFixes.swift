// The rules below are adapted from OpenWhispr's correction learner (`extractCorrections` in
// src/utils/correctionLearner.js, https://github.com/OpenWhispr/openwhispr), which is under the MIT licence:
//
// MIT License
//
// Copyright (c) 2024 OpenWhispr Team
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

import TranscribeCore

/// One fix in a corrected dictation worth learning (Mac): the user replaced the dictated word `heard` with `meant`.
public struct DictationFix: Sendable, Hashable {
    /// The word as dictated, without its edge punctuation ("Shunade").
    public var heard: String
    /// The word the user wrote in its place ("Sinead").
    public var meant: String
    /// `meant` is already a word in the word list (ignoring case), so `heard` becomes another misheard form of it.
    /// False when `meant` is a new word.
    public var isExistingWord: Bool

    public init(heard: String, meant: String, isExistingWord: Bool) {
        self.heard = heard; self.meant = meant; self.isExistingWord = isExistingWord
    }
}

/// The one-word fixes in a corrected dictation that are worth learning as misheard forms (Mac). Pure: the correction
/// panel passes the dictation, the user's corrected text and the current word list.
///
/// The words of both texts are aligned, ignoring case (longest common subsequence). A fix is one dictated word replaced
/// by exactly one word between the same kept words; a replacement of several words on either side ("test flight" →
/// "TestFlight") is not. When more than half of the dictated words changed, the text was rewritten and nothing is
/// learned. A replacement is skipped when:
/// - only its case or punctuation changed ("its" → "it's");
/// - `meant` is shorter than 3 characters, or has a digit in it ("2pm" → "3pm");
/// - `meant` is an everyday, weekday, month or number word ("why" → "what", "Tuesday" → "Wednesday"): a content edit;
/// - `heard` is such a word ("Monday" → "Mundy"): as a misheard form it would be checked at every hearing, and the
///   audio cannot tell two words that sound the same apart;
/// - `heard` is itself a word in the list, or already a misheard form of `meant`;
/// - the two words are too far apart to be a mishearing ("cat" → "elephant").
///
/// Each fix is returned once, in text order.
public enum DictationFixes {
    /// A corrected word shorter than this is an edit, not vocabulary ("XX" → "Al").
    static let minimumLength = 3
    /// The largest edit distance, as a share of the longer word, that can still be a mishearing: "Shunade" → "Sinead"
    /// is 4/7 (0.57), "cat" → "elephant" 6/8 (0.75).
    static let maximumDistance = 0.65
    /// When more than this share of the dictated words changed, the text was rewritten.
    static let rewriteShare = 0.5

    /// OpenWhispr's everyday words: swapping one for another ("why" → "what") is a content edit, not vocabulary. Words
    /// under three letters are dropped anyway, so none are listed.
    static let everydayWords = """
        the and for not with you this but his from they say her she will one all would
        there their what out about who get which when make can like time just him know
        take into year your good some could them see other than then now look only come
        over think also back after use two how our work first well way even new want
        because any these give day most are was were been has had did does said went
        made got came took saw knew thought where why here very much many still too again
        off down never every own same another both each few more less last next while
        before through under between should might must being have that its yes okay
        """
    /// Weekdays, months and number words, so a changed day, date or amount is never learned: "Tuesday" → "Wednesday" is
    /// 4/9 apart and "Jan" → "Jun" 1/3, close enough to pass as mishearings.
    static let dateAndNumberWords = """
        monday tuesday wednesday thursday friday saturday sunday
        mon tue tues wed thu thur thurs fri sat sun
        january february march april may june july august september october november december
        jan feb mar apr jun jul aug sep sept oct nov dec
        one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen
        seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety
        hundred thousand million billion trillion
        first second third fourth fifth sixth seventh eighth ninth tenth
        """
    /// Words never learned, as the fixed word or as its misheard form, lower-cased.
    static let commonWords = Set([everydayWords, dateAndNumberWords].joined(separator: "\n")
        .split(whereSeparator: \.isWhitespace).map(String.init))

    /// The fixes to learn from the user's correction of a dictation, given the current word list.
    public static func fixes(dictated: String, corrected: String, wordList: [VocabularyTerm]) -> [DictationFix] {
        guard dictated != corrected else { return [] }
        let dictatedWords = words(dictated), correctedWords = words(corrected)
        guard !dictatedWords.isEmpty, !correctedWords.isEmpty else { return [] }
        let steps = align(dictatedWords, correctedWords)
        let changed = dictatedWords.count - steps.filter { $0 == .kept }.count
        guard Double(changed) <= Double(dictatedWords.count) * rewriteShare else { return [] }

        let listed = Set(wordList.map { $0.text.lowercased() })
        var seen: Set<[String]> = []
        var result: [DictationFix] = []
        for (heard, meant) in replacements(steps) {
            let heardKey = heard.lowercased(), meantKey = meant.lowercased()
            guard folded(heard) != folded(meant),
                  meant.count >= minimumLength,
                  !meant.contains(where: \.isNumber),
                  !commonWords.contains(meantKey),
                  !commonWords.contains(heardKey),
                  !listed.contains(heardKey),
                  !wordList.contains(where: { $0.text.lowercased() == meantKey
                                              && $0.aliases.contains { $0.lowercased() == heardKey } }),
                  normalisedDistance(heard, meant) <= maximumDistance,
                  seen.insert([heardKey, meantKey]).inserted else { continue }
            result.append(DictationFix(heard: heard, meant: meant, isExistingWord: listed.contains(meantKey)))
        }
        return result
    }

    /// The words of `text`, split at white space, with everything but letters, digits and "_" trimmed from both ends of
    /// each; inner punctuation stays ("O'Brien", "it's").
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).compactMap { piece in
            guard let first = piece.firstIndex(where: isWordCharacter),
                  let last = piece.lastIndex(where: isWordCharacter) else { return nil }
            return String(piece[first...last])
        }
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    /// One step of the alignment of the dictated words with the corrected ones.
    enum Step: Equatable {
        /// A dictated word the user kept (in any case).
        case kept
        /// A dictated word the user removed or replaced.
        case removed(String)
        /// A word the user wrote that was not dictated.
        case added(String)
    }

    /// The dictated words aligned with the corrected ones by their longest common subsequence, ignoring case, in text
    /// order.
    static func align(_ dictated: [String], _ corrected: [String]) -> [Step] {
        let a = dictated.map { $0.lowercased() }, b = corrected.map { $0.lowercased() }
        var common = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in a.indices {
            for j in b.indices {
                common[i + 1][j + 1] = a[i] == b[j] ? common[i][j] + 1 : max(common[i][j + 1], common[i + 1][j])
            }
        }
        var steps: [Step] = []
        var i = a.count, j = b.count
        while i > 0 || j > 0 {
            if i > 0, j > 0, a[i - 1] == b[j - 1] {
                steps.append(.kept)
                i -= 1; j -= 1
            } else if j > 0, i == 0 || common[i][j - 1] >= common[i - 1][j] {
                steps.append(.added(corrected[j - 1]))
                j -= 1
            } else {
                steps.append(.removed(dictated[i - 1]))
                i -= 1
            }
        }
        return steps.reversed()
    }

    /// The one-for-one replacements in an alignment: a removed word and an added word that are the only change between
    /// two kept words (or an end of the text).
    static func replacements(_ steps: [Step]) -> [(heard: String, meant: String)] {
        var result: [(heard: String, meant: String)] = []
        var removed: [String] = [], added: [String] = []
        for step in steps + [.kept] {
            switch step {
            case .removed(let word): removed.append(word)
            case .added(let word): added.append(word)
            case .kept:
                if removed.count == 1, added.count == 1 { result.append((removed[0], added[0])) }
                removed = []; added = []
            }
        }
        return result
    }

    /// The word's letters and digits, lower-cased, so two words that differ only in case or punctuation compare equal.
    private static func folded(_ word: String) -> String {
        String(word.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// The Levenshtein distance between two words, ignoring case, as a share of the longer one.
    static func normalisedDistance(_ a: String, _ b: String) -> Double {
        let x = Array(a.lowercased()), y = Array(b.lowercased())
        var previous = Array(0...y.count)
        for (i, xc) in x.enumerated() {
            var current = [i + 1] + Array(repeating: 0, count: y.count)
            for (j, yc) in y.enumerated() {
                current[j + 1] = min(previous[j + 1] + 1, current[j] + 1, previous[j] + (xc == yc ? 0 : 1))
            }
            previous = current
        }
        return Double(previous[y.count]) / Double(max(x.count, y.count))
    }
}
