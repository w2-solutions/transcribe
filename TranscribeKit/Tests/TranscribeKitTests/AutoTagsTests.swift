import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Automatic tags (`auto-tags.md`): when a recording's first summary is written here, the same model picks up to two of
/// the user's existing tags from the summary, only while the recording has none and "Suggest tags" is on; never for a
/// shared copy, and no request at all without tags. The fake picks the listed names the summary uses as whole words, and
/// its summary's title is "Conversation summary", so a tag named "Conversation" is picked and "Garden" is not.
@Suite("Automatic tags", .serialized)
@MainActor
struct AutoTagsTests {
    // MARK: The rule

    static let yes = AutoTagRule.Facts(switchOn: true, firstReadySummary: true, sharedCopy: false,
                                       recordingHasTags: false, choices: 3)

    @Test func theRuleAsksOnlyWhenEveryFactAllows() {
        #expect(AutoTagRule.asks(Self.yes))
        var f = Self.yes
        f.switchOn = false
        #expect(!AutoTagRule.asks(f), "switch off")
        f = Self.yes
        f.firstReadySummary = false
        #expect(!AutoTagRule.asks(f), "a remake")
        f = Self.yes
        f.sharedCopy = true
        #expect(!AutoTagRule.asks(f), "a shared copy")
        f = Self.yes
        f.recordingHasTags = true
        #expect(!AutoTagRule.asks(f), "already tagged")
        f = Self.yes
        f.choices = 0
        #expect(!AutoTagRule.asks(f), "no tags to pick from")
    }

    @Test func pickedNamesMapToTheirIdsInTheModelsOrder() {
        let a = AutoTagChoice(id: UUID(), title: "Clients")
        let b = AutoTagChoice(id: UUID(), title: "Health")
        #expect(AutoTagRule.ids(of: ["Health", "Clients"], in: [a, b]) == [b.id, a.id])
        #expect(AutoTagRule.ids(of: ["Invented", "Clients"], in: [a, b]) == [a.id])
        #expect(AutoTagRule.ids(of: [], in: [a, b]).isEmpty)
    }

    // MARK: The store

    /// A `SummaryApp` whose jobs make nothing while the test sets up.
    func quiet() throws -> SummaryApp {
        let s = try SummaryApp()
        s.app.settings.autoSummaries = false
        return s
    }

    @Test func theChoicesAreTheTagsTitlesAndNeverASpace() throws {
        let s = try quiet()
        defer { s.cleanUp() }
        let work = try s.store.createTag(name: "Work", emoji: "💼")
        let ideas = try s.store.createTag(name: "Ideas", emoji: nil)
        _ = try s.store.createSpace(name: "Home office")
        let choices = try s.store.autoTagChoices()
        #expect(Set(choices.map(\.id)) == [work, ideas])
        #expect(Set(choices.map(\.title)) == ["Work", "Ideas"], "titles, without the emoji")
    }

    @Test func applyingWritesAtMostTwoRealTagsAndOnlyToAnUntaggedRecording() throws {
        let s = try quiet()
        defer { s.cleanUp() }
        let a = try s.store.createTag(name: "Clients", emoji: nil)
        let b = try s.store.createTag(name: "Health", emoji: nil)
        let c = try s.store.createTag(name: "Ideas", emoji: nil)
        let space = try s.store.createSpace(name: "Home office")
        let id = try s.record()
        try s.store.setSpace(space, for: id, byHand: true)
        #expect(try !s.store.recordingHasTags(id), "a space is not a tag")
        let written = try s.store.applyAutoTags([space, UUID(), a, a, b, c], toRecording: id)
        #expect(written == [a, b], "spaces, unknown ids and repeats are skipped; at most two")
        #expect(try s.recording(id).tagIDSet == [a, b])
        #expect(try s.store.recordingHasTags(id))
        // Tagged now (as by the user): nothing more is written.
        #expect(try s.store.applyAutoTags([c], toRecording: id).isEmpty)
        #expect(try s.recording(id).tagIDSet == [a, b])
        // A tag the user chose wins.
        let other = try s.record(ago: 30)
        try s.store.setTags(recordingID: other, tagIDs: [c])
        #expect(try s.store.applyAutoTags([a], toRecording: other).isEmpty)
        #expect(try s.recording(other).tagIDSet == [c])
    }

    // MARK: The jobs

    func tagRequests(_ s: SummaryApp) async -> [GenerationRequest] {
        await s.generator.requests.filter { $0.purpose == .tags }
    }

    @Test func theFirstSummaryAddsTheTagsTheModelPicks() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let conversation = try s.store.createTag(name: "Conversation", emoji: nil)
        _ = try s.store.createTag(name: "Garden", emoji: nil)
        let id = try s.record()
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        guard case .ready(let made) = try s.stored(id) else { Issue.record("no ready summary"); return }
        #expect(try s.recording(id).tagIDSet == [conversation])
        let asked = await tagRequests(s)
        #expect(asked.count == 1)
        #expect(asked.first?.prompt.contains("- Garden") == true && asked.first?.prompt.contains("- Conversation") == true)
        #expect(s.jobs.tagging == nil)
        #expect(s.jobs.status(of: try s.recording(id)) == .ready(made, update: nil))
        #expect(s.jobs.failures.isEmpty)
    }

    @Test func noTagsNoRequest() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        let id = try s.record()
        await s.jobs.drain()
        #expect(try s.stored(id).summary != nil)
        #expect(await tagRequests(s).isEmpty)
    }

    @Test func switchOffNothingIsAsked() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        s.app.settings.suggestTags = false
        _ = try s.store.createTag(name: "Conversation", emoji: nil)
        let id = try s.record()
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(try s.stored(id).summary != nil)
        #expect(await tagRequests(s).isEmpty)
        #expect(try s.recording(id).tagIDSet.isEmpty)
    }

    @Test func aTaggedRecordingIsNotAsked() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        _ = try s.store.createTag(name: "Conversation", emoji: nil)
        let garden = try s.store.createTag(name: "Garden", emoji: nil)
        let id = try s.record()
        try s.store.setTags(recordingID: id, tagIDs: [garden])
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(try s.stored(id).summary != nil)
        #expect(await tagRequests(s).isEmpty)
        #expect(try s.recording(id).tagIDSet == [garden])
    }

    /// Once only: a remake never asks again, so a tag the user removed is never added back.
    @Test func aRemakeNeverAddsTagsAgain() async throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let conversation = try s.store.createTag(name: "Conversation", emoji: nil)
        let id = try s.record()
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(try s.recording(id).tagIDSet == [conversation])
        try s.store.removeTag(conversation, fromRecording: id)
        try s.rename(id, to: "Karan")
        await s.jobs.drain()
        s.clock.advance(121)
        await s.jobs.drain()
        #expect(s.jobs.jobsRun == 2, "the first summary and one remake")
        #expect(await tagRequests(s).count == 1, "asked once, for the first summary only")
        #expect(try s.recording(id).tagIDSet.isEmpty, "the removed tag stays removed")
    }

    @Test func namesNotInTheListAreDroppedAndAtMostTwoAdded() async throws {
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                request.purpose == .tags ? .text("Invented\n- clients\nHealth, Ideas") : ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let clients = try s.store.createTag(name: "Clients", emoji: nil)
        let health = try s.store.createTag(name: "Health", emoji: nil)
        _ = try s.store.createTag(name: "Ideas", emoji: nil)
        let id = try s.record()
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(try s.recording(id).tagIDSet == [clients, health])
    }

    @Test func aRefusedTagCallLeavesTheSummaryAndNoTags() async throws {
        let s = try SummaryApp(provider: FakeLanguageProvider(generator: ScriptedTextGenerator(
            contextSize: 8192, responder: { request in
                request.purpose == .tags ? .fail(.refusal) : ScriptedTextGenerator.defaultReply(request)
            })))
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        _ = try s.store.createTag(name: "Conversation", emoji: nil)
        let id = try s.record()
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        guard case .ready(let made) = try s.stored(id) else { Issue.record("no ready summary"); return }
        #expect(await tagRequests(s).count == 1)
        #expect(try s.recording(id).tagIDSet.isEmpty)
        #expect(s.jobs.failures.isEmpty, "a tag call that fails is no failure of the summary")
        #expect(s.jobs.status(of: try s.recording(id)) == .ready(made, update: nil))
        // Never tried again.
        s.jobs.pump()
        await s.jobs.drain()
        #expect(await tagRequests(s).count == 1)
    }
}
