import Foundation
import Testing
@testable import TranscribeCore

/// Removing the Mac's own sound from the microphone (`EchoCanceller`, issue #35). Every signal here is synthetic:
/// noise shaped like syllables for speech, and a few delayed copies for the path from the speakers to the microphone.
/// The thresholds leave room under what these signals measure; none says anything about a real room.
@Suite("Mac audio: echo canceller")
struct EchoCancellerTests {
    static let rate = 16_000

    struct Random {
        var state: UInt64
        mutating func next() -> Double {   // SplitMix64, uniform in −1...1
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 52) - 1
        }
    }

    /// Speech-like sound: low-passed noise in 250 ms syllables (175 ms on, 75 ms off) of varying loudness, with a
    /// pause of about a second every few seconds. `level` is the loudest syllables' amplitude.
    static func voice(seconds: Double, seed: UInt64, level: Double = 0.2) -> [Float] {
        var random = Random(state: seed)
        let n = Int(seconds * Double(rate)), syllable = rate / 4, on = syllable * 7 / 10
        var out = [Float](repeating: 0, count: n)
        var low = 0.0, gain = 0.0
        for i in 0..<n {
            let inSyllable = i % syllable
            if inSyllable == 0 {
                let pause = (i / syllable) % 16 >= 12
                gain = pause ? 0 : level * (0.4 + 0.6 * abs(random.next()))
            }
            low += 0.35 * (random.next() - low)
            if inSyllable < on { out[i] = Float(gain * low * 2) }
        }
        return out
    }

    /// The path from the speakers to the microphone: a first arrival after `delay` seconds and three reflections.
    static func echo(of reference: [Float], delay: Double, gain: Double = 0.5) -> [Float] {
        let d = Int(delay * Double(rate))
        let path: [(Int, Float)] = [(d, 1), (d + 37, -0.4), (d + 121, 0.24), (d + 410, 0.12)]
        var out = [Float](repeating: 0, count: reference.count)
        for (lag, weight) in path {
            let w = weight * Float(gain)
            for i in lag..<reference.count { out[i] += w * reference[i - lag] }
        }
        return out
    }

    static func noise(count: Int, seed: UInt64, level: Double = 0.0003) -> [Float] {
        var random = Random(state: seed)
        return (0..<count).map { _ in Float(level * random.next()) }
    }

    static func add(_ a: [Float], _ b: [Float]) -> [Float] { zip(a, b).map { $0 + $1 } }
    static func subtract(_ a: [Float], _ b: [Float]) -> [Float] { zip(a, b).map { $0 - $1 } }
    static func scaled(_ a: [Float], _ g: Float) -> [Float] { a.map { $0 * g } }

    /// Level in dB of `samples[from..<to]` (seconds).
    static func db(_ samples: [Float], _ from: Double = 0, _ to: Double? = nil) -> Double {
        let a = Int(from * Double(rate)), b = Swift.min(samples.count, Int((to ?? Double(samples.count) / Double(rate)) * Double(rate)))
        var sum = 0.0
        for i in a..<b { sum += Double(samples[i]) * Double(samples[i]) }
        return 10 * log10(sum / Double(Swift.max(1, b - a)) + 1e-20)
    }

    // MARK: The solver

    @Test func theToeplitzSolverSolvesItsEquations() throws {
        let n = 96
        var random = Random(state: 7)
        let r = (0..<n).map { pow(0.9, Double($0)) * ($0 == 0 ? 1.01 : 1) }
        let b = (0..<n).map { _ in random.next() }
        let h = try #require(EchoCanceller.solveToeplitz(r, b))
        for row in 0..<n {
            var sum = 0.0
            for column in 0..<n { sum += r[abs(row - column)] * h[column] }
            #expect(abs(sum - b[row]) < 1e-9)
        }
    }

    @Test func aMatrixThatIsNotPositiveDefiniteHasNoSolution() {
        #expect(EchoCanceller.solveToeplitz([1, 1, 1], [1, 2, 3]) == nil)
        #expect(EchoCanceller.solveToeplitz([0, 0], [1, 1]) == nil)
    }

    // MARK: Echo and nothing else

    @Test func anEchoOnItsOwnIsRemoved() {
        let far = Self.voice(seconds: 30, seed: 1)
        let mic = Self.add(Self.echo(of: far, delay: 0.055), Self.noise(count: far.count, seed: 2))
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        #expect(out.report.removedDB ?? 0 > 25)
        #expect(Self.db(mic) - Self.db(out.cleaned) > 25)
        #expect(abs((out.report.delaySeconds ?? 0) - 0.055) < 0.005)
        #expect(out.report.ownBlocks > 0 && out.report.borrowedBlocks == 0)
        #expect(out.report.blocks == 14 && out.report.activeBlocks == 14)
    }

    /// A wireless speaker plays late; the delay is found per recording, not assumed.
    @Test func aLateEchoIsRemovedToo() {
        let far = Self.voice(seconds: 30, seed: 3)
        let mic = Self.add(Self.echo(of: far, delay: 0.3), Self.noise(count: far.count, seed: 4))
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        #expect(out.report.removedDB ?? 0 > 25)
        #expect(abs((out.report.delaySeconds ?? 0) - 0.3) < 0.005)
    }

    /// Past `maxDelaySeconds` the canceller cannot see the echo, and must then leave the microphone alone.
    @Test func anEchoLaterThanTheSearchIsLeftAlone() {
        let far = Self.voice(seconds: 30, seed: 5)
        let mic = Self.add(Self.echo(of: far, delay: 1.5), Self.noise(count: far.count, seed: 6))
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        #expect(out.cleaned == mic)
        #expect(out.report.ownBlocks == 0 && out.report.borrowedBlocks == 0 && out.report.delaySeconds == nil)
    }

    /// A call app that moves the microphone's gain (issue #35: Teams, in 1 dB steps): each block measures the path again.
    @Test func aChangeOfMicrophoneGainIsFollowed() {
        let far = Self.voice(seconds: 30, seed: 7)
        var mic = Self.add(Self.echo(of: far, delay: 0.055), Self.noise(count: far.count, seed: 8))
        for i in (15 * Self.rate)..<mic.count { mic[i] *= 2 }   // +6 dB from 15 s
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        #expect(Self.db(mic, 0, 12) - Self.db(out.cleaned, 0, 12) > 25)
        #expect(Self.db(mic, 18, 30) - Self.db(out.cleaned, 18, 30) > 25)
        #expect(Self.db(mic) - Self.db(out.cleaned) > 15)   // the blocks that hold the step remove less
    }

    // MARK: The near side

    /// Subtraction of nothing: where Mac audio is silent the microphone comes back bit for bit.
    @Test func theNearSideAloneIsUntouched() {
        var far = Self.voice(seconds: 30, seed: 9)
        for i in (15 * Self.rate)..<far.count { far[i] = 0 }   // the Mac stops at 15 s
        let near = Self.voice(seconds: 30, seed: 10, level: 0.1)
        let mic = Self.add(Self.add(Self.echo(of: far, delay: 0.055), near), Self.noise(count: far.count, seed: 11))
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        let from = 16 * Self.rate
        #expect(Array(out.cleaned[from...]) == Array(mic[from...]))
        #expect(Self.db(mic, 0, 14) - Self.db(out.cleaned, 0, 14) > 3)   // the echo under the near side went
    }

    @Test func aSilentMacChangesNothing() {
        let near = Self.voice(seconds: 12, seed: 12)
        let out = EchoCanceller.clean(microphone: near, reference: [Float](repeating: 0, count: near.count))
        #expect(out.cleaned == near)
        #expect(out.report.activeBlocks == 0 && out.report.removedDB == nil)
    }

    /// Headphones: Mac audio plays, the microphone hears none of it. Nothing may be subtracted, or the far side
    /// would be added to a microphone that never held it.
    @Test func onHeadphonesNothingIsSubtracted() {
        let far = Self.voice(seconds: 30, seed: 13)
        let mic = Self.add(Self.voice(seconds: 30, seed: 14, level: 0.1), Self.noise(count: far.count, seed: 15))
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        #expect(out.cleaned == mic)
        #expect(out.report.activeBlocks == 14 && out.report.ownBlocks == 0 && out.report.borrowedBlocks == 0)
    }

    /// Talk-over with the answer known: what comes back should be the near side, so the error is everything else.
    /// The near side is 9 dB below the echo, as measured on a MacBook at call volume (2026-12-02).
    @Test func talkOverKeepsTheNearSideAndLosesTheEcho() {
        let far = Self.voice(seconds: 30, seed: 16)
        let echo = Self.echo(of: far, delay: 0.055)
        let near = Self.scaled(Self.voice(seconds: 30, seed: 17), Float(pow(10, (Self.db(echo) - 9 - Self.db(Self.voice(seconds: 30, seed: 17))) / 20)))
        let mic = Self.add(Self.add(echo, near), Self.noise(count: far.count, seed: 18))
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        let error = Self.subtract(out.cleaned, near)
        #expect(Self.db(echo) - Self.db(error) > 20)   // against the echo that was there
        #expect(Self.db(near) - Self.db(error) > 11)   // against the voice that stays
        #expect(out.report.ownBlocks == 14)
    }

    /// A loud near side over a faint echo: the block cannot measure the path itself, so it borrows a neighbour's.
    @Test func aBlockThatCannotMeasureBorrowsFromANeighbour() {
        let far = Self.voice(seconds: 30, seed: 19)
        let echo = Self.echo(of: far, delay: 0.055, gain: 0.25)
        var near = Self.voice(seconds: 30, seed: 20, level: 0.9)
        for i in 0..<near.count where i < 14 * Self.rate || i >= 22 * Self.rate { near[i] = 0 }   // loud from 14 to 22 s
        let mic = Self.add(Self.add(echo, near), Self.noise(count: far.count, seed: 21))
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        #expect(out.report.borrowedBlocks > 0)
        let error = Self.subtract(out.cleaned, near)
        #expect(Self.db(echo, 15, 21) - Self.db(error, 15, 21) > 10)
        #expect(Self.db(echo, 0, 12) - Self.db(error, 0, 12) > 25)
    }

    // MARK: Edges

    @Test func aRecordingTooShortToMeasureIsReturnedAsItIs() {
        let far = Self.voice(seconds: 0.4, seed: 22)
        let mic = Self.echo(of: far, delay: 0.055)
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        #expect(out.cleaned == mic && out.report.blocks == 0)
    }

    @Test func aRecordingShorterThanOneBlockIsStillCleaned() {
        let far = Self.voice(seconds: 2.5, seed: 23)
        let mic = Self.add(Self.echo(of: far, delay: 0.055), Self.noise(count: far.count, seed: 24))
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        #expect(out.report.blocks == 1 && Self.db(mic) - Self.db(out.cleaned) > 20)
    }

    /// The last block is laid against the end, so the tail is cleaned whatever the length.
    @Test func theEndOfARecordingIsCleaned() {
        let far = Self.voice(seconds: 11.3, seed: 25)
        let mic = Self.add(Self.echo(of: far, delay: 0.055), Self.noise(count: far.count, seed: 26))
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        #expect(Self.db(mic, 10, 11.3) - Self.db(out.cleaned, 10, 11.3) > 20)
    }

    @Test func microphoneSamplesPastTheReferenceAreUnchanged() {
        let far = Self.voice(seconds: 10, seed: 27)
        let mic = Self.add(Self.echo(of: far, delay: 0.055), Self.noise(count: far.count, seed: 28)) + Self.voice(seconds: 2, seed: 29)
        let out = EchoCanceller.clean(microphone: mic, reference: far)
        #expect(out.cleaned.count == mic.count)
        #expect(Array(out.cleaned[far.count...]) == Array(mic[far.count...]))
        #expect(Self.db(mic, 0, 10) - Self.db(out.cleaned, 0, 10) > 25)
    }

    // MARK: Files

    @Test func stemsAreCleanedFromFileToFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("echo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let far = Self.voice(seconds: 12, seed: 30)
        let mic = Self.add(Self.echo(of: far, delay: 0.055), Self.noise(count: far.count, seed: 31))
        let urls = ["mic", "system", "cleaned"].map { dir.appendingPathComponent("r.\($0).wav") }
        for (url, samples) in [(urls[0], mic), (urls[1], far)] {
            let writer = try WAVFileWriter(url: url, sampleRate: Self.rate)
            try writer.append(samples)
            try writer.finish()
        }
        let report = try EchoCanceller.clean(microphoneWAV: urls[0], referenceWAV: urls[1], to: urls[2])
        let cleaned = try EchoCanceller.samples(ofWAV: urls[2])
        #expect(cleaned.rate == Self.rate && cleaned.samples.count == mic.count)
        #expect(report.removedDB ?? 0 > 20)
        #expect(Self.db(mic) - Self.db(cleaned.samples) > 20)
    }

    /// By a person, on real stems: `TRANSCRIBE_ECHO_MIC=<mic.wav> TRANSCRIBE_ECHO_REFERENCE=<system.wav> swift test
    /// --filter realStems`. Writes `<mic>.cleaned.wav` beside the microphone file and prints the report.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TRANSCRIBE_ECHO_MIC"] != nil))
    func realStems() throws {
        let environment = ProcessInfo.processInfo.environment
        let mic = URL(fileURLWithPath: try #require(environment["TRANSCRIBE_ECHO_MIC"]))
        let reference = URL(fileURLWithPath: try #require(environment["TRANSCRIBE_ECHO_REFERENCE"]))
        let output = mic.deletingPathExtension().appendingPathExtension("cleaned.wav")
        let started = Date()
        let report = try EchoCanceller.clean(microphoneWAV: mic, referenceWAV: reference, to: output)
        print("echo canceller: \(report) in \(String(format: "%.1f", Date().timeIntervalSince(started))) s → \(output.path)")
    }
}
