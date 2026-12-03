import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Writing a summary and the automatic title (`summaries.md` "Writing" and "Titles"): the compare-and-set, the title
/// derived from the summary's JSON, and how it shows beside a typed title.
@Suite("Library store summaries")
@MainActor
struct LibraryStoreSummaryTests {
    static func summary(_ store: LibraryStore, inputs: String, title: String? = "Launch plan",
                        overview: String = "They tested the app.") throws -> RecordingSummary {
        let by = RecordingSummary.Provenance(device: try #require(store.deviceRecordID), channel: store.localChannel,
                                             provider: "apple", model: "apple.core3", inputs: inputs, promptVersion: 1,
                                             madeAt: Seeds.Dates.d, how: .auto)
        return .ready(title: title, overview: overview, keyPoints: ["It works"], method: .structured, by: by)
    }

    /// A finished two-speaker recording with Liam named, and its current inputs hash.
    func ready(_ h: WP3Harness) throws -> (id: UUID, hash: String) {
        let id = try h.readyRecording(turns: SeedContent.conversationB,
                                      drafts: [WP3Docs.draft("S1", 1, clean: 12, vector: nil),
                                               WP3Docs.draft("S2", 2, clean: 8, vector: nil)])
        _ = try h.store.nameSpeaker(recordingID: id, key: "S1", as: .newPerson(name: "Liam"), remember: false)
        return (id, SummaryInputs.make(try h.recording(id)).hash)
    }

    /// What a refused write must leave alone: it writes nothing, so every summary field, the declined-here marker and
    /// the search text are as they were, and nothing is left unsaved.
    struct Snapshot: Equatable {
        let summaryData: Data?
        let autoTitle: String?
        let declinedHere: String?
        let searchText: String

        init(_ r: Recording) {
            summaryData = r.summaryData
            autoTitle = r.autoTitle
            declinedHere = r.summaryDeclinedHere
            searchText = r.searchText
        }
    }

    /// Writes `s` expecting a refusal, and checks that the refusal wrote nothing.
    func expectRefused(_ h: WP3Harness, _ s: RecordingSummary, id: UUID, expected: Data?, inputsHash: String,
                       sourceLocation: SourceLocation = #_sourceLocation) throws {
        let before = Snapshot(try h.recording(id))
        #expect(try !h.store.writeSummary(s, recordingID: id, expected: expected, inputsHash: inputsHash),
                sourceLocation: sourceLocation)
        #expect(Snapshot(try h.recording(id)) == before, sourceLocation: sourceLocation)
        #expect(!h.context.hasChanges, sourceLocation: sourceLocation)
    }

    @Test func compareAndSetDropsALateResult() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let (id, hash) = try ready(h)
        try h.recording(id).summaryDeclinedHere = hash

        // The first job, started with nothing stored, writes; and clears the declined-here marker.
        let first = try Self.summary(h.store, inputs: hash, title: "First")
        #expect(try h.store.writeSummary(first, recordingID: id, expected: nil, inputsHash: hash))
        let stored = try h.recording(id).summaryData
        #expect(RecordingSummary.read(stored) == .ready(first))
        #expect(try h.recording(id).summaryDeclinedHere == nil)

        // A second job that also started with nothing stored is too late: nothing changes, not even a declined-here
        // marker set since (a refused write must never let the planner retry the same hash again).
        try h.recording(id).summaryDeclinedHere = hash
        try h.context.save()
        let late = try Self.summary(h.store, inputs: hash, title: "Second")
        try expectRefused(h, late, id: id, expected: nil, inputsHash: hash)
        #expect(try h.recording(id).summaryData == stored)
        #expect(try h.recording(id).autoTitle == "First")
        #expect(try h.recording(id).summaryDeclinedHere == hash)

        // A summary that arrived by sync while a remake ran wins over the remake's result.
        let arrived = try Self.summary(h.store, inputs: hash, title: "From the Mac").encode()
        try h.recording(id).summaryData = arrived
        try h.context.save()
        try expectRefused(h, late, id: id, expected: stored, inputsHash: hash)
        #expect(try h.recording(id).summaryData == arrived)

        // A remake that read the current bytes replaces them.
        #expect(try h.store.writeSummary(late, recordingID: id, expected: arrived, inputsHash: hash))
        #expect(try h.recording(id).autoTitle == "Second")
        #expect(!h.context.hasChanges)
    }

    @Test func changedInputsRefuseTheWrite() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let (id, hash) = try ready(h)
        let s = try Self.summary(h.store, inputs: hash)
        // An earlier try on this device declined: a refused write leaves the marker as it is.
        try h.recording(id).summaryDeclinedHere = hash
        try h.context.save()

        // Karan is named while the model runs: the result describes old inputs.
        _ = try h.store.nameSpeaker(recordingID: id, key: "S2", as: .newPerson(name: "Karan"), remember: false)
        #expect(SummaryInputs.make(try h.recording(id)).hash != hash)
        try expectRefused(h, s, id: id, expected: nil, inputsHash: hash)
        #expect(try h.recording(id).summaryData == nil && h.recording(id).autoTitle == nil)
        #expect(try h.recording(id).summaryDeclinedHere == hash)

        // A turn moved to another speaker changes the inputs too.
        let named = SummaryInputs.make(try h.recording(id)).hash
        let turn = try #require(try h.recording(id).transcript?.turns.first)
        try h.store.reassignTurn(recordingID: id, turnID: turn.id, to: .speaker("S2"))
        let sNamed = try Self.summary(h.store, inputs: named)
        try expectRefused(h, sNamed, id: id, expected: nil, inputsHash: named)

        // A summary whose own `by.inputs` is not the hash it is written under is refused, even when that hash is the
        // current one: its provenance would name inputs it was not checked against.
        let current = SummaryInputs.make(try h.recording(id)).hash
        try expectRefused(h, s, id: id, expected: nil, inputsHash: current)

        // Made from the current inputs and written under them, it writes.
        let made = try Self.summary(h.store, inputs: current)
        #expect(try h.store.writeSummary(made, recordingID: id, expected: nil, inputsHash: current))
        #expect(try h.recording(id).storedSummary.summary?.by.inputs == current)
        #expect(try h.recording(id).summaryDeclinedHere == nil)
    }

    @Test func theJobsSourceSkipsDecodingOnlyWhileTheValuesAreUnchanged() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let (id, hash) = try ready(h)
        let source = SummaryInputs.source(try h.recording(id))
        #expect(SummaryInputs.make(source).hash == hash)
        // A speaker named since the job read its source: the values differ, so the inputs are hashed again and the
        // write is refused.
        _ = try h.store.nameSpeaker(recordingID: id, key: "S2", as: .newPerson(name: "Karan"), remember: false)
        #expect(SummaryInputs.source(try h.recording(id)) != source)
        let before = Snapshot(try h.recording(id))
        #expect(try !h.store.writeSummary(try Self.summary(h.store, inputs: hash), recordingID: id, expected: nil,
                                          inputsHash: hash, inputsSource: source))
        #expect(Snapshot(try h.recording(id)) == before)
        // The values the job read are the current ones: the write goes ahead.
        let current = SummaryInputs.make(try h.recording(id)).hash
        let now = SummaryInputs.source(try h.recording(id))
        #expect(try h.store.writeSummary(try Self.summary(h.store, inputs: current), recordingID: id, expected: nil,
                                         inputsHash: current, inputsSource: now))
        #expect(try h.recording(id).storedSummary.summary?.by.inputs == current)
    }

    @Test func autoTitleComesFromTheLimitedJSON() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let (id, hash) = try ready(h)
        // A model's title over 60 characters, with a line break and space runs.
        let long = "Planning the public launch of the app\nwith   the beta testers and the marketing team"
        #expect(long.count > RecordingSummary.titleLimit)
        #expect(try h.store.writeSummary(Self.summary(h.store, inputs: hash, title: long), recordingID: id,
                                         expected: nil, inputsHash: hash))
        let r = try h.recording(id)
        let auto = try #require(r.autoTitle)
        // The cached title is the stored JSON's (the one other devices derive from the synced bytes), not the model's.
        #expect(auto == r.storedSummary.summary?.title)
        #expect(auto == RecordingSummary.read(r.summaryData).autoTitle)
        #expect(auto.count <= RecordingSummary.titleLimit)
        #expect(!auto.contains("\n") && !auto.contains("  "))
        #expect(auto.hasPrefix("Planning the public launch of the app with the beta"))
        #expect(r.searchText.hasPrefix(auto.lowercased() + "\n"))
        #expect(!r.searchText.contains("marketing team"))
    }

    @Test func aDeclinedRemakeClearsTheAutoTitle() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let (id, hash) = try ready(h)
        #expect(try h.store.writeSummary(Self.summary(h.store, inputs: hash), recordingID: id, expected: nil, inputsHash: hash))
        let r = try h.recording(id)
        #expect(r.autoTitle == "Launch plan" && r.searchText.contains("launch plan"))

        let by = try #require(r.storedSummary.summary?.by)
        let declined = RecordingSummary.declined(.refused, method: .plainText, by: by)
        #expect(try h.store.writeSummary(declined, recordingID: id, expected: r.summaryData, inputsHash: hash))
        #expect(r.storedSummary == .declined(declined))
        #expect(r.autoTitle == nil && !r.isTitleAuto && r.effectiveTitle == nil)
        #expect(r.displayTitle == DisplayFormat.cardDate(r.createdAt))
        #expect(!r.searchText.contains("launch plan"))

        // A ready remake with no title clears it the same way.
        #expect(try h.store.writeSummary(Self.summary(h.store, inputs: hash), recordingID: id,
                                         expected: r.summaryData, inputsHash: hash))
        #expect(r.autoTitle == "Launch plan")
        #expect(try h.store.writeSummary(Self.summary(h.store, inputs: hash, title: "   "), recordingID: id,
                                         expected: r.summaryData, inputsHash: hash))
        #expect(r.autoTitle == nil && r.storedSummary.summary?.title == nil)
    }

    @Test func autoTitleShowsUntilATitleIsTyped() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let (id, hash) = try ready(h)
        let r = try h.recording(id)
        #expect(r.effectiveTitle == nil && !r.isTitleAuto && r.displayTitle == DisplayFormat.cardDate(r.createdAt))

        try h.store.writeSummary(Self.summary(h.store, inputs: hash), recordingID: id, expected: nil, inputsHash: hash)
        #expect(r.title == nil && r.effectiveTitle == "Launch plan" && r.displayTitle == "Launch plan" && r.isTitleAuto)

        try h.store.rename(id: id, title: "Weekly sync")
        #expect(r.title == "Weekly sync" && r.displayTitle == "Weekly sync" && !r.isTitleAuto)
        #expect(r.autoTitle == "Launch plan")                    // kept, only hidden
        #expect(r.searchText.contains("weekly sync") && !r.searchText.contains("launch plan"))

        // A later summary never changes a typed title.
        try h.store.writeSummary(Self.summary(h.store, inputs: hash, title: "Release notes"), recordingID: id,
                                 expected: r.summaryData, inputsHash: hash)
        #expect(r.displayTitle == "Weekly sync" && r.autoTitle == "Release notes")
    }

    @Test func clearingTheTitleBringsTheAutoTitleBack() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let (id, hash) = try ready(h)
        let r = try h.recording(id)
        try h.store.writeSummary(Self.summary(h.store, inputs: hash), recordingID: id, expected: nil, inputsHash: hash)
        try h.store.rename(id: id, title: "Weekly sync")

        try h.store.rename(id: id, title: "   ")
        #expect(r.title == nil && r.displayTitle == "Launch plan" && r.isTitleAuto)
        #expect(r.searchText.contains("launch plan") && !r.searchText.contains("weekly sync"))
        try h.store.rename(id: id, title: "Weekly sync")
        try h.store.rename(id: id, title: nil)
        #expect(r.title == nil && r.displayTitle == "Launch plan" && r.isTitleAuto)
    }

    @Test func typingTheAutoTitleSetsIt() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let (id, hash) = try ready(h)
        let r = try h.recording(id)
        try h.store.writeSummary(Self.summary(h.store, inputs: hash), recordingID: id, expected: nil, inputsHash: hash)

        // Typing the automatic title's own text makes it the user's title: no store-side special case.
        try h.store.rename(id: id, title: "Launch plan")
        #expect(r.title == "Launch plan" && !r.isTitleAuto)
        // So a remake with another title leaves it as typed.
        try h.store.writeSummary(Self.summary(h.store, inputs: hash, title: "Beta dates"), recordingID: id,
                                 expected: r.summaryData, inputsHash: hash)
        #expect(r.displayTitle == "Launch plan" && r.autoTitle == "Beta dates")
    }

    @Test func autoTitleIsSearchable() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let (id, hash) = try ready(h)
        let other = try h.readyRecording(turns: SeedContent.conversationA, drafts: [])
        let query = LibraryQuery(searchText: "launch")
        #expect(query.apply(to: try h.context.fetch(FetchDescriptor<Recording>())).isEmpty)

        try h.store.writeSummary(Self.summary(h.store, inputs: hash, overview: "Nothing about it here."),
                                 recordingID: id, expected: nil, inputsHash: hash)
        // In the stored search text at once (the same save), and so found by search.
        let r = try h.recording(id)
        #expect(r.searchText.hasPrefix("launch plan\n"))
        #expect(query.apply(to: try h.context.fetch(FetchDescriptor<Recording>())).map(\.id) == [id])
        // The summary's text is not searchable, only its title.
        #expect(!r.searchText.contains("nothing about it here"))
        #expect(try h.recording(other).searchText.contains("launch") == false)
    }
}
