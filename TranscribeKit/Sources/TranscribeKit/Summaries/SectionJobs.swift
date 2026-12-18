import Foundation
import TranscribeCore

/// Sections found by AI (V13, `tag-sections.md`). Liam (2026-12-18): only with a model whose context holds the whole
/// transcript, from any provider; the first such model of this device's list (in its order) is used.
extension SummaryJobs {
    /// What the finder reads for a recording, or why it can't run.
    private func sectionRequest(_ id: UUID) throws -> (request: GenerationRequest, lines: [SectionFinder.Line],
                                                         choices: [AutoTagChoice])? {
        let lines = try store.sectionLines(recordingID: id)
        guard lines.count >= 2 else { return nil }
        let choices = (try? store.autoTagChoices()) ?? []
        let request = SectionFinder.request(lines: lines, tagNames: choices.map(\.title),
                                            descriptions: AutoTagChoice.descriptions(choices))
        return (request, lines, choices)
    }

    /// The first ready model of this device, in list order, whose context holds `request` (each counted by its own
    /// generator). nil when none does.
    func sectionGenerator(for request: GenerationRequest) async -> (any TextGenerating)? {
        for row in ranking.effective.rows where row.isThisDevice && row.ref.key.isChoosable && row.status == .ready {
            guard let provider = providers.provider(for: row.ref.key), provider.availability() == .available,
                  let generator = try? provider.generator() else { continue }
            if await SectionFinder.fits(request, generator: generator) { return generator }
        }
        return nil
    }

    /// Runs the finder and writes what it found (hand sections kept). nil = no model fits.
    private func runFinder(_ id: UUID, gateToken: Int?, byHand: Bool) async throws -> Int? {
        guard let input = try sectionRequest(id) else { return 0 }
        let (request, lines, choices) = input
        guard let generator = await sectionGenerator(for: request) else { return nil }
        if let gateToken { try await gate(token: gateToken, byHand: byHand) }
        let result = try await generator.generate(request, guard: .standard)
        let found = SectionFinder.parse(result.text, lines: lines, tagNames: choices.map(\.title))
        let sections = found.map { f in
            RecordingSection(start: f.start, title: f.title, tagIDs: AutoTagRule.ids(of: f.tagNames, in: choices),
                             byHand: false)
        }
        try store.applyFoundSections(recordingID: id, found: sections, foundBy: generator.info.modelID)
        return sections.count
    }

    /// After a recording's first ready summary on this device (`afterFirstSummary`): finds its sections when "Find
    /// sections automatically" is on, it is 10 minutes or more, it is the user's own, and the AI never looked at it.
    ///
    /// In a Redo (`redo`, `redo-pass.md`): whatever the switch or an earlier look, replacing the AI's sections (those
    /// made by hand are kept), still only from 10 minutes.
    func findSections(after job: Job, token: Int, firstReady: Bool, redo: Bool = false) async {
        guard redo || (settings.findSections && firstReady), job.shared == nil,
              let r = try? store.recording(job.id), r.duration >= RecordingSections.minAIRecordingSeconds,
              redo || !r.sections.aiDone else {
            mark(job.id, .sections, .skipped)
            return
        }
        mark(job.id, .sections, .running)
        do {
            let count = try await runFinder(job.id, gateToken: token, byHand: job.how == .asked)
            log.notice("summary \(job.id, privacy: .public): \(count.map(String.init) ?? "no model for", privacy: .public) sections")
            mark(job.id, .sections, count == nil ? .skipped : .done(changed: (count ?? 0) > 0))
        } catch {
            log.notice("summary \(job.id, privacy: .public): no sections (\(LanguageError(error).logName, privacy: .public))")
            mark(job.id, .sections, .failed)
        }
    }

    /// The transcript's Find Sections: runs now, replacing the AI's earlier sections (hand ones kept).
    public func findSectionsNow(_ id: UUID) async -> FindSectionsOutcome {
        guard findingSections == nil else { return .busy }
        guard let r = try? store.recording(id) else { return .failed }
        guard r.duration >= RecordingSections.minAIRecordingSeconds else { return .tooShort }
        findingSections = id
        defer { findingSections = nil }
        do {
            guard let count = try await runFinder(id, gateToken: nil, byHand: true) else { return .noModel }
            return count == 0 ? .noneFound : .found(count)
        } catch {
            log.notice("sections by hand failed (\(LanguageError(error).logName, privacy: .public))")
            return .failed
        }
    }
}

public enum FindSectionsOutcome: Sendable, Equatable {
    case found(Int), noneFound, tooShort, noModel, busy, failed
}

public extension SectionCopy {
    static func outcome(_ o: FindSectionsOutcome) -> String? {
        switch o {
        case .found(let n): n == 1 ? "Found 1 section" : "Found \(n) sections"
        case .noneFound: noneFound
        case .tooShort: tooShort
        case .noModel: noModel
        case .busy: nil
        case .failed: failed
        }
    }
}
