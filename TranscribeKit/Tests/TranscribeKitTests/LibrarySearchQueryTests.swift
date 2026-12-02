import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The Library query's round 3 filters on a real store: people, When, time of day, the keyword (case and diacritics
/// ignored), the menus' lists and the row's speaker parts. On the `library` seed: A (Wed 18 Nov 14:29, Liam and Karan
/// auto-labelled, Work), B (Wed 18 Nov 14:24, Liam and Karan named, Work and Ideas), C (Tue 17 Nov 09:02, Liam named and
/// an unnamed voice, untagged). `askKaran` adds D (Thu 19 Nov 10:05, Liam auto-labelled, Karan only suggested).
@Suite("Search: library query")
@MainActor
struct LibrarySearchQueryTests {
    typealias ID = Seeds.ID

    /// Tue 1 Dec 2026 12:00 in the device's time zone (the seed's dates are in it too).
    static var env: SearchEnvironment {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!
        return SearchEnvironment(now: now, timeZone: .current, locale: Locale(identifier: "en_AU"))
    }

    @MainActor struct Library {
        let container: ModelContainer
        let recordings: [Recording]
        let profiles: [VoiceProfile]
        let tags: [Folder]
        let paths: AppPaths
        var context: ModelContext { container.mainContext }

        func ids(_ q: LibraryQuery, passing: Bool = true) -> [UUID] {
            q.apply(to: recordings, tags: passing ? tags : nil, profiles: passing ? profiles : nil,
                    environment: LibrarySearchQueryTests.env).map(\.id)
        }
    }

    func seed(_ name: SeedName = .library) throws -> Library {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let paths = AppPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("searchquery-\(UUID().uuidString)", isDirectory: true))
        try Seeds.apply(name, context: container.mainContext, paths: paths, clock: .frozen(Seeds.Dates.a))
        let c = container.mainContext
        return Library(container: container, recordings: try c.fetch(FetchDescriptor<Recording>()),
                       profiles: try c.fetch(FetchDescriptor<VoiceProfile>()), tags: try c.fetch(FetchDescriptor<Folder>()),
                       paths: paths)
    }

    @Test func everyChosenPersonMustBeNamedInTheRecording() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        for passing in [true, false] {
            #expect(lib.ids(LibraryQuery(personIDs: [ID.liam]), passing: passing) == [ID.recordingA, ID.recordingB, ID.recordingC])
            #expect(lib.ids(LibraryQuery(personIDs: [ID.karan]), passing: passing) == [ID.recordingA, ID.recordingB])
            #expect(lib.ids(LibraryQuery(personIDs: [ID.liam, ID.karan]), passing: passing) == [ID.recordingA, ID.recordingB])
            #expect(lib.ids(LibraryQuery(personIDs: [UUID()]), passing: passing).isEmpty)
        }
    }

    @Test func aSuggestedSpeakerNeverCountsAsThePerson() throws {
        let lib = try seed(.askKaran)
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        #expect(lib.ids(LibraryQuery(personIDs: [ID.karan])) == [ID.recordingA, ID.recordingB])
        #expect(lib.ids(LibraryQuery(personIDs: [ID.liam])).first == ID.recordingD)
        let d = try #require(lib.recordings.first { $0.id == ID.recordingD })
        #expect(!LibraryQuery(personIDs: [ID.karan]).matches(d, environment: Self.env))
        #expect(LibraryQuery(personIDs: [ID.liam]).matches(d, environment: Self.env))
    }

    @Test func aSpeakerNoLongerNamedStopsCounting() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        // A speaker relabelled unnamed stops counting even while its profile link remains.
        let c = try #require(lib.recordings.first { $0.id == ID.recordingC })
        let s1 = try #require(c.speakers.first { $0.key == "S1" })
        s1.label = .unnamed
        try lib.context.save()
        #expect(lib.ids(LibraryQuery(personIDs: [ID.liam])) == [ID.recordingA, ID.recordingB])
    }

    @Test func dateRanges() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        func day(_ d: Int) -> CalendarDay { CalendarDay(year: 2026, month: 11, day: d) }
        #expect(lib.ids(LibraryQuery(dateRange: .day(day(17)))) == [ID.recordingC])
        #expect(lib.ids(LibraryQuery(dateRange: .day(day(18)))) == [ID.recordingA, ID.recordingB])
        #expect(lib.ids(LibraryQuery(dateRange: .day(day(19)))).isEmpty)
        #expect(lib.ids(LibraryQuery(dateRange: .month(year: 2026, month: 11))).count == 3)
        #expect(lib.ids(LibraryQuery(dateRange: .lastMonth)).count == 3)
        #expect(lib.ids(LibraryQuery(dateRange: .last30Days)).count == 3)
        #expect(lib.ids(LibraryQuery(dateRange: .thisMonth)).isEmpty)
        #expect(lib.ids(LibraryQuery(dateRange: .last7Days)).isEmpty)
        #expect(lib.ids(LibraryQuery(dateRange: .custom(from: day(18), to: day(17)))).count == 3)
        #expect(lib.ids(LibraryQuery(dateRange: .day(CalendarDay(year: 2026, month: 11, day: 31)))).isEmpty)
    }

    @Test func timeOfDayIsJudgedOnTheStart() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        #expect(lib.ids(LibraryQuery(timeOfDay: .morning)) == [ID.recordingC])
        #expect(lib.ids(LibraryQuery(timeOfDay: .afternoon)) == [ID.recordingA, ID.recordingB])
        #expect(lib.ids(LibraryQuery(timeOfDay: .evening)).isEmpty)
        #expect(lib.ids(LibraryQuery(timeOfDay: .night)).isEmpty)
    }

    @Test func everythingCombinesWithAnd() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        #expect(lib.ids(LibraryQuery(personIDs: [ID.liam], timeOfDay: .morning)) == [ID.recordingC])
        #expect(lib.ids(LibraryQuery(personIDs: [ID.karan], timeOfDay: .morning)).isEmpty)
        #expect(lib.ids(LibraryQuery(selectedTagIDs: [ID.tagIdeas], personIDs: [ID.karan])) == [ID.recordingB])
        #expect(lib.ids(LibraryQuery(filter: .tag(ID.tagWork), personIDs: [ID.liam], dateRange: .day(CalendarDay(year: 2026, month: 11, day: 18)),
                                     timeOfDay: .afternoon)) == [ID.recordingA, ID.recordingB])
        #expect(lib.ids(LibraryQuery(searchText: "supplier", personIDs: [ID.liam])) == [ID.recordingC])
        #expect(lib.ids(LibraryQuery(searchText: "supplier", personIDs: [ID.karan])).isEmpty)
        // `matches` on its own agrees with `apply`.
        let q = LibraryQuery(searchText: "karan", personIDs: [ID.liam], timeOfDay: .afternoon)
        let one = lib.recordings.filter { q.matches($0, environment: Self.env) }.map(\.id)
        #expect(Set(one) == Set(lib.ids(q)))
    }

    @Test func theKeywordIgnoresCaseAndDiacritics() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        #expect(lib.ids(LibraryQuery(searchText: "SUPPLIER")) == [ID.recordingC])
        #expect(lib.ids(LibraryQuery(searchText: "suppliér")) == [ID.recordingC])
        #expect(lib.ids(LibraryQuery(searchText: "  safety checklist ")) == [ID.recordingC])
        // A named speaker's name: Liam is named in all three.
        #expect(lib.ids(LibraryQuery(searchText: "liam")) == [ID.recordingA, ID.recordingB, ID.recordingC])
        // A title with diacritics, renamed (searchText not rebuilt).
        let c = try #require(lib.recordings.first { $0.id == ID.recordingC })
        c.title = "Café planning"
        #expect(lib.ids(LibraryQuery(searchText: "cafe")) == [ID.recordingC])
        // A tag's name, emoji included or not.
        #expect(lib.ids(LibraryQuery(searchText: "IDÉAS")) == [ID.recordingB])
        #expect(lib.ids(LibraryQuery(searchText: "💡 ideas")) == [ID.recordingB])
    }

    // MARK: Menus

    @Test func thePersonMenuListsMostRecordingsFirstWithColours() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let people = SearchMenus.people(lib.profiles)
        #expect(people.map(\.name) == ["Liam", "Karan"])
        #expect(people.map(\.recordingCount) == [3, 2])
        #expect(people.map(\.slot) == [0, 1])
        #expect(people.first?.isMe == true)
        // A chosen colour (round 2) is the menu's colour, wrapped into the palette.
        let karan = try #require(lib.profiles.first { $0.id == ID.karan })
        karan.colourSlot = 9
        #expect(SearchMenus.people(lib.profiles).last?.slot == 9)
        karan.colourSlot = 13
        #expect(SearchMenus.people(lib.profiles).last?.slot == 1)
    }

    @Test func aSuggestedVoiceIsNotCountedInThePersonMenu() throws {
        let lib = try seed(.askKaran)
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let people = SearchMenus.people(lib.profiles)
        #expect(people.first { $0.id == ID.karan }?.recordingCount == 2)
        #expect(people.first { $0.id == ID.liam }?.recordingCount == 4)
    }

    @Test func theTagMenuIsInDisplayOrderWithEmojiAndCounts() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let tags = SearchMenus.tags(lib.tags, recordings: lib.recordings)
        #expect(tags.map(\.displayName) == ["💡 Ideas", "🙂 Personal", "💼 Work"])
        #expect(tags.map(\.recordingCount) == [1, 0, 2])
        #expect(SearchMenus.months(lib.recordings, environment: Self.env) == [.month(year: 2026, month: 11)])
        #expect(SearchMenus.datePresets.first == .today && SearchMenus.timesOfDay.count == 4)
    }

    @Test func suggestionsFromTheStoresLists() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let people = SearchMenus.people(lib.profiles)
        let tags = SearchMenus.tags(lib.tags, recordings: lib.recordings)
        var query = LibraryQuery(searchText: "kar")
        let s = try #require(SearchSuggestions.make(for: query.searchText, query: query, people: people, tags: tags,
                                                    environment: Self.env).first)
        query.accept(s)
        #expect(lib.ids(query) == [ID.recordingA, ID.recordingB])
        let chips = query.chips(people: people, tags: tags, environment: Self.env)
        #expect(chips.map(\.label) == ["Karan"] && chips.first?.slot == 1)
    }

    // MARK: Row parts

    @Test func rowPartsCarryEachPersonsColour() throws {
        let lib = try seed()
        defer { withExtendedLifetime(lib) { try? FileManager.default.removeItem(at: lib.paths.root) } }
        let a = try #require(lib.recordings.first { $0.id == ID.recordingA })
        let c = try #require(lib.recordings.first { $0.id == ID.recordingC })
        #expect(LibraryRowText.speakerParts(of: a) == [.person(name: "Liam", slot: 0, profileID: ID.liam), .text(" and "),
                                                       .person(name: "Karan", slot: 1, profileID: ID.karan)])
        #expect(LibraryRowText.speakerParts(of: c) == [.person(name: "Liam", slot: 0, profileID: ID.liam), .text(" and 1 other")])
        // A person's chosen colour draws on every row, nothing rewritten.
        let karan = try #require(lib.profiles.first { $0.id == ID.karan })
        karan.colourSlot = 7
        #expect(LibraryRowText.speakerParts(of: a)[2] == .person(name: "Karan", slot: 7, profileID: ID.karan))
        for r in lib.recordings {
            #expect(LibraryRowText.speakerParts(of: r).map(\.string).joined() == LibraryRowText.speakers(of: r))
        }
    }

    // MARK: Night

    /// A date with Night is that day's night, 22:00 to 5:00 the next morning, judged on the wall clock in Sydney.
    @Test func aDatedNightRunsFromTenToFiveTheNextMorning() throws {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let sydney = TimeZone(identifier: "Australia/Sydney")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = sydney
        func at(_ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min))!
        }
        let env = SearchEnvironment(now: at(12, 1, 10), timeZone: sydney, locale: Locale(identifier: "en_AU"))
        var byName: [String: Recording] = [:]
        for (name, date) in [("today 1:00", at(12, 1, 1)), ("yesterday 2:00", at(11, 30, 2)),
                             ("yesterday 23:00", at(11, 30, 23)), ("yesterday 21:00", at(11, 30, 21)),
                             ("today 4:59", at(12, 1, 4, 59)), ("today 5:00", at(12, 1, 5)), ("today 22:30", at(12, 1, 22, 30)),
                             // Daylight saving starts Sun 4 Oct 2026 (2:00 → 3:00) and ends Sun 5 Apr 2026 (3:00 → 2:00).
                             ("4 Oct 4:30", at(10, 4, 4, 30)), ("5 Apr 4:30", at(4, 5, 4, 30)), ("5 Apr 2:30", at(4, 5, 2, 30))] {
            let r = Recording(id: UUID(), createdAt: date, audioFileName: "\(name).wav", source: .microphone)
            container.mainContext.insert(r)
            byName[name] = r
        }
        let all = Array(byName.values)
        func names(_ q: LibraryQuery) -> Set<String> {
            let ids = Set(q.apply(to: all, tags: [], profiles: [], environment: env).map(\.id))
            return Set(byName.filter { ids.contains($0.value.id) }.keys)
        }
        func query(_ phrase: String) throws -> LibraryQuery {
            let p = try #require(WhenPhrase.parse(phrase, in: env))
            return LibraryQuery(dateRange: p.dateRange, timeOfDay: p.timeOfDay)
        }
        // "last night" (Yesterday + Night from the menus too): yesterday 22:00 to today 5:00.
        #expect(try names(query("last night")) == ["yesterday 23:00", "today 1:00", "today 4:59"])
        #expect(names(LibraryQuery(dateRange: .yesterday, timeOfDay: .night)) == ["yesterday 23:00", "today 1:00", "today 4:59"])
        // "tonight" at 10:00: today from 22:00, never this morning's early hours.
        #expect(try names(query("tonight")) == ["today 22:30"])
        // Night alone: every start from 22:00 to 5:00.
        #expect(names(LibraryQuery(timeOfDay: .night)) == ["today 1:00", "yesterday 2:00", "yesterday 23:00", "today 4:59",
                                                          "today 22:30", "4 Oct 4:30", "5 Apr 4:30", "5 Apr 2:30"])
        // Across a daylight-saving change the night still ends at 5:00 on the clock.
        let day = { (m: Int, d: Int) in DateRangeFilter.day(CalendarDay(year: 2026, month: m, day: d)) }
        #expect(names(LibraryQuery(dateRange: day(10, 3), timeOfDay: .night)) == ["4 Oct 4:30"])
        #expect(names(LibraryQuery(dateRange: day(10, 4), timeOfDay: .night)).isEmpty)
        #expect(names(LibraryQuery(dateRange: day(4, 4), timeOfDay: .night)) == ["5 Apr 4:30", "5 Apr 2:30"])
        #expect(names(LibraryQuery(dateRange: day(4, 5), timeOfDay: .night)).isEmpty)
        // Other times of day keep the date as it is.
        #expect(names(LibraryQuery(dateRange: .yesterday, timeOfDay: .evening)) == ["yesterday 21:00"])
        #expect(names(LibraryQuery(dateRange: .today)) == ["today 1:00", "today 4:59", "today 5:00", "today 22:30"])
    }

    // MARK: Speed

    /// 2,000 recordings with about 6,000 characters of transcript each, each with Liam named: a query with a keyword
    /// that matches nothing (the slowest case), a person, a date and a time of day. The people are resolved once.
    @Test func aLargeLibraryFiltersQuickly() throws {
        let container = try ModelContainerFactory.make(inMemory: true, url: nil)
        let context = container.mainContext
        let liam = VoiceProfile(id: ID.liam, name: "Liam", colourSlot: 0, embeddingModelKey: "k", now: Self.env.now)
        context.insert(liam)
        let words = ["supplier", "quotes", "came", "back", "on", "friday", "so", "that", "item", "is", "done", "good",
                     "what", "about", "the", "site", "photos", "for", "client", "report", "café"]
        let start = Self.env.now.addingTimeInterval(-86_400 * 400)
        var recordings: [Recording] = []
        for i in 0..<2_000 {
            let r = Recording(id: UUID(), createdAt: start.addingTimeInterval(Double(i) * 17_000), audioFileName: "\(i).wav",
                              source: .microphone)
            context.insert(r)
            r.searchText = (0..<1_000).map { words[(i * 7 + $0 * 13) % words.count] }.joined(separator: " ")
            let s = RecordingSpeaker(key: "S1", ordinal: 1, colourSlot: 0)
            context.insert(s)
            s.recording = r
            s.label = .named
            s.profile = liam
            recordings.append(r)
        }
        let query = LibraryQuery(searchText: "zebra", personIDs: [ID.liam], dateRange: .thisYear, timeOfDay: .afternoon)
        let allMatch = LibraryQuery(searchText: "cafe", personIDs: [ID.liam])
        var result: [Recording] = []
        result = query.apply(to: recordings, tags: [], environment: Self.env)
        #expect(result.isEmpty)
        result = allMatch.apply(to: recordings, tags: [])
        #expect(result.count == 2_000)

        // Timed against the work no keyword search can avoid, reading every recording's whole text once (a word none
        // holds), in turn and best of five, so a busy machine slows both alike: a query that read each recording's speakers or fetched per row would
        // be many times slower. (About 0.1 s each on an M4 Max.)
        let clock = ContinuousClock()
        var baseline = Duration.seconds(1_000), noMatch = baseline, found = baseline
        for _ in 0..<5 {
            baseline = min(baseline, clock.measure { _ = recordings.filter { SearchFold.contains($0.searchText, "zebra") } })
            noMatch = min(noMatch, clock.measure { _ = query.apply(to: recordings, tags: [], environment: Self.env) })
            found = min(found, clock.measure { _ = allMatch.apply(to: recordings, tags: []) })
        }
        let bound = baseline * 3 + .milliseconds(250)
        #expect(noMatch < bound, "no match: \(noMatch), baseline \(baseline)")
        #expect(found < bound, "all match: \(found), baseline \(baseline)")
        // And never absurdly slow, however loaded the machine.
        #expect(found < .seconds(10))
        print("LibrarySearchQueryTests: 2,000 recordings filtered in \(noMatch) (no match), \(found) (all match); "
              + "one keyword pass \(baseline)")
    }
}
