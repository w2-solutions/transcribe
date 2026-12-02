import Accelerate
import Foundation

/// The constants of `EchoCanceller`. Starting values from one test on one Mac (2026-12-02: a MacBook's built-in
/// speakers and microphone, a synthetic far side); none has run on a real call.
public struct EchoCancellerPolicy: Sendable, Equatable {
    /// Length of the echo path the canceller models. 64 ms removed 14 dB in the test, 128 ms removed 21 dB, 256 ms no more.
    public var filterSeconds: Double = 0.128
    /// The path is measured again for every block, so a change of volume or microphone gain costs one block at most.
    public var blockSeconds: Double = 4
    public var hopSeconds: Double = 2
    /// How late the microphone may hear Mac audio (built-in speakers measured about 45 to 60 ms; wireless speakers play later).
    public var maxDelaySeconds: Double = 0.75
    /// The filter starts this long before the measured delay: the correlation peak comes a few ms after the first arrival.
    public var leadSeconds: Double = 0.020
    /// Added to the reference's own energy when solving, relative to it.
    public var regularisation: Double = 1e-4
    /// A block whose Mac audio is quieter than this has no echo worth removing.
    public var referenceFloorDB: Double = -60
    /// A block says where the echo is only when the microphone follows Mac audio at least this closely
    /// (0 to 1; the test measured 0.16 or more with echo, 0.05 or less without).
    public var minPeakCorrelation: Double = 0.10
    /// A block's own measurement is used only when the echo it predicts is at least this share of the microphone's
    /// energy there (the test measured 0.16 or more with echo, 0.04 or less without).
    public var minEchoShare: Double = 0.10
    /// How far a block may look for its delay, and for a neighbour's measurement when its own is not trusted.
    public var neighbourSeconds: Double = 15

    public init() {}
    public static let `default` = EchoCancellerPolicy()
}

/// What one run did (numbers only; safe to log).
public struct EchoCancellerReport: Sendable, Equatable {
    public var blocks = 0
    /// Blocks in which Mac audio was above the floor.
    public var activeBlocks = 0
    /// Blocks cleaned with their own measurement of the echo path.
    public var ownBlocks = 0
    /// Blocks cleaned with a neighbour's measurement (the echo was there, but too weak under other sound to measure).
    public var borrowedBlocks = 0
    /// Median delay of the blocks that were cleaned; nil when nothing was subtracted.
    public var delaySeconds: Double?
    /// Level of the predicted echo where one was subtracted, in dBFS.
    public var echoDB: Double?
    /// Microphone level minus cleaned level over those same stretches. Talk-over lowers it: the near side stays.
    public var removedDB: Double?

    public init() {}
}

/// Removes the Mac's own sound from a microphone recording, given the Mac audio that was playing (decision of
/// 2026-12-02, issue #35). The microphone holds the near side plus what the speakers leak into it; Mac audio is that
/// leak's source, exactly. So for each block the canceller measures how Mac audio reaches the microphone (a least
/// squares filter, Mac audio as the reference) and subtracts the result. It is plain subtraction: where Mac audio is
/// silent, or the microphone does not follow it (headphones), the microphone comes back bit for bit.
///
/// Per block: the delay is the median of nearby blocks' correlation peaks; the block's own filter is used when the
/// echo it predicts is a real share of the microphone; otherwise the nearest trusted block's filter, if it lowers the
/// block's energy; otherwise nothing. Results of overlapping blocks are cross-faded.
///
/// Offline only. The array form holds everything in memory; `clean(microphoneWAV:referenceWAV:to:)` works through
/// a file in stretches.
public enum EchoCanceller {
    public struct Output: Sendable {
        public var cleaned: [Float]
        public var report: EchoCancellerReport
    }

    /// `microphone` and `reference` are mono, on one timeline and at one rate. Samples of the microphone past the end
    /// of the reference are returned unchanged.
    public static func clean(microphone: [Float], reference: [Float], sampleRate: Int = 16_000,
                             policy: EchoCancellerPolicy = .default) -> Output {
        let out = process(microphone: microphone, reference: reference, sampleRate: sampleRate, policy: policy, keep: nil)
        return Output(cleaned: out.cleaned, report: out.tally.report(sampleRate: sampleRate))
    }

    /// What a run counted, in a form that adds up over the stretches of a long file.
    struct Tally {
        var blocks = 0, activeBlocks = 0, ownBlocks = 0, borrowedBlocks = 0
        var delays: [Int] = []
        var echoEnergy = 0.0, micEnergy = 0.0, cleanEnergy = 0.0, measured = 0

        mutating func add(_ other: Tally) {
            blocks += other.blocks; activeBlocks += other.activeBlocks
            ownBlocks += other.ownBlocks; borrowedBlocks += other.borrowedBlocks
            delays += other.delays
            echoEnergy += other.echoEnergy; micEnergy += other.micEnergy; cleanEnergy += other.cleanEnergy
            measured += other.measured
        }

        func report(sampleRate: Int) -> EchoCancellerReport {
            var report = EchoCancellerReport()
            report.blocks = blocks; report.activeBlocks = activeBlocks
            report.ownBlocks = ownBlocks; report.borrowedBlocks = borrowedBlocks
            if !delays.isEmpty { report.delaySeconds = Double(delays.sorted()[delays.count / 2]) / Double(sampleRate) }
            if measured > 0, cleanEnergy > 0, micEnergy > 0 {
                report.echoDB = 10 * log10(echoEnergy / Double(measured))
                report.removedDB = 10 * log10(micEnergy / cleanEnergy)
            }
            return report
        }
    }

    /// The canceller itself. The whole input is cleaned and returned; only blocks and frames that start inside `keep`
    /// (all of them when nil) are counted, so a long file can be cleaned in overlapping stretches and each part
    /// counted once.
    static func process(microphone: [Float], reference: [Float], sampleRate: Int, policy: EchoCancellerPolicy,
                        keep: Range<Int>?) -> (cleaned: [Float], tally: Tally) {
        var report = Tally()
        func counted(_ start: Int) -> Bool { keep?.contains(start) ?? true }
        let rate = Double(sampleRate)
        let count = Swift.min(microphone.count, reference.count)
        let taps = Swift.max(8, Int((policy.filterSeconds * rate).rounded()))
        guard count >= 4 * taps else { return (microphone, report) }
        let block = Swift.min(count, Swift.max(2 * taps, Int((policy.blockSeconds * rate).rounded())))
        let hop = Swift.max(1, Swift.min(block, Int((policy.hopSeconds * rate).rounded())))
        let maxLag = Swift.max(0, Int((policy.maxDelaySeconds * rate).rounded()))
        let lead = Swift.max(0, Int((policy.leadSeconds * rate).rounded()))
        let reach = Int((policy.neighbourSeconds * rate).rounded())
        let lags = maxLag + taps
        var size = 1
        while size < block + lags { size <<= 1 }
        guard let work = Workspace(size: size, block: block, lags: lags, taps: taps) else { return (microphone, report) }

        var starts = Array(stride(from: 0, through: count - block, by: hop))
        if starts.last != count - block { starts.append(count - block) }
        var blocks = starts.map { Block(start: $0) }
        report.blocks = blocks.filter { counted($0.start) }.count
        let floor = pow(10, policy.referenceFloorDB / 10) * Double(block)

        var echo = [Float](repeating: 0, count: count)
        var weight = [Float](repeating: 0, count: count)
        var window = [Double](repeating: 0, count: block)
        for i in 0..<block { window[i] = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(Swift.max(1, block - 1))) + 1e-3 }
        let windowFloat = window.map { Float($0) }

        microphone.withUnsafeBufferPointer { mic in
            reference.withUnsafeBufferPointer { ref in
                guard let micBase = mic.baseAddress, let refBase = ref.baseAddress else { return }

                // 1. Where each block hears Mac audio, and how closely.
                for i in blocks.indices {
                    let a = blocks[i].start
                    vDSP_vspdp(refBase + a, 1, work.x, 1, vDSP_Length(block))
                    vDSP_vspdp(micBase + a, 1, work.y, 1, vDSP_Length(block))
                    var ex = 0.0, ey = 0.0
                    vDSP_svesqD(work.x, 1, &ex, vDSP_Length(block))
                    vDSP_svesqD(work.y, 1, &ey, vDSP_Length(block))
                    guard ex > floor, ey > 0 else { continue }
                    blocks[i].active = true
                    work.correlate(auto: false)
                    var peak = 0.0
                    var at: vDSP_Length = 0
                    vDSP_maxmgviD(work.cross, 1, &peak, &at, vDSP_Length(maxLag + 1))
                    blocks[i].peakLag = Int(at)
                    blocks[i].pointsAtEcho = peak / (ex * ey).squareRoot() >= policy.minPeakCorrelation
                }
                report.activeBlocks = blocks.filter { $0.active && counted($0.start) }.count
                for i in blocks.indices where blocks[i].active {
                    let near = blocks.filter { $0.pointsAtEcho && abs($0.start - blocks[i].start) <= reach }.map(\.peakLag).sorted()
                    if !near.isEmpty { blocks[i].delay = near[near.count / 2] }
                }

                // 2. Each block's own measurement of the path, and whether to trust it.
                for i in blocks.indices {
                    guard let delay = blocks[i].delay else { continue }
                    let a = blocks[i].start
                    vDSP_vspdp(refBase + a, 1, work.x, 1, vDSP_Length(block))
                    vDSP_vspdp(micBase + a, 1, work.y, 1, vDSP_Length(block))
                    var ey = 0.0
                    vDSP_svesqD(work.y, 1, &ey, vDSP_Length(block))
                    work.correlate(auto: true)
                    let first = Swift.max(0, delay - lead)
                    let energy = work.auto[0]
                    work.auto[0] = energy * (1 + policy.regularisation)
                    let auto = Array(UnsafeBufferPointer(start: work.auto, count: taps))
                    let cross = Array(UnsafeBufferPointer(start: work.cross + first, count: taps))
                    guard let filter = solveToeplitz(auto, cross) else { continue }
                    var explained = 0.0, norm = 0.0
                    vDSP_dotprD(filter, 1, cross, 1, &explained, vDSP_Length(taps))
                    vDSP_svesqD(filter, 1, &norm, vDSP_Length(taps))
                    let share = Swift.max(0, explained - policy.regularisation * energy * norm) / ey
                    blocks[i].first = first
                    if share >= policy.minEchoShare { blocks[i].filter = filter }
                }

                // 3. Subtract: its own filter, else the nearest trusted one if that lowers the block's energy.
                for i in blocks.indices {
                    let a = blocks[i].start
                    weight.withUnsafeMutableBufferPointer { vDSP_vadd($0.baseAddress! + a, 1, windowFloat, 1, $0.baseAddress! + a, 1, vDSP_Length(block)) }
                    guard blocks[i].delay != nil else { continue }
                    var source = blocks[i].filter != nil ? i : nil
                    let own = source != nil
                    if source == nil {
                        source = blocks.indices.filter { blocks[$0].filter != nil && abs(blocks[$0].start - a) <= reach }
                            .min { abs(blocks[$0].start - a) < abs(blocks[$1].start - a) }
                    }
                    guard let from = source, let filter = blocks[from].filter else { continue }
                    work.predict(reference: refBase, total: count, blockStart: a, first: blocks[from].first, filter: filter)
                    if !own {
                        vDSP_vspdp(micBase + a, 1, work.y, 1, vDSP_Length(block))
                        var before = 0.0, after = 0.0
                        vDSP_svesqD(work.y, 1, &before, vDSP_Length(block))
                        vDSP_vsubD(work.estimate, 1, work.y, 1, work.x, 1, vDSP_Length(block))   // x = y − estimate
                        vDSP_svesqD(work.x, 1, &after, vDSP_Length(block))
                        guard after < before else { continue }
                        if counted(a) { report.borrowedBlocks += 1 }
                    } else if counted(a) {
                        report.ownBlocks += 1
                    }
                    if counted(a) { report.delays.append(blocks[from].first + lead) }
                    vDSP_vmulD(work.estimate, 1, window, 1, work.estimate, 1, vDSP_Length(block))
                    vDSP_vdpsp(work.estimate, 1, work.single, 1, vDSP_Length(block))
                    echo.withUnsafeMutableBufferPointer { vDSP_vadd($0.baseAddress! + a, 1, work.single, 1, $0.baseAddress! + a, 1, vDSP_Length(block)) }
                }
            }
        }

        var cleaned = microphone
        let frame = Swift.max(1, sampleRate / 50)
        var i = 0
        while i < count {
            let end = Swift.min(count, i + frame)
            var e = 0.0, m = 0.0, c = 0.0
            for k in i..<end {
                let estimate = weight[k] > 0 ? echo[k] / weight[k] : 0
                let out = microphone[k] - estimate
                cleaned[k] = out
                e += Double(estimate) * Double(estimate)
                m += Double(microphone[k]) * Double(microphone[k])
                c += Double(out) * Double(out)
            }
            if counted(i), e / Double(end - i) > 1e-5 {   // the predicted echo is above −50 dBFS in this frame
                report.echoEnergy += e; report.micEnergy += m; report.cleanEnergy += c; report.measured += end - i
            }
            i = end
        }
        return (cleaned, report)
    }

    /// Cleans the microphone stem of a recording against its Mac audio stem (16-bit WAVs of one rate; the first
    /// channel is read) and writes the result to `output`, the microphone's length. The files are read in stretches
    /// of `stretchSeconds` with enough audio either side that every block sees the neighbours it would in one pass,
    /// so the result is the same as cleaning the whole recording at once and memory stays bounded.
    @discardableResult
    public static func clean(microphoneWAV: URL, referenceWAV: URL, to output: URL,
                             policy: EchoCancellerPolicy = .default, stretchSeconds: Double = 300) throws -> EchoCancellerReport {
        let mic = try WAVHeaderInfo.read(microphoneWAV), ref = try WAVHeaderInfo.read(referenceWAV)
        guard mic.sampleRate == ref.sampleRate else { throw WAVFormatError.unsupported("the two files have different sample rates") }
        let rate = Double(mic.sampleRate)
        // Both lengths are whole hops, so every stretch lays its blocks on the grid one pass would use.
        let hop = Swift.max(1, Int((policy.hopSeconds * rate).rounded()))
        func hops(_ seconds: Double) -> Int { Swift.max(1, Int((seconds * rate / Double(hop)).rounded(.up))) * hop }
        let stretch = hops(stretchSeconds), margin = hops(policy.neighbourSeconds + policy.blockSeconds)
        let writer = try WAVFileWriter(url: output, sampleRate: mic.sampleRate)
        var tally = Tally()
        var start = 0
        while start < mic.frameCount {
            let end = Swift.min(mic.frameCount, start + stretch)
            let from = Swift.max(0, start - margin), to = Swift.min(mic.frameCount, end + margin)
            let near = try samples(of: mic, at: microphoneWAV, from: from, count: to - from)
            let far = try samples(of: ref, at: referenceWAV, from: from, count: Swift.max(0, Swift.min(ref.frameCount, to) - from))
            let out = process(microphone: near, reference: far, sampleRate: mic.sampleRate, policy: policy,
                              keep: (start - from)..<(end - from))
            try writer.append(Array(out.cleaned[(start - from)..<(end - from)]))
            tally.add(out.tally)
            start = end
        }
        try writer.finish()
        return tally.report(sampleRate: mic.sampleRate)
    }

    /// Writes `frames` frames of clamp(a + b) to `output`: the listening file of a recording, from its Mac audio
    /// stem and its cleaned microphone. A file that ends early counts as silence from there.
    public static func mix(_ a: URL, _ b: URL, frames: Int, to output: URL) throws {
        let first = try WAVHeaderInfo.read(a), second = try WAVHeaderInfo.read(b)
        guard first.sampleRate == second.sampleRate else { throw WAVFormatError.unsupported("the two files have different sample rates") }
        let writer = try WAVFileWriter(url: output, sampleRate: first.sampleRate)
        let chunk = first.sampleRate * 30
        var at = 0
        while at < frames {
            let count = Swift.min(chunk, frames - at)
            var sum = [Float](repeating: 0, count: count)
            for (info, url) in [(first, a), (second, b)] {
                let part = try samples(of: info, at: url, from: at, count: Swift.max(0, Swift.min(info.frameCount, at + count) - at))
                for i in part.indices { sum[i] += part[i] }
            }
            for i in sum.indices { sum[i] = Swift.max(-1, Swift.min(1, sum[i])) }
            try writer.append(sum)
            at += count
        }
        try writer.finish()
    }

    /// The first channel of a 16-bit PCM WAV.
    static func samples(ofWAV url: URL) throws -> (samples: [Float], rate: Int) {
        let info = try WAVHeaderInfo.read(url)
        return (try samples(of: info, at: url, from: 0, count: info.frameCount), info.sampleRate)
    }

    /// `count` frames from `from`, first channel; fewer when the file ends first.
    static func samples(of info: WAVHeaderInfo, at url: URL, from: Int, count: Int) throws -> [Float] {
        guard count > 0, from < info.frameCount, info.blockAlign > 0 else { return [] }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(info.dataOffset + from * info.blockAlign))
        let data = try handle.read(upToCount: Swift.min(count, info.frameCount - from) * info.blockAlign) ?? Data()
        let frames = data.count / info.blockAlign
        var out = [Float](repeating: 0, count: frames)
        data.withUnsafeBytes { raw in
            for f in 0..<frames {
                let o = f * info.blockAlign
                out[f] = Float(Int16(bitPattern: UInt16(raw[o]) | UInt16(raw[o + 1]) << 8)) / 32768
            }
        }
        return out
    }

    // MARK: Solving

    /// Solves T·h = b for a symmetric positive definite Toeplitz matrix T with first row `r` (Levinson recursion,
    /// about 2·n² multiplications). nil when T is not positive definite.
    static func solveToeplitz(_ r: [Double], _ b: [Double]) -> [Double]? {
        let n = Swift.min(r.count, b.count)
        guard n > 0, r[0] > 0 else { return nil }
        var forward = [Double](repeating: 0, count: n), next = [Double](repeating: 0, count: n)
        var h = [Double](repeating: 0, count: n)
        forward[0] = 1 / r[0]
        h[0] = b[0] / r[0]
        var failed = false
        r.withUnsafeBufferPointer { rp in
            forward.withUnsafeMutableBufferPointer { fp in
                next.withUnsafeMutableBufferPointer { np in
                    h.withUnsafeMutableBufferPointer { hp in
                        guard let rBase = rp.baseAddress, var f = fp.baseAddress, var g = np.baseAddress, let hBase = hp.baseAddress else { return }
                        for i in 1..<n {
                            let length = vDSP_Length(i)
                            var errorF = 0.0, errorH = 0.0
                            vDSP_dotprD(rBase + i, -1, f, 1, &errorF, length)       // Σ r[i−j]·f[j]
                            vDSP_dotprD(rBase + i, -1, hBase, 1, &errorH, length)   // Σ r[i−j]·h[j]
                            let denominator = 1 - errorF * errorF
                            guard denominator > 1e-12 else { failed = true; return }
                            // next = ([f, 0] − errorF·[0, reversed f]) / denominator
                            memcpy(g, f, i * MemoryLayout<Double>.stride)
                            g[i] = 0
                            var minus = -errorF
                            vDSP_vsmaD(f + (i - 1), -1, &minus, g + 1, 1, g + 1, 1, length)
                            var scale = 1 / denominator
                            vDSP_vsmulD(g, 1, &scale, g, 1, length + 1)
                            // h = [h, 0] + (b[i] − errorH)·reversed next
                            hBase[i] = 0
                            var gain = b[i] - errorH
                            vDSP_vsmaD(g + i, -1, &gain, hBase, 1, hBase, 1, length + 1)
                            swap(&f, &g)
                        }
                    }
                }
            }
        }
        return failed ? nil : h
    }

    // MARK: Working storage

    private struct Block {
        var start: Int
        var active = false
        /// Lag of this block's correlation peak, and whether the peak is strong enough to say where the echo is.
        var peakLag = 0
        var pointsAtEcho = false
        /// The delay used for this block (median of nearby blocks that point at the echo).
        var delay: Int?
        /// This block's own filter when trusted, and the lag of its first tap.
        var filter: [Double]?
        var first = 0
    }

    /// Scratch buffers and the transforms of one run. Correlation and filtering go through the frequency domain:
    /// done directly, an hour of audio would need about 10¹¹ multiplications per pass.
    private final class Workspace {
        let size: Int, block: Int, lags: Int, taps: Int
        let forward: vDSP_DFT_SetupD, inverse: vDSP_DFT_SetupD
        /// The block of Mac audio and of the microphone being worked on.
        let x: UnsafeMutablePointer<Double>, y: UnsafeMutablePointer<Double>
        /// Σ y[n+k]·x[n] for k < lags, and Σ x[n+k]·x[n] for k < taps.
        let cross: UnsafeMutablePointer<Double>, auto: UnsafeMutablePointer<Double>
        /// The predicted echo of a block, and a single-precision copy for the output.
        let estimate: UnsafeMutablePointer<Double>
        let single: UnsafeMutablePointer<Float>
        private let buffers: [UnsafeMutablePointer<Double>]
        private var input: UnsafeMutablePointer<Double> { buffers[0] }
        private var zero: UnsafeMutablePointer<Double> { buffers[1] }

        init?(size: Int, block: Int, lags: Int, taps: Int) {
            guard let f = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(size), .FORWARD),
                  let i = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(size), .INVERSE) else { return nil }
            self.size = size; self.block = block; self.lags = lags; self.taps = taps
            forward = f; inverse = i
            func make(_ n: Int) -> UnsafeMutablePointer<Double> {
                let p = UnsafeMutablePointer<Double>.allocate(capacity: n)
                p.initialize(repeating: 0, count: n)
                return p
            }
            x = make(block); y = make(block); cross = make(lags); auto = make(taps); estimate = make(block)
            single = .allocate(capacity: block)
            single.initialize(repeating: 0, count: block)
            buffers = (0..<10).map { _ in make(size) }
        }

        deinit {
            vDSP_DFT_DestroySetupD(forward)
            vDSP_DFT_DestroySetupD(inverse)
            for p in [x, y, cross, auto, estimate] + buffers { p.deallocate() }
            single.deallocate()
        }

        /// The transform of `count` real samples, zero-padded to `size`.
        private func transform(_ samples: UnsafePointer<Double>, count: Int, real: UnsafeMutablePointer<Double>, imaginary: UnsafeMutablePointer<Double>) {
            memcpy(input, samples, count * MemoryLayout<Double>.stride)
            vDSP_vclrD(input + count, 1, vDSP_Length(size - count))
            vDSP_DFT_ExecuteD(forward, input, zero, real, imaginary)
        }

        /// Fills `cross` (and `auto` when asked) from `x` and `y`.
        func correlate(auto wantAuto: Bool) {
            let (xr, xi, yr, yi, pr, pi, tr, ti) = (buffers[2], buffers[3], buffers[4], buffers[5], buffers[6], buffers[7], buffers[8], buffers[9])
            transform(x, count: block, real: xr, imaginary: xi)
            transform(y, count: block, real: yr, imaginary: yi)
            var X = DSPDoubleSplitComplex(realp: xr, imagp: xi), Y = DSPDoubleSplitComplex(realp: yr, imagp: yi)
            var P = DSPDoubleSplitComplex(realp: pr, imagp: pi)
            var scale = 1 / Double(size)
            vDSP_zvmulD(&X, 1, &Y, 1, &P, 1, vDSP_Length(size), -1)   // conj(X)·Y
            vDSP_DFT_ExecuteD(inverse, pr, pi, tr, ti)
            vDSP_vsmulD(tr, 1, &scale, cross, 1, vDSP_Length(lags))
            guard wantAuto else { return }
            vDSP_zvmagsD(&X, 1, pr, 1, vDSP_Length(size))
            vDSP_DFT_ExecuteD(inverse, pr, zero, tr, ti)
            vDSP_vsmulD(tr, 1, &scale, auto, 1, vDSP_Length(taps))
        }

        /// Fills `estimate` with the echo `filter` predicts for the block at `blockStart`:
        /// estimate[n] = Σ filter[k]·reference[blockStart + n − first − k], the reference being zero before its start.
        func predict(reference: UnsafePointer<Float>, total: Int, blockStart: Int, first: Int, filter: [Double]) {
            let (sr, si, hr, hi, pr, pi, tr, ti) = (buffers[2], buffers[3], buffers[4], buffers[5], buffers[6], buffers[7], buffers[8], buffers[9])
            // The stretch of reference the block's echo is made from: taps − 1 samples of history, then the block.
            let length = block + taps - 1
            let from = blockStart - first - (taps - 1)
            let skip = Swift.max(0, -from)
            vDSP_vclrD(input, 1, vDSP_Length(size))
            if skip < length { vDSP_vspdp(reference + from + skip, 1, input + skip, 1, vDSP_Length(Swift.min(length - skip, total - (from + skip)))) }
            vDSP_DFT_ExecuteD(forward, input, zero, sr, si)
            filter.withUnsafeBufferPointer { transform($0.baseAddress!, count: taps, real: hr, imaginary: hi) }
            var S = DSPDoubleSplitComplex(realp: sr, imagp: si), H = DSPDoubleSplitComplex(realp: hr, imagp: hi)
            var P = DSPDoubleSplitComplex(realp: pr, imagp: pi)
            var scale = 1 / Double(size)
            vDSP_zvmulD(&S, 1, &H, 1, &P, 1, vDSP_Length(size), 1)
            vDSP_DFT_ExecuteD(inverse, pr, pi, tr, ti)
            vDSP_vsmulD(tr + (taps - 1), 1, &scale, estimate, 1, vDSP_Length(block))
        }
    }
}
