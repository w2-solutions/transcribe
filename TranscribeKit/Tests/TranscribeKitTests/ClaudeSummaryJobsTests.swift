import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Summaries with the user's own Claude key (`claude-summaries.md`), over `FakeHostedModelSource` (no network): a
/// Claude model added from Add Model is a row of every device, makes the summary when it is the first ready row and
/// says so; Haiku (or the model picked in Settings) does the tags and the space; a recipient's own summary of a shared
/// copy may come from Claude; a refused key stops its rows.
@Suite("Summary jobs with Claude", .serialized)
@MainActor
struct ClaudeSummaryJobsTests {
    static let opus = ClaudeModels.key("claude-opus-5-5")
    static let key = "sk-ant-api03-0123456789abcdefghij"

    /// A Mac with a Claude key and Apple's model, Claude Opus 5.5 added and moved to the top.
    static func app(key: String? = Self.key, opusFirst: Bool = true) async throws
    -> (SummaryApp, FakeHostedModelSource, FakeLanguageProvider) {
        let onDevice = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
        let hosted = FakeHostedModelSource(key: key)
        let s = try SummaryApp(provider: onDevice, hostedModelSource: hosted)
        await s.launch()
        s.app.settings.autoSummaries = false
        #expect(s.ranking.addClaude(model: "claude-opus-5-5") == .saved)
        if opusFirst { #expect(s.ranking.moveToTop(s.row(Self.opus)) == .saved) }
        return (s, hosted, onDevice)
    }

    // MARK: The list

    @Test func addingAClaudeModelMakesItARowOfThisDeviceAndChoosesIt() async throws {
        let (s, hosted, _) = try await Self.app(opusFirst: false)
        defer { s.cleanUp() }
        #expect(s.ranking.effective.rows.map(\.ref.key) == [.apple, Self.opus])
        #expect(hosted.chosen == [Self.opus])
        // Added again: nothing changes.
        #expect(s.ranking.addClaude(model: "claude-opus-5-5") == .saved)
        #expect(s.ranking.effective.rows.filter { $0.ref.key == Self.opus }.count == 1)
        // Removed: no longer chosen, and offered again.
        #expect(s.ranking.remove(s.row(Self.opus)) == .saved)
        #expect(hosted.chosen.isEmpty)
    }

    @Test func addModelOffersTheKeyFirstThenTheModels() async throws {
        let onDevice = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
        let hosted = FakeHostedModelSource()
        let s = try SummaryApp(provider: onDevice, hostedModelSource: hosted)
        defer { s.cleanUp() }
        await s.launch()
        var model = s.ranking.presentation(opener: nil)
        #expect(model.claude == [.claudeKey(title: SummaryCopy.claudeAddKey)])
        #expect(model.claudeKey?.hasKey == false)
        try await hosted.saveKey(Self.key)
        model = s.ranking.presentation(opener: nil)
        #expect(model.claude.map(\.id).count == ClaudeModels.known.count)
        #expect(model.claudeKey?.hasKey == true)
        s.ranking.addClaude(model: "claude-sonnet-5-5")
        model = s.ranking.presentation(opener: nil)
        #expect(!model.claude.contains { if case .claude(let m, _) = $0 { m == "claude-sonnet-5-5" } else { false } },
                "a model in the list is not offered again")
    }

    /// A Claude model is one row for all devices (Liam, 2026-12-18): a device that joins after another device added
    /// it gets its own row of it, in the group's place, by itself once the list can be edited; Settings shows one row
    /// "on all your devices"; removing it removes every device's row, and it is not added back by itself.
    @Test func aDeviceThatJoinsLaterGetsTheClaudeRowInItsPlace() async throws {
        let onDevice = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
        let hosted = FakeHostedModelSource(key: Self.key)
        let s = try SummaryApp(provider: onDevice, hostedModelSource: hosted)
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let selfID = try #require(s.store.deviceRecordID)

        // Another Mac, already in the account's zone, whose list puts Claude Opus 5.5 first.
        let otherID = UUID()
        let other = LibraryDevice(id: otherID, kind: CaptureChannel.mac, appVersion: "0.15.0", summarizerRaw: "ready",
                                  now: s.clock.date)
        let secs = Int64(s.clock.date.timeIntervalSince1970)
        other.modelsData = ModelRowCodec.encode(DeviceReport(auto: true, name: "MacBook Pro", rows: [
            .init(k: Self.opus.raw, s: RowStatus.ready.rawValue, f: secs, p: "remoteAPI", m: "claude-opus-5-5"),
            .init(k: ModelKey.apple.raw, s: RowStatus.ready.rawValue, f: secs, p: "apple", m: "apple.core3"),
        ]))
        let order = [RowRef(device: otherID, key: Self.opus), RowRef(device: otherID, key: .apple),
                     RowRef(device: selfID, key: .apple)]
        other.choicesData = ModelRowCodec.encode(SharedChoices(list: .init(rev: 5, by: otherID,
                                                                           rows: order.map(\.string), waitMin: 0)))
        other.choicesAccount = "account"
        s.context.insert(other)
        let state = SyncRecordState(recordName: SyncRecordID(type: .device, entityID: otherID).recordName, type: .device,
                                    entityID: otherID, now: s.clock.date)
        state.systemFields = Data([1])
        s.context.insert(state)
        try s.context.save()
        s.app.heartbeat.sync = { HeartbeatSyncState(syncOn: true, account: "account", listReady: true) }
        s.ranking.refresh()

        let mine = RowRef(device: selfID, key: Self.opus)
        #expect(s.ranking.effective.rows.map(\.ref).prefix(2) == [RowRef(device: otherID, key: Self.opus), mine])
        #expect(hosted.chosen == [Self.opus])
        let p = s.ranking.presentation(opener: nil)
        #expect(p.rows.filter { $0.model == "Claude Opus 5.5" }.count == 1)
        #expect(p.rows.first?.subtitle.hasPrefix("on all your devices") == true, "\(p.rows.map(\.subtitle))")
        #expect(p.rows.first?.ref == mine)

        // Removed from here: gone on both devices, and not joined again.
        #expect(s.ranking.remove(mine) == .saved)
        s.ranking.refresh()
        #expect(!s.ranking.effective.rows.contains { $0.ref.key == Self.opus })
        #expect(hosted.chosen.isEmpty)
    }

    // MARK: Summaries

    @Test func theTopClaudeRowMakesTheSummaryAndSaysSo() async throws {
        let (s, hosted, onDevice) = try await Self.app()
        defer { s.cleanUp() }
        let id = try s.record()
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        guard case .ready(let summary) = try s.stored(id) else {
            Issue.record("no ready summary: \(s.diagnostics())")
            return
        }
        #expect(summary.by.provider == LanguageProviderKind.remoteAPI.rawValue)
        #expect(summary.by.model == "claude-opus-5-5")
        #expect(DeviceCopy.madeByModel(summary.by) == "Claude Opus 5.5")
        #expect(await hosted.fakeProvider(model: "claude-opus-5-5")?.textGenerator.requests.isEmpty == false)
        #expect(await onDevice.textGenerator.requests.isEmpty, "Apple's model was not used")
        #expect(SummaryModelMenu.made(s.row(Self.opus), by: summary.by))
    }

    @Test func aRefusedKeyPassesToTheNextRow() async throws {
        let (s, hosted, onDevice) = try await Self.app()
        defer { s.cleanUp() }
        hosted.setState(.rejected)
        let id = try s.record()
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        guard case .ready(let summary) = try s.stored(id) else {
            Issue.record("no ready summary: \(s.diagnostics())")
            return
        }
        #expect(summary.by.provider == onDevice.kind.rawValue)
        let row = try #require(s.ranking.presentation(opener: nil).rows.first { $0.ref == s.row(Self.opus) })
        #expect(row.subtitle.contains(SummaryCopy.claudeKeyRejectedShort), "\(row.subtitle)")
    }

    // MARK: Tags and spaces

    @Test func haikuDoesTheTagsByItself() async throws {
        let (s, hosted, _) = try await Self.app()
        defer { s.cleanUp() }
        let conversation = try s.store.createTag(name: "Conversation", emoji: nil)
        let id = try s.record()
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(try s.recording(id).tagIDSet == [conversation])
        let haiku = try #require(hosted.fakeProvider(model: ClaudeModels.smallJobsDefault))
        #expect(await haiku.textGenerator.requests.map(\.purpose) == [.tags])
        let opus = try #require(hosted.fakeProvider(model: "claude-opus-5-5"))
        #expect(await !opus.textGenerator.requests.contains { $0.purpose == .tags })
    }

    @Test func sameAsSummariesKeepsTagsOnTheSummarysModel() async throws {
        let (s, hosted, _) = try await Self.app()
        defer { s.cleanUp() }
        s.app.settings.smallJobsModel = AppSettings.smallJobsSame
        _ = try s.store.createTag(name: "Conversation", emoji: nil)
        _ = try s.record()
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(hosted.fakeProvider(model: ClaudeModels.smallJobsDefault) == nil)
        let opus = try #require(hosted.fakeProvider(model: "claude-opus-5-5"))
        #expect(await opus.textGenerator.requests.contains { $0.purpose == .tags })
    }

    @Test func withoutAKeyTagsStayOnTheSummarysModel() async throws {
        let onDevice = FakeLanguageProvider(generator: ScriptedTextGenerator(contextSize: 8192))
        let hosted = FakeHostedModelSource()
        let s = try SummaryApp(provider: onDevice, hostedModelSource: hosted)
        defer { s.cleanUp() }
        await s.launch()
        s.app.settings.autoSummaries = false
        let conversation = try s.store.createTag(name: "Conversation", emoji: nil)
        let id = try s.record()
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(try s.recording(id).tagIDSet == [conversation])
        #expect(await onDevice.textGenerator.requests.contains { $0.purpose == .tags })
    }

    /// Writes an audio file for the recording, so the store counts it as made on this device.
    static func madeHere(_ s: SummaryApp, _ id: UUID) throws {
        let url = s.app.paths.audioURL(fileName: try s.recording(id).audioFileName)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0]).write(to: url)
    }

    @Test func aSpaceIsSuggestedOnlyWhenNoneIsSet() async throws {
        let (s, _, _) = try await Self.app()
        defer { s.cleanUp() }
        let conversation = try s.store.createSpace(name: "Conversation")
        let garden = try s.store.createSpace(name: "Garden")
        let free = try s.record()
        try Self.madeHere(s, free)
        let byHand = try s.record(ago: 30)
        try Self.madeHere(s, byHand)
        try s.store.setSpace(garden, for: byHand, byHand: true)
        let elsewhere = try s.record(other: true, ago: 90)
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(try s.recording(free).spaceID == conversation)
        #expect(try s.recording(free).isSpaceSetByHand == false, "a later rule may still move it")
        #expect(try s.recording(byHand).spaceID == garden, "a space set by hand wins")
        #expect(try s.recording(elsewhere).spaceID == nil, "only for recordings made here")
    }

    @Test func suggestASpaceOffAsksNothing() async throws {
        let (s, hosted, _) = try await Self.app()
        defer { s.cleanUp() }
        s.app.settings.suggestSpace = false
        _ = try s.store.createSpace(name: "Conversation")
        let id = try s.record()
        try Self.madeHere(s, id)
        s.app.settings.autoSummaries = true
        await s.jobs.drain()
        #expect(try s.recording(id).spaceID == nil)
        #expect(hosted.fakeProvider(model: ClaudeModels.smallJobsDefault) == nil)
    }

    // MARK: Settings

    @Test func theNewSettingsDefaultOnAndAutomatic() throws {
        let s = try SummaryApp()
        defer { s.cleanUp() }
        #expect(s.app.settings.suggestSpace)
        #expect(s.app.settings.smallJobsModel == AppSettings.smallJobsAuto)
        #expect(SummaryCopy.smallJobsValue(AppSettings.smallJobsAuto, hasKey: true).isEmpty == false)
        #expect(SummaryCopy.smallJobsValue("claude-sonnet-5-5", hasKey: true) == "Claude Sonnet 5.5")
    }
}

/// Picking a space from the answer of the model for tags and spaces.
@Suite("Space suggester")
struct SpaceSuggesterTests {
    @Test func theAnswerNamesOneListedSpaceOrNone() {
        let names = ["Work", "Family", "Health"]
        #expect(SpaceSuggester.pick("Family", from: names) == "Family")
        #expect(SpaceSuggester.pick("family\n", from: names) == "Family")
        #expect(SpaceSuggester.pick(TagSuggester.noneAnswer, from: names) == nil)
        #expect(SpaceSuggester.pick("Holidays", from: names) == nil)
    }

    @Test func thePromptListsTheSpacesBeforeTheSummary() {
        let prompt = SpaceSuggester.prompt(summary: "We booked the hall.", spaceNames: ["Work", "Family"])
        #expect(prompt == "Spaces:\n- Work\n- Family\n\nSummary:\nWe booked the hall.")
        let request = SpaceSuggester.request(summary: "s", spaceNames: ["Work"])
        #expect(request.purpose == .tags)
        #expect(request.maxResponseTokens == SpaceSuggester.responseTokens)
    }

    @Test func theFakeAnswersASpaceRequest() {
        let prompt = SpaceSuggester.prompt(summary: "Conversation summary about the garden.",
                                           spaceNames: ["Work", "Garden"])
        #expect(ScriptedTextGenerator.tagsNamed(in: prompt) == ["Garden"])
    }
}
