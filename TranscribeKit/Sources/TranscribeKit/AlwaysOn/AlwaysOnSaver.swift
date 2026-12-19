import Foundation
import os
import TranscribeCore

/// Why a save made no recording.
public enum AlwaysOnSaveError: Error, Sendable, Equatable {
    /// The span holds less than `AlwaysOnBuffer.minSaveAudio` (3 s) of audio.
    case nothingToSave
    /// Free space for important usage is under the span's bytes plus `AlwaysOnSaver.spaceMargin`. Nothing was written.
    case notEnoughSpace
}

/// The buffer segments a save is reading. Pruning never deletes a pinned segment. Counted, so two saves reading the
/// same segment keep it pinned until both are done.
@MainActor final class AlwaysOnPins {
    private var counts: [String: Int] = [:]

    var names: Set<String> { Set(counts.keys) }

    func pin(_ names: Set<String>) {
        for name in names { counts[name, default: 0] += 1 }
    }

    func unpin(_ names: Set<String>) {
        for name in names {
            guard let n = counts[name] else { continue }
            counts[name] = n > 1 ? n - 1 : nil
        }
    }
}

/// One save of buffer audio as a recording (design §6): plan the span, check the space, write `Audio/<id>.wav` off the
/// main actor, make the row (`source: .alwaysOn`), finish the capture and queue it. From then on it is an ordinary
/// recording: transcribed, separated, matched, synced and readable by Claude like any other.
///
/// The caller rolls the live capture first, so the open segment's audio is in a closed file.
@MainActor
struct AlwaysOnSaver {
    /// Free space a save leaves beyond the span's own bytes.
    static let spaceMargin: Int64 = 300_000_000

    /// Test hooks, in the order a save reaches them.
    enum Step: Sendable, Equatable {
        /// The span is planned and pinned; nothing is written yet.
        case planned
        /// `Audio/<id>.wav` is written; no row exists.
        case written
        /// The row exists (`.capturing`); `finishCapture` has not run.
        case created
    }

    struct Saved: Sendable, Equatable {
        let id: UUID
        let plan: SpanPlan
    }

    let store: any LibraryStoring
    let coordinator: ProcessingCoordinator
    let paths: AppPaths
    let settings: AppSettings
    let conditions: any AlwaysOnConditions
    let pins: AlwaysOnPins
    /// Reads compressed segments (`ao2_…m4a`; the Mac's `ALACSegmentCodec`). Nil where the buffer is WAV only (the
    /// iPhone): a plan with a compressed piece then fails with `SegmentCodecError.noCodec`. Declared before
    /// `checkpoint`, so the memberwise init takes `codec:` before `checkpoint:`.
    var codec: (any SegmentCodec)? = nil
    /// Tests: awaited at each step; a throw there fails the save as a real failure at that point would.
    var checkpoint: (@MainActor (Step) async throws -> Void)?

    static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "alwaysOn")

    /// Saves the buffer's audio inside `[from, to]` as one recording and queues it for processing. `detail` is the
    /// capture's last reported detail (input, session mode); nil gives the built-in microphone on this hardware.
    /// Throws `AlwaysOnSaveError`, or the write or store error (then no file and no row are left behind).
    func save(from: Date, to: Date, detail: CaptureDetail?) async throws -> Saved {
        let dir = paths.alwaysOnDirectory
        let segments = BufferIndex.scan(dir).segments
        guard let plan = SpanPlanner.plan(segments, from: from, to: to) else { throw AlwaysOnSaveError.nothingToSave }
        // Pinned before any await, so a prune on the main actor can never delete what this save reads.
        let names = Set(plan.pieces.map(\.name))
        pins.pin(names)
        defer { pins.unpin(names) }
        try await checkpoint?(.planned)

        try paths.prepare()
        if let free = conditions.freeBytes(at: paths.audioDirectory),
           free < Int64(plan.byteCount) + Self.spaceMargin {
            Self.log.notice("save refused: \(Self.gigabytes(free), privacy: .public) GB free for \(Self.megabytes(plan.byteCount), privacy: .public) MB")
            throw AlwaysOnSaveError.notEnoughSpace
        }

        let id = UUID()
        let fileName = paths.newAudioFileName(for: id)
        let url = paths.audioURL(fileName: fileName)
        var created = false
        do {
            let written = try await Self.writeOffMain(plan, from: dir, to: url, codec: codec)
            try await checkpoint?(.written)
            try store.createRecording(id: id, createdAt: plan.wallStart, audioFileName: fileName, source: .alwaysOn,
                                      captureSources: .microphone)
            created = true
            try await checkpoint?(.created)
            let captured = CapturedAudio(url: url, duration: written.duration, marks: [], peaks: written.peaks,
                                         detail: detail ?? Self.defaultDetail)
            try store.finishCapture(id: id, audio: captured, language: settings.language)
        } catch {
            if created { try? store.discardRecording(id: id) }
            try? FileManager.default.removeItem(at: url)
            Self.log.error("save failed: \(String(describing: type(of: error)), privacy: .public)")
            throw error
        }
        Self.log.info("""
            saved \(Self.megabytes(plan.byteCount), privacy: .public) MB: \(Int(plan.audioSeconds.rounded()), privacy: .public) s \
            of audio, \(Int(plan.missedSeconds.rounded()), privacy: .public) s missed, \(plan.pieces.count, privacy: .public) pieces
            """)
        await coordinator.enqueue(id)
        return Saved(id: id, plan: plan)
    }

    /// Saves `[from, to]` (a chosen span, or everything kept) as one recording per part of at most 3 h of audio
    /// (`SpanPlanner.parts`, as Keep going cuts its parts), oldest first. Space for every part is checked before the
    /// first is written, so a span that cannot fit writes nothing, and every part's segments stay pinned until the last
    /// is saved. A part with under 3 s of audio is skipped. Throws when nothing was saved: `nothingToSave`,
    /// `notEnoughSpace`, or the first part's write or store error. Once a part is saved, a later failure stops there
    /// (logged) and the parts saved so far are returned: they stay, and are what the toast reports.
    func saveParts(from: Date, to: Date, detail: CaptureDetail?) async throws -> [Saved] {
        let segments = BufferIndex.scan(paths.alwaysOnDirectory).segments
        let parts = SpanPlanner.parts(segments, from: from, to: to)
        let plans = parts.compactMap { SpanPlanner.plan(segments, from: $0.start, to: $0.end) }
        guard !plans.isEmpty else { throw AlwaysOnSaveError.nothingToSave }
        // Every part's segments pinned before any await, so a prune cannot take a later part while an earlier one saves.
        let names = Set(plans.flatMap { $0.pieces.map(\.name) })
        pins.pin(names)
        defer { pins.unpin(names) }
        if plans.count > 1 {
            try paths.prepare()
            let bytes = plans.reduce(Int64(0)) { $0 + Int64($1.byteCount) }
            if let free = conditions.freeBytes(at: paths.audioDirectory), free < bytes + Self.spaceMargin {
                Self.log.notice("span save refused: \(Self.gigabytes(free), privacy: .public) GB free for \(plans.count, privacy: .public) parts")
                throw AlwaysOnSaveError.notEnoughSpace
            }
        }
        var saved: [Saved] = []
        for part in parts {
            do {
                saved.append(try await save(from: part.start, to: part.end, detail: detail))
            } catch AlwaysOnSaveError.nothingToSave {
                continue
            } catch {
                guard !saved.isEmpty else { throw error }
                Self.log.error("span save stopped after \(saved.count, privacy: .public) of \(parts.count, privacy: .public) parts")
                return saved
            }
        }
        guard !saved.isEmpty else { throw AlwaysOnSaveError.nothingToSave }
        return saved
    }

    /// The detail of a save whose capture reported none.
    static var defaultDetail: CaptureDetail {
        CaptureDetail(hardwareModel: CaptureChannel.hardwareModel, input: CaptureDetail.Input.builtInMic)
    }

    /// `SpanWriter.write` off the main actor (it copies, and for compressed segments decodes, up to 3 h of PCM).
    @concurrent
    static func writeOffMain(_ plan: SpanPlan, from dir: URL, to url: URL,
                             codec: (any SegmentCodec)? = nil) async throws -> (duration: TimeInterval, peaks: [Float]) {
        try SpanWriter.write(plan, from: dir, to: url, codec: codec)
    }

    static func megabytes(_ bytes: Int) -> String { String(format: "%.1f", Double(bytes) / 1_000_000) }
    static func gigabytes(_ bytes: Int64) -> Int { Int(bytes / 1_000_000_000) }
}
