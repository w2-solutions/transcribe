import FluidAudio
import Foundation
import TranscribeCore

/// Dictation word boosting (Mac): FluidAudio's CTC keyword spotting with parakeet-ctc-110m rescoring a dictation's
/// Parakeet transcript towards the user's word list. The engine runs it (`FluidSpeechEngine`); this holds the folder
/// names, the thresholds and the pure mapping both ways.
public enum DictationBoosting {
    /// The folder inside the Mac app's resources that holds the keyword model (the packaging uses the same name).
    public static let bundledFolderName = "BundledKeywordModels"
    /// The keyword model's own folder in it: the Hugging Face repo's name.
    public static let modelFolderName = "parakeet-ctc-110m-coreml"

    /// `<bundle resources>/BundledKeywordModels/parakeet-ctc-110m-coreml` when that folder exists (the Mac app),
    /// else nil (the iPhone app, a build without it).
    public static func bundledModelsDirectory(in bundle: Bundle = .main) -> URL? {
        let directory = (bundle.resourceURL ?? bundle.bundleURL)
            .appendingPathComponent(bundledFolderName, isDirectory: true)
            .appendingPathComponent(modelFolderName, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { return nil }
        return directory
    }

    /// Cautious thresholds, because a wrong replacement costs more than a miss in dictation: the term gets no head
    /// start over the heard words (cbw 0) and a span must be at least 0.7 similar to it. On 295 synthetic clips
    /// (2026-12-01) FluidAudio's defaults fixed 90 of 163 misheard terms but changed 24 of 125 control clips; these
    /// fixed 36 and changed 2.
    static let thresholds = VocabularyBoostingSession.Thresholds(cbw: 0, minSimilarity: 0.7)

    /// FluidAudio's vocabulary for the user's terms: each term with its misheard forms as aliases.
    static func context(_ terms: [VocabularyTerm]) -> CustomVocabularyContext {
        CustomVocabularyContext(terms: terms.map { term in
            CustomVocabularyTerm(text: term.text, aliases: term.aliases.isEmpty ? nil : term.aliases)
        })
    }

    /// The rescored text as timed words: a word the rescorer kept keeps its plain word's range, and words that stand
    /// for other plain words take the span from the first one's start to the last one's end (shared evenly when
    /// there are several). A word with no plain word behind it gets an empty range where the previous word ends.
    static func words(_ text: String, aligningTo plain: [TimedWord]) -> [TimedWord] {
        let rescored = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in rescored.difference(from: plain.map(\.text)) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        // The words both sides share, in order, then an end marker: between two of them lies one changed stretch.
        let kept = zip(plain.indices.filter { !removed.contains($0) }, rescored.indices.filter { !inserted.contains($0) })
        var words: [TimedWord] = []
        var (nextPlain, nextRescored) = (0, 0)
        for (plainIndex, rescoredIndex) in Array(kept) + [(plain.count, rescored.count)] {
            words += spread(Array(rescored[nextRescored..<rescoredIndex]), over: Array(plain[nextPlain..<plainIndex]),
                            after: words.last?.range.end ?? 0)
            if plainIndex < plain.count { words.append(plain[plainIndex]) }
            (nextPlain, nextRescored) = (plainIndex + 1, rescoredIndex + 1)
        }
        return words
    }

    /// One changed stretch: the rescored words over the plain words they replace (see `words(_:aligningTo:)`).
    private static func spread(_ texts: [String], over sources: [TimedWord], after end: TimeInterval) -> [TimedWord] {
        guard let first = sources.first, let last = sources.last else {
            return texts.map { TimedWord(text: $0, range: TimeRange(start: end, end: end)) }
        }
        if texts.count == sources.count {
            return zip(texts, sources).map { TimedWord(text: $0, range: $1.range) }
        }
        let start = first.range.start
        let step = (last.range.end - start) / Double(texts.count)
        return texts.enumerated().map { index, text in
            TimedWord(text: text, range: TimeRange(start: start + step * Double(index),
                                                  end: start + step * Double(index + 1)))
        }
    }
}
