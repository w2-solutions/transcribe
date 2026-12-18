import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Redo Summary, Tags and Space and the AI pass (`redo-pass.md`, Liam 2026-12-18, "Replace, with Undo"). The fake picks
/// the listed names the summary uses as whole words, and its summary's title is "Conversation summary", so a tag named
/// "Conversation" and a space named "Summary" are picked, and "Garden" is not.
@Suite("Redo summary, tags and space", .serialized)
@MainActor
struct RedoPassTests {
    // MARK: The pass, pure

    @Test func anAutomaticPassStartsAfterItsSummaryAndShowsOnlyStepsThatRun() {
        var pass = AIPass(byHand: false)
        #expect(pass[.summary] == .done(changed: true))
        #expect(pass.shownSteps == [.tags, .space, .descriptions, .sections])
        pass.set(.tags, .skipped)
        pass.set(.space, .running)
        #expect(pass.current == .space)
        #expect(pass.shownSteps == [.space, .descriptions, .sections])
        #expect(pass.isShown && !pass.isFinished)
        pass.set(.space, .done(changed: true))
        pass.set(.descriptions, .skipped)
        pass.set(.sections, .failed)
        #expect(pass.isFinished && !pass.isShown && pass.current == nil)
    }

    @Test func anAutomaticPassWithEveryStepSkippedShowsNothing() {
        var pass = AIPass(byHand: false)
        for step in [AIPass.Step.tags, .space, .descriptions, .sections] { pass.set(step, .skipped) }
        #expect(pass.shownSteps.isEmpty && !pass.isShown)
    }

    @Test func aPassByHandShowsEveryStep() {
        let pass = AIPass(byHand: true)
        #expect(pass.shownSteps == AIPass.Step.allCases)
        #expect(pass[.summary] == .waiting && pass.isShown)
    }

    @Test func theResultLineSaysWhatChanged() {
        let id = UUID()
        var undo = RedoUndo(recordingID: id)
        #expect(AIPassCopy.result(RedoResult(summaryMade: true, undo: undo))
                == "Summary made again · Tags and space unchanged")
        #expect(AIPassCopy.result(RedoResult(summaryMade: false, undo: undo))
                == "Couldn't make the summary again · Tags and space unchanged")
        #expect(!RedoResult(summaryMade: true, undo: undo).canUndo)
        undo.tagsBefore = []
        undo.tagsAfter = [UUID()]
        let r = RedoResult(tagTitles: ["Work", "Ideas"], spaceName: "Clients", summaryMade: true, undo: undo)
        #expect(AIPassCopy.result(r) == "Tagged Work, Ideas · Moved to Clients")
        #expect(r.canUndo)
        #expect(AIPassCopy.running(.tags) == "Picking tags…")
    }

    // MARK: The jobs

    /// A launched `SummaryApp` with "Conversation" and "Garden" tags and "Summary" and "Garden" spaces, and one recording
    /// tagged Garden and put in the Garden space by hand, whose first summary is written.
    func app(provider: FakeLanguageProvider? = nil) async throws
    -> (s: SummaryApp, id: UUID, conversation: UUID, garden: UUID, summarySpace: UUID, gardenSpace: UUID) {
        let s: SummaryApp
        if let provider { s = try SummaryApp(provider: provider) } else { s = try SummaryApp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let conversation = try s.store.createTag(name: "Conversation", emoji: nil)
        let garden = try s.store.createTag(name: "Garden", emoji: nil)
        let summarySpace = try s.store.createSpace(name: "Summary")
        let gardenSpace = try s.store.createSpace(name: "Garden plot")
        let id = try s.record()
        try s.store.setTags(recordingID: id, tagIDs: [garden])
        try s.store.setSpace(gardenSpace, for: id, byHand: true)
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(try s.stored(id).summary != nil)
        #expect(try s.recording(id).tagIDSet == [garden], "tagged by the user: the first pass adds nothing")
        #expect(try s.recording(id).spaceID == gardenSpace)
        return (s, id, conversation, garden, summarySpace, gardenSpace)
    }

    @Test func redoReplacesTagsAndASpaceSetByHandAndUndoPutsThemBack() async throws {
        let f = try await app()
        let s = f.s
        defer { s.cleanUp() }
        let requests = await s.generator.requests.count
        let recording = try s.recording(f.id)
        #expect(s.jobs.offersRedo(recording))
        s.jobs.redoAll(f.id)
        #expect(s.jobs.passes[f.id]?.byHand == true)
        #expect(s.jobs.passes[f.id]?[.summary] == .waiting, "waits in line until its job starts")
        #expect(s.jobs.passes[f.id]?.current == nil)
        #expect(!s.jobs.offersRedo(recording), "not offered again while it runs")
        await s.jobs.drain()
        #expect(await s.generator.requests.count > requests, "the summary was made again")
        #expect(s.jobs.passes[f.id] == nil)
        #expect(try s.recording(f.id).tagIDSet == [f.conversation], "the model's pick replaced the user's tag")
        #expect(try s.recording(f.id).spaceID == f.summarySpace, "moved even from a space set by hand")
        #expect(try s.recording(f.id).isSpaceSetByHand == false)
        let result = try #require(s.jobs.redoResults[f.id])
        #expect(result.summaryMade)
        #expect(result.tagTitles == ["Conversation"])
        #expect(result.spaceName == "Summary")
        #expect(result.canUndo)
        #expect(AIPassCopy.result(result) == "Tagged Conversation · Moved to Summary")

        #expect(s.jobs.undoRedo(f.id))
        #expect(try s.recording(f.id).tagIDSet == [f.garden])
        #expect(try s.recording(f.id).spaceID == f.gardenSpace)
        #expect(try s.recording(f.id).isSpaceSetByHand, "the by-hand mark comes back too")
        #expect(s.jobs.redoResults[f.id] == nil)
        #expect(!s.jobs.undoRedo(f.id), "only once")
    }

    @Test func undoLeavesAloneWhatTheUserChangedSince() async throws {
        let f = try await app()
        let s = f.s
        defer { s.cleanUp() }
        s.jobs.redoAll(f.id)
        await s.jobs.drain()
        // The user moves it by hand after the redo: Undo puts the tags back but not the space.
        try s.store.setSpace(f.gardenSpace, for: f.id, byHand: true)
        let other = try s.store.createSpace(name: "Elsewhere")
        try s.store.setSpace(other, for: f.id, byHand: true)
        #expect(s.jobs.undoRedo(f.id))
        #expect(try s.recording(f.id).tagIDSet == [f.garden])
        #expect(try s.recording(f.id).spaceID == other)
    }

    @Test func redoRunsWhateverTheSwitchesSay() async throws {
        let f = try await app()
        let s = f.s
        defer { s.cleanUp() }
        s.app.settings.suggestTags = false
        s.app.settings.suggestSpace = false
        s.app.settings.describeTags = false
        s.app.settings.findSections = false
        s.jobs.redoAll(f.id)
        await s.jobs.drain()
        #expect(try s.recording(f.id).tagIDSet == [f.conversation])
        #expect(try s.recording(f.id).spaceID == f.summarySpace)
    }

    @Test func anAnswerNamingNoTagLeavesTheTagsAsTheyAre() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let garden = try s.store.createTag(name: "Garden", emoji: nil)
        let id = try s.record()
        try s.store.setTags(recordingID: id, tagIDs: [garden])
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        s.jobs.redoAll(id)
        await s.jobs.drain()
        #expect(try s.recording(id).tagIDSet == [garden])
        let result = try #require(s.jobs.redoResults[id])
        #expect(result.summaryMade && result.tagTitles == nil && result.spaceName == nil && !result.canUndo)
        #expect(AIPassCopy.result(result) == "Summary made again · Tags and space unchanged")
    }

    @Test func aSummaryThatFailsEndsThePassAndChangesNothing() async throws {
        let refuse = JobFlag()
        let f = try await app(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                refuse.isOn ? .fail(.refusal) : ScriptedTextGenerator.defaultReply(request)
            })))
        let s = f.s
        defer { s.cleanUp() }
        refuse.set(true)
        s.jobs.redoAll(f.id)
        await s.jobs.drain()
        #expect(s.jobs.passes[f.id] == nil)
        let result = try #require(s.jobs.redoResults[f.id])
        #expect(!result.summaryMade && !result.canUndo)
        #expect(try s.recording(f.id).tagIDSet == [f.garden])
        #expect(try s.recording(f.id).spaceID == f.gardenSpace)
    }

    @Test func theAutomaticPassEndsWithNoResultLine() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let conversation = try s.store.createTag(name: "Conversation", emoji: nil)
        let id = try s.record()
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(try s.recording(id).tagIDSet == [conversation])
        #expect(s.jobs.passes[id] == nil)
        #expect(s.jobs.redoResults[id] == nil)
    }
}
