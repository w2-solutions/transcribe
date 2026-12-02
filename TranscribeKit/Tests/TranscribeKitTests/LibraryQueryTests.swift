import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

@Suite("LibraryQuery: filters, search and card text")
@MainActor
struct LibraryQueryTests {
    /// The `library` seed: A (auto-labelled, unseen), B (favourite), C (Speaker 2 unnamed), newest first.
    func librarySeed() throws -> (ModelContainer, [Recording], AppPaths) {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("libquery-\(UUID().uuidString)", isDirectory: true))
        try Seeds.apply(.library, context: container.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
        let all = try container.mainContext.fetch(FetchDescriptor<Recording>())
        return (container, all, paths)
    }

    @Test func allIsNewestFirst() throws {
        let (container, all, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = container
        let result = LibraryQuery().apply(to: all.shuffled())
        #expect(result.map(\.id) == [Seeds.ID.recordingA, Seeds.ID.recordingB, Seeds.ID.recordingC])
    }

    /// Favourites are gone from the Library (redesign round 2, D7): B is still a favourite in the store (the field
    /// syncs), and no filter narrows to it.
    @Test func noFilterNarrowsToFavourites() throws {
        let (container, all, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = container
        #expect(all.first { $0.id == Seeds.ID.recordingB }?.isFavourite == true)
        #expect(LibraryQuery(filter: .all).apply(to: all).count == 3)
    }

    @Test func tagFilterMatchesAFolderFromBeforeTags() throws {
        let (container, all, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let folder = Folder(name: "Project", createdAt: Seeds.Dates.a)
        container.mainContext.insert(folder)
        // C's tags were never written, so its folder is its tag (as for every recording from before tags).
        let c = try #require(all.first { $0.id == Seeds.ID.recordingC })
        c.folder = folder
        try container.mainContext.save()
        #expect(LibraryQuery(filter: .tag(folder.id)).apply(to: all).map(\.id) == [Seeds.ID.recordingC])
        // B carries Ideas as its second tag.
        #expect(LibraryQuery(filter: .tag(Seeds.ID.tagIdeas)).apply(to: all).map(\.id) == [Seeds.ID.recordingB])
        #expect(LibraryQuery(filter: .tag(UUID())).apply(to: all).isEmpty)
    }

    @Test(arguments: [
        ("Morning", [Seeds.ID.recordingC]),
        ("morning", [Seeds.ID.recordingC]),
        ("  MORNING  ", [Seeds.ID.recordingC]),
        ("karan", [Seeds.ID.recordingA, Seeds.ID.recordingB]),
        ("zebra", []),
        ("", [Seeds.ID.recordingA, Seeds.ID.recordingB, Seeds.ID.recordingC]),
    ])
    func searchIsCaseInsensitiveContains(_ term: String, _ expected: [UUID]) throws {
        let (container, all, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = container
        #expect(LibraryQuery(searchText: term).apply(to: all).map(\.id) == expected)
    }

    @Test func searchAndFilterCombine() throws {
        let (container, all, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = container
        #expect(LibraryQuery(filter: .tag(Seeds.ID.tagIdeas), searchText: "karan").apply(to: all).map(\.id) == [Seeds.ID.recordingB])
        #expect(LibraryQuery(filter: .tag(Seeds.ID.tagIdeas), searchText: "morning").apply(to: all).isEmpty)
        #expect(LibraryQuery(filter: .tag(Seeds.ID.tagIdeas)).isNarrowing)
        #expect(LibraryQuery(searchText: " x ").isNarrowing)
        #expect(!LibraryQuery(searchText: "   ").isNarrowing)
    }

    @Test func searchFindsANewTitleBeforeSearchTextIsRebuilt() throws {
        let (container, all, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = container
        let c = try #require(all.first { $0.id == Seeds.ID.recordingC })
        c.title = "Weekly sync"
        #expect(LibraryQuery(searchText: "weekly").apply(to: all).map(\.id) == [Seeds.ID.recordingC])
    }

    @Test func filterSlugsMatchTheAccessibilityCatalogue() {
        #expect([LibraryFilter.all, .tag(UUID())].map(\.slug) == ["all", "tag"])
    }

    // MARK: Row status and preview

    static func status(_ stage: RecordingStage, reason: QueueReason? = nil, unseen: Bool = false,
                       snapshot: ProcessingSnapshot? = nil, setupFailed: Bool = false) -> LibraryRowStatus {
        LibraryRowStatus.make(stage: stage, queueReason: reason, hasUnseenResult: unseen, snapshot: snapshot,
                              setupFailed: setupFailed)
    }

    @Test func rowStatusForTheLibrarySeed() throws {
        let (container, all, paths) = try librarySeed()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = container
        let statuses = LibraryQuery().apply(to: all).map {
            LibraryRowStatus.make(stage: $0.stage, queueReason: $0.queueReason, hasUnseenResult: $0.hasUnseenResult,
                                  snapshot: nil, setupFailed: false)
        }
        // A's result is unseen: a dot, never a "Voices recognised" badge.
        #expect(statuses == [.ready(isNew: true), .ready(isNew: false), .ready(isNew: false)])
        #expect(statuses.map(\.accessibilityValue) == ["new", "ready", "ready"])
    }

    @Test func rowStatusWhileProcessing() {
        let separating = Self.status(.separating)
        #expect(separating.text == "Separating speakers… 2/3")
        if case .processing(_, let fraction) = separating { #expect(abs(fraction - 0.45) < 1e-9) } else { Issue.record("not processing") }
        #expect(Self.status(.queued, reason: .modelsNotReady) == .waiting(text: "Waiting for setup"))
        #expect(Self.status(.queued, reason: .modelsNotReady, setupFailed: true) == .waiting(text: "Setup couldn't finish"))
        #expect(Self.status(.queued).text == "Transcribing… 1/3")
        #expect(Self.status(.matching, unseen: true).text == "Matching saved voices… 3/3")
    }

    @Test func rowStatusEdgeStages() {
        #expect(Self.status(.capturing) == .recording)
        #expect(Self.status(.failed, unseen: true) == .failed)
        #expect(Self.status(.ready) == .ready(isNew: false))
    }

    @Test func rowStatusUsesTheLiveSnapshot() {
        let id = UUID()
        let snapshot = ProcessingSnapshot(
            recordingID: id,
            steps: [StepStatus(step: .transcribing, state: .done, subtitle: "Parakeet, on device"),
                    StepStatus(step: .separating, state: .active(fraction: 0.5), subtitle: "Listening for different voices · 50%"),
                    StepStatus(step: .matching, state: .waiting, subtitle: "No saved voices yet")],
            overall: 0.675, voicesFound: nil, comparedWith: [], phase: .running)
        #expect(Self.status(.transcribed, snapshot: snapshot)
                == .processing(text: "Separating speakers… 2/3", fraction: 0.675))
    }

    @Test func previewPlaceholders() {
        #expect(LibraryCardPreview.make(previewText: "Hey, Karan.", stage: .queued, noSpeech: false)
                == LibraryCardPreview(text: "Hey, Karan.", isPlaceholder: false))
        #expect(LibraryCardPreview.make(previewText: "", stage: .transcribing, noSpeech: false)
                == LibraryCardPreview(text: "Transcribing…", isPlaceholder: true))
        // Waiting for setup: nothing is transcribing yet, so the preview never says it is.
        #expect(LibraryCardPreview.make(previewText: "", stage: .queued, noSpeech: false, queueReason: .modelsNotReady)
                == LibraryCardPreview(text: "Processed when setup finishes.", isPlaceholder: true))
        #expect(LibraryCardPreview.make(previewText: "", stage: .queued, noSpeech: false, queueReason: .pausedForRecording).text
                == "Transcribing…")
        #expect(LibraryCardPreview.make(previewText: " ", stage: .ready, noSpeech: true).text == "No speech found")
        #expect(LibraryCardPreview.make(previewText: "", stage: .capturing, noSpeech: false, platform: .iPhone).text
                == "Tap to go back to the recording.")
        #expect(LibraryCardPreview.make(previewText: "", stage: .capturing, noSpeech: false, platform: .mac).text
                == "Click to go back to the recording.")
        #expect(LibraryCardPreview.make(previewText: "", stage: .failed, noSpeech: false).isPlaceholder)
    }
}
