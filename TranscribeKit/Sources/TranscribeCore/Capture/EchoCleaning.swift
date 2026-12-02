import Foundation

/// Takes the Mac's own sound out of a recording that captured the microphone and Mac audio, before anything reads it
/// (issue #35). The microphone stem is cleaned against the Mac audio stem (`EchoCanceller`), and the recording's audio
/// is rebuilt as Mac audio plus the cleaned microphone, so the far side is in it once. Runs once per recording: the
/// cleaned stem (`CaptureStems.cleanedMic`) is moved into place last and marks it done.
public enum EchoCleaning {
    public enum Outcome: Sendable, Equatable {
        /// Not a WAV with both stems beside it (a microphone-only recording, or its stems are gone).
        case noStems
        /// The cleaned stem is already there: a run that was interrupted after it finished.
        case alreadyDone
        /// The microphone did not hold the Mac's sound (headphones, or a silent Mac). Nothing was written.
        case nothingToRemove(EchoCancellerReport)
        /// The audio was rebuilt and the cleaned stem written.
        case cleaned(EchoCancellerReport)
    }

    /// `audio` is the recording's `<id>.wav`; its stems are looked for beside it (`CaptureStems.beside`). The audio
    /// keeps its length. Throws only when a file cannot be read or written; the audio is then as it was.
    public static func run(audio: URL, policy: EchoCancellerPolicy = .default) throws -> Outcome {
        let fm = FileManager.default
        let stems = CaptureStems.beside(audioURL: audio)
        guard audio.pathExtension.lowercased() == "wav", fm.fileExists(atPath: audio.path),
              fm.fileExists(atPath: stems.mic.path), fm.fileExists(atPath: stems.system.path) else { return .noStems }
        guard !fm.fileExists(atPath: stems.cleanedMic.path) else { return .alreadyDone }
        let cleanPart = stems.scratch[0], mixPart = stems.scratch[1]
        for url in stems.scratch { try? fm.removeItem(at: url) }
        defer { for url in stems.scratch { try? fm.removeItem(at: url) } }

        let report = try EchoCanceller.clean(microphoneWAV: stems.mic, referenceWAV: stems.system, to: cleanPart, policy: policy)
        guard report.ownBlocks + report.borrowedBlocks > 0 else { return .nothingToRemove(report) }
        try EchoCanceller.mix(stems.system, cleanPart, frames: try WAVHeaderInfo.read(audio).frameCount, to: mixPart)
        // The audio first, then the marker: interrupted between the two, the next run rebuilds the same audio from
        // the stems, which this never changes.
        _ = try fm.replaceItemAt(audio, withItemAt: mixPart)
        try fm.moveItem(at: cleanPart, to: stems.cleanedMic)
        return .cleaned(report)
    }
}
