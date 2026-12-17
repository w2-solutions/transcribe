import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The iPhone home's list as it draws it (`HomeTimeline`, smooth scrolling, 2026-12-17; `home-scroll.md`): the same
/// sections `HomeView` worked out on every draw before, with each row's chip, VoiceOver summary and overview flag
/// worked out once, and `HomeTimelineMemo` making it again only when its key changes. The store part runs on the
/// `library` seed (A Wed 18 Nov 14:29, B Wed 18 Nov 14:24, C Tue 17 Nov 09:02) with one space holding A.
@Suite("Home timeline: the list and its memo")
@MainActor
struct HomeTimelineTests {
    typealias ID = Seeds.ID

    static let work = UUID(uuidString: "5C000000-0000-4000-8000-000000000001")!
    static let ideas = UUID(uuidString: "5C000000-0000-4000-8000-000000000002")!

    /// Tue 1 Dec 2026 12:00 in the device's time zone (the seed's dates are in it too).
    static let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!
    static let locale = Locale(identifier: "en_AU")
    static var calendar: Calendar { TimelineModel.calendar(locale: locale) }

    @MainActor
    struct Library {
        let container: ModelContainer
        let paths: AppPaths
        var context: ModelContext { container.mainContext }
        var recordings: [Recording] {
            (try? context.fetch(FetchDescriptor<Recording>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])))
                ?? []
        }
        var folders: [Folder] { (try? context.fetch(FetchDescriptor<Folder>())) ?? [] }
        var profiles: [VoiceProfile] { (try? context.fetch(FetchDescriptor<VoiceProfile>())) ?? [] }
    }

    /// The seed, a space "Work" holding A and a tag "💡 Ideas" on B.
    func seed() throws -> Library {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("hometimeline-\(UUID().uuidString)", isDirectory: true))
        try Seeds.apply(.library, context: container.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
        let c = container.mainContext
        let space = Folder(id: Self.work, name: "Work", createdAt: Seeds.Dates.c)
        space.kind = .space
        space.spaceOrder = 0
        c.insert(space)
        c.insert(Folder(id: Self.ideas, name: "💡 Ideas", createdAt: Seeds.Dates.c))
        for r in try c.fetch(FetchDescriptor<Recording>()) {
            // The seed tags A "💼 Work"; clear it so A has a space and no tag.
            if r.id == ID.recordingA { r.tagIDs = []; r.setSpace(Self.work, byHand: true) }
            if r.id == ID.recordingB { r.tagIDs = [Self.ideas] }
        }
        try c.save()
        return Library(container: container, paths: paths)
    }

    func build(_ lib: Library, scope: TimelineScope = .all, whose: WhoseFilter = .all, shared: [SharedSection] = [],
               dismissed: Bool = false, sharedWith: [UUID: [String]] = [:]) -> HomeTimelineContent {
        HomeTimeline.build(recordings: lib.recordings, folders: lib.folders, profiles: lib.profiles, scope: scope,
                           whose: whose, spaces: Spaces.items(lib.folders), shared: shared, senderSlots: [:],
                           isDismissed: { _, _ in dismissed }, sharedWith: { sharedWith[$0] ?? [] },
                           now: Self.now, calendar: Self.calendar, locale: Self.locale)
    }

    /// The sections exactly as `HomeView.timeline` made them on every draw until 2026-12-17.
    func sectionsAsBefore(_ lib: Library, scope: TimelineScope = .all, whose: WhoseFilter = .all,
                          shared: [SharedSection] = []) -> [TimelineSection] {
        let names = Dictionary(lib.profiles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let tagsByID = Dictionary(lib.folders.filter { !$0.isSpace }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let own = lib.recordings.compactMap { recording -> TimelineRecording? in
            guard !GoneModels.isGone(recording) else { return nil }
            let ready = recording.stage == .ready
            let overview = ready ? SummaryPreviewCache.shared.overview(for: recording) : nil
            let candidates: [RowAsk.Candidate] = ready ? recording.sortedSpeakers.compactMap { speaker in
                RowAsk.Candidate(speaker, suggestedName: speaker.suggestedProfileID.flatMap { names[$0] })
            } : []
            return TimelineRecording(recording, overview: overview,
                                     tagIDs: recording.tags(resolvingIn: tagsByID).map(\.id),
                                     askCandidates: candidates)
        }
        let spaces = Spaces.items(lib.folders)
        let items = TimelineModel.items(own: own, shared: TimelineModel.sharedItems(shared), scope: scope,
                                        whose: whose, spaces: Set(spaces.map(\.id)))
        let spaceNames = Dictionary(spaces.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return TimelineModel.sections(items, scope: scope, spaceNames: spaceNames, now: Self.now,
                                      calendar: Self.calendar, locale: Self.locale)
    }

    /// Sam's copy, recorded Mon 30 Nov 10:00, with his overview as its preview.
    static func samsSection(overview: Bool = true) -> SharedSection {
        let recorded = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 10))!
        let item = SharedItem(key: "sam|zone|copy", ownerKey: "sam", zoneName: "zone", recordingID: UUID(),
                              level: .transcript, title: "Quote for the deck", createdAt: recorded, duration: 1092,
                              preview: "Sam prices the hardwood option.", newerFormat: false, isUnseen: true,
                              previewIsOverview: overview)
        return SharedSection(ownerKey: "sam", name: "Sam", zoneNames: ["zone"], items: [item])
    }

    // MARK: The same list as before

    @Test func theRowsAreTheSectionsHomeMadeBefore() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        for scope in [TimelineScope.all, .space(Self.work), .noSpace] {
            for whose in WhoseFilter.allCases {
                let shared = [Self.samsSection()]
                let before = sectionsAsBefore(lib, scope: scope, whose: whose, shared: shared)
                let list = build(lib, scope: scope, whose: whose, shared: shared)
                #expect(list.sections.map(\.heading) == before.map(\.heading))
                #expect(list.sections.map(\.start) == before.map(\.start))
                #expect(list.sections.map { $0.entries.map(\.row) } == before.map(\.rows))
                #expect(list.total == before.reduce(0) { $0 + $1.count })
            }
        }
    }

    @Test func indicesRunAcrossSectionsAndOnlyTheLastRowEndsTheLine() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let list = build(lib, shared: [Self.samsSection()])
        // Seen from Tue 1 Dec: Sam's copy (Mon 30 Nov) under "Yesterday", then A, B and C under "November".
        #expect(list.sections.map(\.heading) == ["Yesterday", "November"])
        #expect(list.sections.map(\.index) == [0, 1])
        let entries = list.sections.flatMap(\.entries)
        #expect(entries.map(\.index) == Array(0..<4))
        #expect(entries.map(\.isLast) == [false, false, false, true])
        #expect(entries.compactMap(\.recordingID) == [ID.recordingA, ID.recordingB, ID.recordingC])
        #expect(list.sendersShown == 1)
        #expect(!list.isEmpty)
    }

    @Test func eachRowCarriesItsChipTagNamesAndWhoItIsSharedWith() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let list = build(lib, sharedWith: [ID.recordingB: ["Sam"]])
        let entries = list.sections.flatMap(\.entries)
        let b = try #require(entries.first { $0.recordingID == ID.recordingB })
        #expect(b.chip == HomeTimelineChip(emoji: "💡", title: "Ideas"))
        #expect(b.tagNames == ["Ideas"])
        #expect(b.sharedWith == ["Sam"])
        #expect(b.accessibilitySummary == b.row.accessibilitySummary(tagNames: ["Ideas"], sharedWith: ["Sam"]))
        // A space is never a tag: A, in Work, has no chip.
        let a = try #require(entries.first { $0.recordingID == ID.recordingA })
        #expect(a.chip == nil && a.tagNames.isEmpty && a.sharedWith.isEmpty)
        #expect(a.accessibilitySummary == a.row.accessibilitySummary())
        #expect(a.row.spaceName == "Work")
    }

    @Test func aSharedCopysOverviewAndSummaryAreTheSenders() throws {
        let sections = TimelineModel.sections(TimelineModel.sharedItems([Self.samsSection()]), scope: .all,
                                              spaceNames: [:], now: Self.now, calendar: Self.calendar,
                                              locale: Self.locale)
        let list = HomeTimeline.content(sections, decorations: [:], sharedWith: { _ in ["never asked"] })
        let entry = try #require(list.sections.first?.entries.first)
        #expect(entry.hasOverview && entry.recordingID == nil)
        #expect(entry.sharedWith.isEmpty && entry.tagNames.isEmpty && entry.chip == nil)
        #expect(entry.accessibilitySummary == entry.row.accessibilitySummary())
        let plain = HomeTimeline.content(
            TimelineModel.sections(TimelineModel.sharedItems([Self.samsSection(overview: false)]), scope: .all,
                                   spaceNames: [:], now: Self.now, calendar: Self.calendar, locale: Self.locale),
            decorations: [:], sharedWith: { _ in [] })
        #expect(plain.sections.first?.entries.first?.hasOverview == false)
    }

    @Test func dismissedAsksAndGoneRecordingsAreLeftOut() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let dismissed = build(lib, dismissed: true)
        #expect(dismissed.sections.flatMap(\.entries).allSatisfy { $0.row.ask == nil })
        let doomed = try #require(lib.recordings.first { $0.id == ID.recordingC })
        lib.context.delete(doomed)
        let list = build(lib)
        #expect(!list.sections.flatMap(\.entries).contains { $0.recordingID == ID.recordingC })
        #expect(list.sections.flatMap(\.entries).count == 2)
    }

    @Test func anEmptyLibraryIsAnEmptyList() {
        let list = HomeTimeline.content([], decorations: [:], sharedWith: { _ in [] })
        #expect(list.isEmpty && list.total == 0 && list.sendersShown == 0)
    }

    // MARK: The memo

    func key(saves: Int = 0, now: Date = HomeTimelineTests.now, scope: TimelineScope = .all, whose: WhoseFilter = .all,
             shared: Int = 0, sharing: Int = 0, dismissals: AskDismissalList = AskDismissalList(),
             locale: Locale = HomeTimelineTests.locale, recordings: Int = 3) -> HomeTimelineMemo.Key {
        HomeTimelineMemo.Key(saves: saves, recordings: recordings, folders: 2, profiles: 1, now: now,
                             calendar: Self.calendar, locale: locale, scope: scope, whose: whose,
                             sharedRevision: shared, sharingRevision: sharing, dismissals: dismissals)
    }

    @Test func theMemoMakesTheListOnlyWhenItsKeyChanges() {
        let memo = HomeTimelineMemo()
        var made = 0
        func draw(_ key: HomeTimelineMemo.Key) -> HomeTimelineContent {
            memo.content(for: key) {
                made += 1
                return HomeTimelineContent(sections: [], total: made, sendersShown: 0)
            }
        }
        #expect(draw(key()).total == 1)
        // Drawn again with nothing changed (a toast, the Now card, a playback tick): the kept list.
        #expect(draw(key()).total == 1)
        #expect(draw(key(now: Self.now.addingTimeInterval(3 * 3600))).total == 1)   // later the same day
        #expect(memo.builds == 1 && made == 1)

        var dismissals = AskDismissalList()
        dismissals.add(recordingID: ID.recordingA, speaker: "S1")
        let changes: [HomeTimelineMemo.Key] = [
            key(saves: 1),
            key(saves: 1, recordings: 4),
            key(saves: 1, now: Self.now.addingTimeInterval(13 * 3600), recordings: 4),   // past midnight
            key(saves: 1, now: Self.now.addingTimeInterval(13 * 3600), scope: .space(Self.work), recordings: 4),
            key(saves: 1, now: Self.now.addingTimeInterval(13 * 3600), scope: .space(Self.work), whose: .mine,
                recordings: 4),
            key(saves: 1, now: Self.now.addingTimeInterval(13 * 3600), scope: .space(Self.work), whose: .mine,
                shared: 1, recordings: 4),
            key(saves: 1, now: Self.now.addingTimeInterval(13 * 3600), scope: .space(Self.work), whose: .mine,
                shared: 1, sharing: 1, recordings: 4),
            key(saves: 1, now: Self.now.addingTimeInterval(13 * 3600), scope: .space(Self.work), whose: .mine,
                shared: 1, sharing: 1, dismissals: dismissals, recordings: 4),
            key(saves: 1, now: Self.now.addingTimeInterval(13 * 3600), scope: .space(Self.work), whose: .mine,
                shared: 1, sharing: 1, dismissals: dismissals, locale: Locale(identifier: "en_US"), recordings: 4),
        ]
        for (i, changed) in changes.enumerated() {
            #expect(draw(changed).total == i + 2)
            #expect(draw(changed).total == i + 2)
        }
        #expect(memo.builds == changes.count + 1)
    }

    @Test func theMemoKeepsTheListASaveMadeUntilTheNextSave() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let memo = HomeTimelineMemo()
        let first = memo.content(for: key()) { build(lib) }
        let c = try #require(lib.recordings.first { $0.id == ID.recordingC })
        c.title = "Renamed"
        try lib.context.save()
        // Until the save is counted the kept list is drawn; then the new title shows.
        #expect(memo.content(for: key()) { build(lib) } == first)
        let after = memo.content(for: key(saves: 1)) { build(lib) }
        #expect(after.sections.flatMap(\.entries).contains { $0.row.title == "Renamed" })
        #expect(after == build(lib))
        #expect(memo.builds == 2)
    }
}
