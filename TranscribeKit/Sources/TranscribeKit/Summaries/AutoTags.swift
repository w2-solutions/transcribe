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

    /// After a job wrote a recording's ready summary: tags (`suggestTags`), then a space (`suggestSpace`), then the tags'
    /// descriptions and sections, with the model for tags and spaces. Automatically only after the first ready summary
    /// (each step by its own switch); after a Redo's summary every step runs (`redo-pass.md`). That model is made only
    /// when a step asks, once for all: with nothing to ask, no Claude provider is made and nothing is sent. Each step
    /// shows on the recording's pass (`AIPass`) while it runs.
    func afterFirstSummary(_ summary: RecordingSummary, job: Job, generator: any TextGenerating, token: Int,
                           firstReady: Bool, redo: Bool = false) async {
        var made: (any TextGenerating)?
        let small: @MainActor () -> any TextGenerating = { [unowned self] in
            if let made { return made }
            let g = smallJobsGenerator(summaryGenerator: generator)
            made = g
            return g
        }
        let id = job.id
        if redo {
            mark(id, .summary, .done(changed: true))
        } else if firstReady, job.shared == nil {
            passes[id] = AIPass(byHand: false)
            revision += 1
        }
        await suggestTags(after: summary, job: job, generator: small, token: token, firstReady: firstReady, redo: redo)
        await suggestSpace(after: summary, job: job, generator: small, token: token, firstReady: firstReady, redo: redo)
        // V13 (`tag-sections.md`): with the tags and space now set, refresh their descriptions.
        await describeTags(after: job, generator: small, token: token, firstReady: firstReady, redo: redo)
        await findSections(after: job, token: token, firstReady: firstReady, redo: redo)
        if passes[id] != nil { endPass(id, summaryMade: true) }
    }

    /// The step's end state from a call that threw: a cancel is a failure of the pass too (nothing was written).
    private func failedStep(_ id: UUID, _ step: AIPass.Step) { mark(id, step, .failed) }

    /// After a job wrote a recording's first ready summary (`execute`): asks the model for up to two of the
    /// user's existing tags and adds them, when `AutoTagRule.asks` allows it (`auto-tags.md`). One short call through
    /// the job's gate, so it waits and is cancelled as any of the job's calls; any failure, refusal or cancel just leaves
    /// the recording untagged (it is never tried again: the summary is no longer the first). The model gets the summary's
    /// text and the tag titles only. Logs say how many tags were added, never which.
    ///
    /// In a Redo (`redo`): asked whatever the switch, the summary or the tags it has, and the picks replace its tags
    /// (Undo puts them back); an answer naming no listed tag leaves them as they are.
    func suggestTags(after summary: RecordingSummary, job: Job, generator: @MainActor () -> any TextGenerating,
                     token: Int, firstReady: Bool, redo: Bool = false) async {
        let id = job.id
        let choices: [AutoTagChoice]
        if redo {
            choices = job.shared == nil ? ((try? store.autoTagChoices()) ?? []) : []
            guard !choices.isEmpty else { mark(id, .tags, .skipped); return }
        } else {
            let hasTags = (try? store.recordingHasTags(id)) ?? true
            choices = hasTags ? [] : ((try? store.autoTagChoices()) ?? [])
            let facts = AutoTagRule.Facts(switchOn: settings.suggestTags, firstReadySummary: firstReady,
                                          sharedCopy: job.shared != nil, recordingHasTags: hasTags,
                                          choices: choices.count)
            guard AutoTagRule.asks(facts) else { mark(id, .tags, .skipped); return }
        }
        // The summary is written: the section shows it as ready, not as still being made, while this call runs.
        tagging = id
        mark(id, .tags, .running)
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
            failedStep(id, .tags)
            return
        }
        guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled, redo || settings.suggestTags else {
            failedStep(id, .tags)
            return
        }
        let picked = AutoTagRule.ids(of: names, in: choices)
        do {
            if redo {
                if let change = try store.replaceTagsByRedo(picked, recordingID: id) {
                    let titles = picked.filter(change.after.contains).compactMap { p in choices.first { $0.id == p }?.title }
                    noteRedoTags(id, before: change.before, after: change.after, titles: titles)
                    mark(id, .tags, .done(changed: true))
                    log.notice("redo \(id, privacy: .public): \(change.after.count, privacy: .public) tags set")
                } else {
                    mark(id, .tags, .done(changed: false))
                }
            } else {
                let added = try store.applyAutoTags(picked, toRecording: id)
                mark(id, .tags, .done(changed: !added.isEmpty))
                log.notice("summary \(id, privacy: .public): \(added.count, privacy: .public) tags added")
            }
        } catch {
            log.error("summary \(id, privacy: .public): adding tags failed")
            failedStep(id, .tags)
        }
    }

    /// After the first ready summary of a recording made on this device that no rule filed and nobody put in a space:
    /// asks the model for one of the user's spaces (`claude-summaries.md` "Tags and spaces"). Same gate and failure
    /// rules as tags; the model gets the summary's text and the space names only. Logs say whether a space was set,
    /// never which.
    ///
    /// In a Redo (`redo`): any library recording, whatever its space or the switch. The person rule comes first (as
    /// Sort Into Spaces uses it), else the model; the pick moves it even from a space set by hand (Undo puts it back),
    /// and no pick leaves it where it is.
    func suggestSpace(after summary: RecordingSummary, job: Job, generator: @MainActor () -> any TextGenerating,
                      token: Int, firstReady: Bool, redo: Bool = false) async {
        let id = job.id
        if redo {
            await redoSpace(after: summary, job: job, generator: generator, token: token)
            return
        }
        guard settings.suggestSpace, firstReady, job.shared == nil else { mark(id, .space, .skipped); return }
        let spaces = (try? store.spaceSuggestionChoices(recordingID: id)) ?? []
        guard !spaces.isEmpty else { mark(id, .space, .skipped); return }
        tagging = id
        mark(id, .space, .running)
        defer {
            tagging = nil
            revision += 1
        }
        let name: String?
        do {
            try await gate(token: token, byHand: job.how == .asked)
            name = try await askSpace(summary: summary, spaces: spaces, generator: generator())
        } catch {
            log.notice("summary \(id, privacy: .public): no space (\(LanguageError(error).logName, privacy: .public))")
            failedStep(id, .space)
            return
        }
        guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled, settings.suggestSpace else {
            failedStep(id, .space)
            return
        }
        guard let name, let space = spaces.first(where: { $0.name == name }) else {
            mark(id, .space, .done(changed: false))
            return
        }
        do {
            let set = try store.applySuggestedSpace(space.id, toRecording: id)
            mark(id, .space, .done(changed: set))
            log.notice("summary \(id, privacy: .public): space \(set ? "set" : "unchanged", privacy: .public)")
        } catch {
            log.error("summary \(id, privacy: .public): setting a space failed")
            failedStep(id, .space)
        }
    }

    /// The model's pick of one of `spaces` for the summary, with the spaces' descriptions.
    private func askSpace(summary: RecordingSummary, spaces: [SpaceItem],
                          generator: any TextGenerating) async throws -> String? {
        let about = (try? store.tagDescriptions(Set(spaces.map(\.id)))) ?? [:]
        var byName: [String: String] = [:]
        for s in spaces { if let d = about[s.id] { byName[s.name] = d } }
        return try await SpaceSuggester.suggest(summary: summary, spaceNames: spaces.map(\.name),
                                                descriptions: byName, generator: generator)
    }

    /// A Redo's space step.
    private func redoSpace(after summary: RecordingSummary, job: Job, generator: @MainActor () -> any TextGenerating,
                           token: Int) async {
        let id = job.id
        guard job.shared == nil, let input = try? store.redoSpaceInput(id), !input.spaces.isEmpty else {
            mark(id, .space, .skipped)
            return
        }
        tagging = id
        mark(id, .space, .running)
        defer {
            tagging = nil
            revision += 1
        }
        var picked = SpaceSort.byPeople(input.recording, spaces: input.spaces, people: [])?.space
        if picked == nil {
            do {
                try await gate(token: token, byHand: true)
                let name = try await askSpace(summary: summary, spaces: input.spaces, generator: generator())
                picked = name.flatMap { n in input.spaces.first { $0.name == n }?.id }
            } catch {
                log.notice("redo \(id, privacy: .public): no space (\(LanguageError(error).logName, privacy: .public))")
                failedStep(id, .space)
                return
            }
            guard current?.token == token, cancelReason(token) == nil, !Task.isCancelled else {
                failedStep(id, .space)
                return
            }
        }
        guard let picked, let space = input.spaces.first(where: { $0.id == picked }) else {
            mark(id, .space, .done(changed: false))
            return
        }
        do {
            if let before = try store.moveByRedo(to: space.id, recordingID: id) {
                noteRedoSpace(id, before: before, after: space.id, name: space.name)
                mark(id, .space, .done(changed: true))
                log.notice("redo \(id, privacy: .public): space moved")
            } else {
                mark(id, .space, .done(changed: false))
            }
        } catch {
            log.error("redo \(id, privacy: .public): moving to a space failed")
            failedStep(id, .space)
        }
    }
}
