import Foundation
import TranscribeCore

/// One of the user's tags as the model is offered it (`LibraryStore.autoTagChoices`): its id and its title, the name
/// without the emoji.
public struct AutoTagChoice: Sendable, Equatable {
    public var id: UUID
    public var title: String
    /// The tag's description (V13, `tag-sections.md`), given to the model under its title; nil = none.
    public var description: String?

    public init(id: UUID, title: String, description: String? = nil) {
        self.id = id; self.title = title; self.description = description
    }

    /// Descriptions by title, for `TagSuggester.suggest(descriptions:)`.
    public static func descriptions(_ choices: [AutoTagChoice]) -> [String: String] {
        var out: [String: String] = [:]
        for c in choices { if let d = c.description, out[c.title] == nil { out[c.title] = d } }
        return out
    }
}

/// When a summary just written gets tags suggested (`auto-tags.md`). Pure.
public enum AutoTagRule {
    public struct Facts: Sendable, Equatable {
        /// "Suggest tags" is on on this device (`AppSettings.suggestTags`).
        public var switchOn: Bool
        /// The summary written is the recording's first ready one (none, or only a declined one, before it).
        public var firstReadySummary: Bool
        /// The recipient's own summary of a shared copy (never a recording of the user's library).
        public var sharedCopy: Bool
        /// The recording carries a tag (`LibraryStore.recordingHasTags`).
        public var recordingHasTags: Bool
        /// How many tags the model could pick from (`LibraryStore.autoTagChoices`).
        public var choices: Int

        public init(switchOn: Bool, firstReadySummary: Bool, sharedCopy: Bool, recordingHasTags: Bool, choices: Int) {
            self.switchOn = switchOn; self.firstReadySummary = firstReadySummary; self.sharedCopy = sharedCopy
            self.recordingHasTags = recordingHasTags; self.choices = choices
        }
    }

    /// The model is asked only when every fact allows it: the switch on, the first ready summary of one of the user's
    /// own recordings, no tag on it yet, and at least one tag to pick from (no tags: no request at all).
    public static func asks(_ f: Facts) -> Bool {
        f.switchOn && f.firstReadySummary && !f.sharedCopy && !f.recordingHasTags && f.choices > 0
    }

    /// The ids of the names the model picked (`TagSuggester.pick` returns them as written in the choices' titles), in
    /// the model's order; a name with no choice is dropped.
    public static func ids(of names: [String], in choices: [AutoTagChoice]) -> [UUID] {
        var byTitle: [String: UUID] = [:]
        for choice in choices where byTitle[choice.title] == nil { byTitle[choice.title] = choice.id }
        return names.compactMap { byTitle[$0] }
    }
}

extension SummaryJobs {
    /// The generator for tags and a space after a summary (`claude-summaries.md` "Tags and spaces", Liam 2026-12-18:
    /// Haiku does them, since they need no larger model). `settings.smallJobsModel`: by itself, Claude Haiku 5.5 while a
    /// Claude key is here and accepted, else the summary's own model; "same", always the summary's; a Claude model id,
    /// that model while it can run, else the summary's. The one place a model outside the list may run: a short job on
    /// the summary's own text, with a model the user picked for it in Settings.
    func smallJobsGenerator(summaryGenerator: any TextGenerating) -> any TextGenerating {
        let choice = settings.smallJobsModel
        guard choice != AppSettings.smallJobsSame, let hosted = providers.hosted else { return summaryGenerator }
        let model = choice == AppSettings.smallJobsAuto ? ClaudeModels.smallJobsDefault : choice
        guard let provider = hosted.anyModelProvider(model: model), provider.availability() == .available,
              let generator = try? provider.generator() else { return summaryGenerator }
        return generator
    }

    /// After a job wrote a recording's first ready summary: tags (`suggestTags`), then a space (`suggestSpace`), with
    /// the model for tags and spaces. That model is made only when one of them asks, once for both: with nothing to
    /// ask, no Claude provider is made and nothing is sent.
    func afterFirstSummary(_ summary: RecordingSummary, job: Job, generator: any TextGenerating, token: Int,
                           firstReady: Bool) async {
        var made: (any TextGenerating)?
        let small: @MainActor () -> any TextGenerating = { [unowned self] in
            if let made { return made }
            let g = smallJobsGenerator(summaryGenerator: generator)
            made = g
            return g
        }
        await suggestTags(after: summary, job: job, generator: small, token: token, firstReady: firstReady)
        await suggestSpace(after: summary, job: job, generator: small, token: token, firstReady: firstReady)
        // V13 (`tag-sections.md`): with the tags and space now set, refresh their descriptions.
        await describeTags(after: job, generator: small, token: token, firstReady: firstReady)
        await findSections(after: job, token: token, firstReady: firstReady)
    }

    /// After a job wrote a recording's first ready summary (`execute`): asks the model for up to two of the
    /// user's existing tags and adds them, when `AutoTagRule.asks` allows it (`auto-tags.md`). One short call through
    /// the job's gate, so it waits and is cancelled as any of the job's calls; any failure, refusal or cancel just leaves
    /// the recording untagged (it is never tried again: the summary is no longer the first). The model gets the summary's
    /// text and the tag titles only. Logs say how many tags were added, never which.
    func suggestTags(after summary: RecordingSummary, job: Job, generator: @MainActor () -> any TextGenerating,
                     token: Int, firstReady: Bool) async {
        let id = job.id
        let hasTags = (try? store.recordingHasTags(id)) ?? true
        let choices = hasTags ? [] : ((try? store.autoTagChoices()) ?? [])
        let facts = AutoTagRule.Facts(switchOn: settings.suggestTags, firstReadySummary: firstReady,
                                      sharedCopy: job.shared != nil, recordingHasTags: hasTags, choices: choices.count)
        guard AutoTagRule.asks(facts) else { return }
        // The summary is written: the section shows it as ready, not as still being made, while this call runs.
        tagging = id
        revision += 1
        defer {
            tagging = nil
            revision += 1
        }
        let names: [String]
        do {
            try await gate(token: token, byHand: job.how == .asked)
            names = try await TagSuggester.suggest(summary: summary, tagNames: choices.map(\.title),
                                                   descriptions: AutoTagChoice.descriptions(choices),
                                                   generator: generator())
        } catch {
            log.notice("summary \(id, privacy: .public): no tags (\(LanguageError(error).logName, privacy: .public))")
            return
        }
        guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled, settings.suggestTags else {
            return
        }
        do {
            let added = try store.applyAutoTags(AutoTagRule.ids(of: names, in: choices), toRecording: id)
            log.notice("summary \(id, privacy: .public): \(added.count, privacy: .public) tags added")
        } catch {
            log.error("summary \(id, privacy: .public): adding tags failed")
        }
    }

    /// After the first ready summary of a recording made on this device that no rule filed and nobody put in a space:
    /// asks the model for one of the user's spaces (`claude-summaries.md` "Tags and spaces"). Same gate and failure
    /// rules as tags; the model gets the summary's text and the space names only. Logs say whether a space was set,
    /// never which.
    func suggestSpace(after summary: RecordingSummary, job: Job, generator: @MainActor () -> any TextGenerating,
                      token: Int, firstReady: Bool) async {
        let id = job.id
        guard settings.suggestSpace, firstReady, job.shared == nil else { return }
        let spaces = (try? store.spaceSuggestionChoices(recordingID: id)) ?? []
        guard !spaces.isEmpty else { return }
        tagging = id
        revision += 1
        defer {
            tagging = nil
            revision += 1
        }
        let name: String?
        do {
            try await gate(token: token, byHand: job.how == .asked)
            let about = (try? store.tagDescriptions(Set(spaces.map(\.id)))) ?? [:]
            var byName: [String: String] = [:]
            for s in spaces { if let d = about[s.id] { byName[s.name] = d } }
            name = try await SpaceSuggester.suggest(summary: summary, spaceNames: spaces.map(\.name),
                                                    descriptions: byName, generator: generator())
        } catch {
            log.notice("summary \(id, privacy: .public): no space (\(LanguageError(error).logName, privacy: .public))")
            return
        }
        guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled, settings.suggestSpace,
              let name, let space = spaces.first(where: { $0.name == name }) else { return }
        do {
            let set = try store.applySuggestedSpace(space.id, toRecording: id)
            log.notice("summary \(id, privacy: .public): space \(set ? "set" : "unchanged", privacy: .public)")
        } catch {
            log.error("summary \(id, privacy: .public): setting a space failed")
        }
    }
}
