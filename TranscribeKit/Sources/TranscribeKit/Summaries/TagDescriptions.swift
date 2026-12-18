import Foundation
import TranscribeCore

/// Tag descriptions written by the model for tags and spaces (V13, `tag-sections.md`).
extension SummaryJobs {
    /// The most tags whose description one summary refreshes (the recording's tags, then its space).
    static let describePerSummary = 3

    /// After a recording's first ready summary on this device (`afterFirstSummary`): writes or refreshes the
    /// description of its tags and space when `TagDescriptionPolicy.writes` allows it, through the job's gate. A failure
    /// leaves the description as it was; logs never name a tag.
    /// In a Redo (`redo`) it runs after any summary, still only while the switch is on (descriptions are a setting of
    /// their own, `redo-pass.md`).
    func describeTags(after job: Job, generator: @MainActor () -> any TextGenerating, token: Int,
                      firstReady: Bool, redo: Bool = false) async {
        guard settings.describeTags, firstReady || redo, job.shared == nil else {
            mark(job.id, .descriptions, .skipped)
            return
        }
        let ids = (try? store.describableTags(ofRecording: job.id)) ?? []
        var done = 0
        mark(job.id, .descriptions, .running)
        defer {
            if case .running = passes[job.id]?[.descriptions] {
                mark(job.id, .descriptions, done == 0 ? .skipped : .done(changed: true))
            }
        }
        for tagID in ids where done < Self.describePerSummary {
            guard let input = try? store.describeInput(tagID: tagID),
                  TagDescriptionPolicy.writes(current: input.current, summarised: input.summarised, now: clock.now,
                                              switchOn: settings.describeTags) else { continue }
            done += 1
            let text: String?
            do {
                try await gate(token: token, byHand: job.how == .asked)
                text = try await TagDescriber.describe(tagTitle: input.title, summaries: input.summaries,
                                                       generator: generator())
            } catch {
                log.notice("summary \(job.id, privacy: .public): no tag description (\(LanguageError(error).logName, privacy: .public))")
                mark(job.id, .descriptions, .failed)
                return
            }
            guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled, settings.describeTags,
                  let text else { continue }
            do {
                let wrote = try store.writeTagDescriptionByAI(id: tagID, text: text, basedOn: input.summarised,
                                                              replacingHand: false)
                log.notice("summary \(job.id, privacy: .public): tag description \(wrote ? "written" : "kept", privacy: .public)")
            } catch {
                log.error("summary \(job.id, privacy: .public): writing a tag description failed")
            }
        }
    }

    /// The model for tags and spaces outside a summary job: Claude (as `smallJobsGenerator` picks it) while a key works
    /// here, else the first ready model of this device (`ModelRanking.chatProvider`). nil when none can run.
    func standaloneSmallJobsGenerator() -> (any TextGenerating)? {
        if let (_, provider) = ranking.chatProvider(), let g = try? provider.generator() {
            return smallJobsGenerator(summaryGenerator: g)
        }
        let choice = settings.smallJobsModel
        guard choice != AppSettings.smallJobsSame, let hosted = providers.hosted else { return nil }
        let model = choice == AppSettings.smallJobsAuto ? ClaudeModels.smallJobsDefault : choice
        guard let provider = hosted.anyModelProvider(model: model), provider.availability() == .available else { return nil }
        return try? provider.generator()
    }

    /// Whether Write with AI can run on this device now.
    public var canDescribeTags: Bool { standaloneSmallJobsGenerator() != nil }

    /// Manage Tags' Write with AI: writes the tag's description now from its recordings' summaries, replacing one typed
    /// by hand (the user asked). Returns the outcome for the screen to say.
    public func describeTagNow(_ tagID: UUID) async -> TagDescribeOutcome {
        guard describing == nil else { return .busy }
        guard let input = try? store.describeInput(tagID: tagID) else { return .failed }
        guard !input.summaries.isEmpty else { return .noSummaries }
        guard let generator = standaloneSmallJobsGenerator() else { return .noModel }
        describing = tagID
        defer { describing = nil }
        do {
            guard let text = try await TagDescriber.describe(tagTitle: input.title, summaries: input.summaries,
                                                             generator: generator) else { return .failed }
            return try store.writeTagDescriptionByAI(id: tagID, text: text, basedOn: input.summarised,
                                                     replacingHand: true) ? .written : .failed
        } catch {
            log.notice("tag description by hand failed (\(LanguageError(error).logName, privacy: .public))")
            return .failed
        }
    }
}

/// What Write with AI did.
public enum TagDescribeOutcome: Sendable, Equatable {
    case written, noSummaries, noModel, busy, failed
}
