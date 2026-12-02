import Foundation
import Testing
@testable import TranscribeCore

/// A recording's files through the echo canceller (`EchoCleaning`, and `EchoCanceller`'s file forms): the microphone
/// stem cleaned in stretches, the audio rebuilt from Mac audio and the cleaned microphone. Synthetic signals only.
@Suite("Mac audio: echo cleaning of a recording's files")
struct EchoCleaningTests {
    typealias Signals = EchoCancellerTests
    static let rate = Signals.rate

    /// A folder laid out like the app's: `<id>.wav` and `Stems/<id>.mic.wav`, `Stems/<id>.system.wav`.
    final class Folder {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("echo-cleaning-\(UUID().uuidString)")
        let audio: URL
        let stems: CaptureStems

        init() throws {
            audio = root.appendingPathComponent("\(UUID().uuidString).wav")
            stems = CaptureStems.beside(audioURL: audio)
            try FileManager.default.createDirectory(at: stems.mic.deletingLastPathComponent(), withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func write(_ samples: [Float], to url: URL) throws {
            let writer = try WAVFileWriter(url: url, sampleRate: EchoCleaningTests.rate)
            try writer.append(samples)
            try writer.finish()
        }

        /// The recording as the capture leaves it: both stems, and their clamped sum as the audio.
        func record(mic: [Float], system: [Float]) throws {
            try write(mic, to: stems.mic)
            try write(system, to: stems.system)
            try write(zip(mic, system).map { Swift.max(-1, Swift.min(1, $0 + $1)) }, to: audio)
        }

        func read(_ url: URL) throws -> [Float] { try EchoCanceller.samples(ofWAV: url).samples }
        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    }

    // MARK: Files in stretches

    /// A long file is cleaned in stretches with their neighbours either side; the result and the counts must be the
    /// ones a single pass gives.
    @Test func aFileCleanedInStretchesMatchesOnePass() throws {
        let folder = try Folder()
        let far = Signals.voice(seconds: 31.3, seed: 40)
        let near = Signals.voice(seconds: 31.3, seed: 41, level: 0.05)
        let mic = Signals.add(Signals.add(Signals.echo(of: far, delay: 0.055), near), Signals.noise(count: far.count, seed: 42))
        try folder.record(mic: mic, system: far)
        var policy = EchoCancellerPolicy()
        policy.blockSeconds = 2; policy.hopSeconds = 1; policy.neighbourSeconds = 3   // margins of 5 s, so stretches really are cut
        let whole = folder.root.appendingPathComponent("whole.wav"), parts = folder.root.appendingPathComponent("parts.wav")
        let one = try EchoCanceller.clean(microphoneWAV: folder.stems.mic, referenceWAV: folder.stems.system, to: whole,
                                          policy: policy, stretchSeconds: 1_000)
        let many = try EchoCanceller.clean(microphoneWAV: folder.stems.mic, referenceWAV: folder.stems.system, to: parts,
                                           policy: policy, stretchSeconds: 4)
        let a = try folder.read(whole), b = try folder.read(parts)
        #expect(a.count == mic.count && b.count == mic.count)
        var worst: Float = 0
        for i in a.indices { worst = Swift.max(worst, abs(a[i] - b[i])) }
        #expect(worst <= 1.5 / 32768)   // one 16-bit step at most: the same result
        #expect(many.blocks == one.blocks && many.activeBlocks == one.activeBlocks)
        #expect(many.ownBlocks == one.ownBlocks && many.borrowedBlocks == one.borrowedBlocks)
        #expect(many.delaySeconds == one.delaySeconds)
        #expect(abs((many.removedDB ?? 0) - (one.removedDB ?? 1)) < 0.01)
        #expect(one.ownBlocks == one.blocks && (one.removedDB ?? 0) > 5)   // the near side stays, so not all of the level goes
    }

    @Test func aReferenceShorterThanTheMicrophoneLeavesTheRestAlone() throws {
        let folder = try Folder()
        let far = Signals.voice(seconds: 10, seed: 43)
        let tail = Signals.voice(seconds: 3, seed: 44)
        let mic = Signals.add(Signals.echo(of: far, delay: 0.055), Signals.noise(count: far.count, seed: 45)) + tail
        try folder.write(mic, to: folder.stems.mic)
        try folder.write(far, to: folder.stems.system)
        let out = folder.root.appendingPathComponent("out.wav")
        try EchoCanceller.clean(microphoneWAV: folder.stems.mic, referenceWAV: folder.stems.system, to: out, stretchSeconds: 4)
        let cleaned = try folder.read(out), written = try folder.read(folder.stems.mic)
        #expect(cleaned.count == mic.count)
        #expect(Array(cleaned[far.count...]) == Array(written[far.count...]))
        #expect(Signals.db(mic, 0, 10) - Signals.db(cleaned, 0, 10) > 20)
    }

    @Test func theMixIsTheClampedSumAtTheLengthAsked() throws {
        let folder = try Folder()
        let a = folder.root.appendingPathComponent("a.wav"), b = folder.root.appendingPathComponent("b.wav")
        let out = folder.root.appendingPathComponent("mix.wav")
        try folder.write([0.25, 0.75, -0.75, 0.5], to: a)
        try folder.write([0.25, 0.75, -0.75], to: b)
        try EchoCanceller.mix(a, b, frames: 6, to: out)
        let mix = try folder.read(out)
        #expect(mix.count == 6)
        for (got, want) in zip(mix, [0.5, 1, -1, 0.5, 0, 0] as [Float]) { #expect(abs(got - want) < 2.0 / 32768) }
    }

    // MARK: A recording

    @Test func aRecordingOnSpeakersLosesItsEchoAndKeepsItsLength() throws {
        let folder = try Folder()
        let far = Signals.voice(seconds: 20, seed: 46)
        let near = Signals.voice(seconds: 20, seed: 47, level: 0.05)
        let echo = Signals.echo(of: far, delay: 0.055)
        try folder.record(mic: Signals.add(Signals.add(echo, near), Signals.noise(count: far.count, seed: 48)), system: far)
        let before = try folder.read(folder.audio)

        guard case .cleaned(let report) = try EchoCleaning.run(audio: folder.audio) else { Issue.record("not cleaned"); return }
        #expect(report.ownBlocks > 0)
        let after = try folder.read(folder.audio)
        #expect(after.count == before.count)
        // What the audio holds besides the far side and the near side: the echo before, what is left of it after.
        let wanted = Signals.add(far, near)
        #expect(Signals.db(Signals.subtract(before, wanted)) - Signals.db(Signals.subtract(after, wanted)) > 15)
        // The cleaned microphone is there for the speakers heard on it, and nothing else is left behind.
        #expect(folder.exists(folder.stems.cleanedMic) && folder.stems.scratch.allSatisfy { !folder.exists($0) })
        #expect(Signals.db(Signals.subtract(try folder.read(folder.stems.cleanedMic), near)) < Signals.db(echo) - 15)
        // The stems themselves are never changed, and a second run does nothing.
        #expect(try Data(contentsOf: folder.stems.system) == (try stemData(far)))
        let once = try Data(contentsOf: folder.audio)
        #expect(try EchoCleaning.run(audio: folder.audio) == .alreadyDone)
        #expect(try Data(contentsOf: folder.audio) == once)
    }

    @Test func aRecordingOnHeadphonesIsNotTouched() throws {
        let folder = try Folder()
        let far = Signals.voice(seconds: 20, seed: 49)
        try folder.record(mic: Signals.add(Signals.voice(seconds: 20, seed: 50, level: 0.1), Signals.noise(count: far.count, seed: 51)), system: far)
        let before = try Data(contentsOf: folder.audio)
        guard case .nothingToRemove(let report) = try EchoCleaning.run(audio: folder.audio) else { Issue.record("something was removed"); return }
        #expect(report.activeBlocks > 0 && report.ownBlocks == 0 && report.borrowedBlocks == 0)
        #expect(try Data(contentsOf: folder.audio) == before)
        #expect(!folder.exists(folder.stems.cleanedMic) && folder.stems.scratch.allSatisfy { !folder.exists($0) })
    }

    @Test func aRecordingWithoutBothStemsIsNotTouched() throws {
        let folder = try Folder()
        let mic = Signals.voice(seconds: 6, seed: 52)
        try folder.write(mic, to: folder.audio)
        #expect(try EchoCleaning.run(audio: folder.audio) == .noStems)
        try folder.write(mic, to: folder.stems.mic)   // the microphone's stem alone
        let before = try Data(contentsOf: folder.audio)
        #expect(try EchoCleaning.run(audio: folder.audio) == .noStems)
        #expect(try Data(contentsOf: folder.audio) == before)
    }

    /// Stopped after the audio was rebuilt and before the cleaned stem was moved into place: the next run rebuilds
    /// the same audio, because the stems are what it reads.
    @Test func anInterruptedRunIsRepeatedToTheSameAudio() throws {
        let folder = try Folder()
        let far = Signals.voice(seconds: 12, seed: 53)
        try folder.record(mic: Signals.add(Signals.echo(of: far, delay: 0.055), Signals.noise(count: far.count, seed: 54)), system: far)
        guard case .cleaned = try EchoCleaning.run(audio: folder.audio) else { Issue.record("not cleaned"); return }
        let first = try Data(contentsOf: folder.audio)
        try FileManager.default.removeItem(at: folder.stems.cleanedMic)
        guard case .cleaned = try EchoCleaning.run(audio: folder.audio) else { Issue.record("not cleaned again"); return }
        #expect(try Data(contentsOf: folder.audio) == first)
    }

    @Test func theStemFolderNamesAreTheOnesTheSweepKnows() throws {
        let stems = CaptureStems.beside(audioURL: URL(fileURLWithPath: "/a/Audio/X.wav"))
        #expect(stems.cleanedMic.lastPathComponent == "X.mic.clean.wav")
        #expect(stems.scratch.map(\.lastPathComponent) == ["X.mic.clean.part.wav", "X.mic.mix.part.wav"])
        for url in stems.all {
            let name = url.lastPathComponent
            let suffix = try #require(CaptureStems.suffixes.first { name.hasSuffix($0) })
            #expect(String(name.dropLast(suffix.count)) == "X")
        }
    }

    private func stemData(_ samples: [Float]) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stem-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try WAVFileWriter(url: url, sampleRate: Self.rate)
        try writer.append(samples)
        try writer.finish()
        return try Data(contentsOf: url)
    }
}
