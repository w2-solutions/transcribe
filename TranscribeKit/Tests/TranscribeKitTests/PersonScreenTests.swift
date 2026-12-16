import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// A person's page (`people.md` "A person", `PersonScreen.swift`): counts and wording, the status line, renaming, the
/// spaces pills and the samples card's headers and expansion.
@Suite("PersonScreen")
struct PersonScreenTests {
    typealias P = PersonScreen
    let locale = Locale(identifier: "en_AU")
    let sydney = TimeZone(identifier: "Australia/Sydney")!

    // MARK: Counts and wording

    @Test func countsAndLimits() {
        #expect(P.appearsInLimit(platform: .iPhone) == 2)
        #expect(P.appearsInLimit(platform: .mac) == 5)
        #expect(P.recordingsText(1) == "1 recording")
        #expect(P.recordingsText(12) == "12 recordings")
        #expect(P.samplesText(1) == "1 sample")
        #expect(P.samplesText(5) == "5 samples")
        #expect(P.showAllText(12) == "Show all 12")
        #expect(P.mergeTitle(platform: .iPhone) == "Merge with another voice")
        #expect(P.mergeTitle(platform: .mac) == "Merge with Another Voice…")
        #expect(P.forgetTitle(platform: .iPhone) == "Forget this voice")
        #expect(P.forgetTitle(platform: .mac) == "Forget This Voice…")
        #expect(P.openSpace("Work") == "Open Work")
        #expect(P.removeFromSpace("Work") == "Remove from Work")
    }

    // MARK: Status

    @Test func statusLine() {
        let named = ISO8601DateFormatter().date(from: "2026-11-18T10:00:00+11:00")!
        let on = P.status(needsSample: false, autoLabel: true, namedAt: named, platform: .iPhone, locale: locale,
                          timeZone: sydney)
        #expect(on == P.Status(kind: .recognised, text: "Recognised automatically · named 18 Nov"))
        let off = P.status(needsSample: false, autoLabel: false, namedAt: named, platform: .iPhone, locale: locale,
                           timeZone: sydney)
        #expect(off == P.Status(kind: .autoLabelOff, text: "Auto-label off · named 18 Nov"))
        let needs = P.status(needsSample: true, autoLabel: true, namedAt: named, platform: .iPhone, locale: locale,
                             timeZone: sydney)
        #expect(needs == P.Status(kind: .needsSample, text: "Needs a new sample on this iPhone"))
        #expect(P.status(needsSample: true, autoLabel: false, namedAt: named, platform: .mac).text
                == "Needs a new sample on this Mac")
    }

    // MARK: Renaming

    @Test func checkName() {
        let others = ["Karan", "Mei"]
        #expect(P.checkName("Priya", current: "Priya", others: others) == .unchanged)
        #expect(P.checkName("  Priya ", current: "Priya", others: others) == .unchanged)
        #expect(P.checkName("   ", current: "Priya", others: others) == .empty)
        #expect(P.checkName("karan", current: "Priya", others: others) == .duplicate("karan"))
        #expect(P.checkName(" Priya S ", current: "Priya", others: others) == .rename("Priya S"))
        #expect(P.NameCheck.empty.message == "Enter a name.")
        #expect(P.NameCheck.duplicate("Karan").message == "There's already a voice called Karan. Use Merge to combine them.")
        #expect(P.NameCheck.rename("Priya S").message == nil)
        #expect(P.NameCheck.unchanged.message == nil)
    }

    // MARK: Spaces

    @Test func spacePillsKeepTheSwitchersOrder() {
        let work = SpaceItem(id: UUID(), name: "Work", order: 0)
        let personal = SpaceItem(id: UUID(), name: "Personal", order: 1)
        let footy = SpaceItem(id: UUID(), name: "Footy club", order: 2)
        let pills = P.spacePills(spaces: [work, personal, footy], personSpaceIDs: [footy.id, work.id])
        #expect(pills.member.map(\.name) == ["Work", "Footy club"])
        #expect(pills.addable.map(\.name) == ["Personal"])
        let none = P.spacePills(spaces: [], personSpaceIDs: [work.id])
        #expect(none.member.isEmpty && none.addable.isEmpty)
    }

    @Test func peopleAfterAddingOrRemoving() {
        let karan = UUID(), mei = UUID(), priya = UUID()
        #expect(P.people([karan, mei], changing: priya, adding: true) == [karan, mei, priya])
        #expect(P.people([karan, mei], changing: mei, adding: false) == [karan])
        #expect(P.people([karan], changing: karan, adding: true) == [karan])
        #expect(P.people([karan], changing: mei, adding: false) == [karan])
    }

    // MARK: Samples

    private let profile = UUID()

    private func group(_ channel: String, title: String, labelled: Bool, from: String?, indexes: [Int],
                       position: Int = 0, showsHeader: Bool = true, macAudio: Bool = false) -> GroupSection {
        let key = UUID()
        return GroupSection(ref: SampleGroupRef(profileID: profile, channel: channel, key: key, memberIDs: [key],
                                                shownLabelID: labelled ? UUID() : nil),
                            position: position, title: title, isLabelled: labelled, subtitle: from,
                            sampleIndexes: indexes, playSampleID: key, showsHeader: showsHeader,
                            heardThroughMacAudio: macAudio)
    }

    /// Karan on the canvas board: "Close · 2" on this iPhone, and "Group 2 · 3" on the Mac, heard through Mac audio.
    private var karan: VoiceSampleGroupsView {
        let close = group("iphone", title: "Close", labelled: true,
                          from: "From “Site handover with Karan” and “Weekly sync”", indexes: [0, 1])
        let mac = group("mac", title: "Group 2", labelled: false, from: "From “Weekly sync”", indexes: [2, 3, 4],
                        position: 1, macAudio: true)
        return VoiceSampleGroupsView(
            channels: [ChannelSection(channel: "iphone", groups: [close], ungroupedIndexes: [], ungroupedSubtitle: nil),
                       ChannelSection(channel: "mac", groups: [mac], ungroupedIndexes: [5],
                                      ungroupedSubtitle: "From an older voice model")],
            showsNote: false, showsChannelHeaders: true, clipStates: [:])
    }

    private func headers(_ items: [PersonSamples.Item]) -> [PersonSamples.Header] {
        var out: [PersonSamples.Header] = []
        for item in items { if case .header(let h) = item { out.append(h) } }
        return out
    }

    private func samples(_ items: [PersonSamples.Item]) -> [Int] {
        var out: [Int] = []
        for item in items { if case .sample(let i, _) = item { out.append(i) } }
        return out
    }

    @Test func place() {
        #expect(PersonSamples.place(channel: "iphone", localChannel: "iphone") == "On this iPhone")
        #expect(PersonSamples.place(channel: "mac", localChannel: "iphone") == "On your Mac")
        #expect(PersonSamples.place(channel: "mac", localChannel: "mac") == "On this Mac")
        #expect(PersonSamples.place(channel: "watch", localChannel: "iphone") == "On another device")
    }

    @Test func headersNameTheGroupAndWhereItWasHeard() {
        let h = headers(PersonSamples.items(karan, localChannel: "iphone", expanded: nil))
        #expect(h.map(\.title) == ["Close · 2", "Group 2 · 3", "Not grouped · 1"])
        #expect(h.map(\.subtitle) == ["On this iPhone · from “Site handover with Karan” and “Weekly sync”",
                                      "On your Mac · heard through Mac audio",
                                      "On your Mac · from an older voice model"])
        #expect(h.map(\.index) == [0, 1, 2])
        #expect(h.map(\.labelAction) == ["Edit", "Label", nil])
        #expect(h[2].playSampleID == nil)
    }

    @Test func theMacShowsEverySample() {
        let items = PersonSamples.items(karan, localChannel: "mac", expanded: nil)
        #expect(samples(items) == [0, 1, 2, 3, 4, 5])
        #expect(headers(items).allSatisfy { $0.isExpanded })
    }

    @Test func theIPhoneShowsTheFirstGroupUntilAHeaderIsTapped() {
        // One fixture for the whole test: `karan` makes new group keys on every read.
        let karan = self.karan
        let first = PersonSamples.items(karan, localChannel: "iphone", expanded: [])
        #expect(samples(first) == [0, 1])
        #expect(headers(first).map(\.isExpanded) == [true, false, false])

        let firstKey = headers(first)[0].key
        let macKey = headers(first)[1].key
        let opened = PersonSamples.toggling(macKey, in: [], firstKey: firstKey)
        #expect(opened == [firstKey, macKey])
        #expect(samples(PersonSamples.items(karan, localChannel: "iphone", expanded: opened)) == [0, 1, 2, 3, 4])

        let closedFirst = PersonSamples.toggling(firstKey, in: opened, firstKey: firstKey)
        #expect(samples(PersonSamples.items(karan, localChannel: "iphone", expanded: closedFirst)) == [2, 3, 4])

        // Collapsing the last open header leaves everything closed, not back to the first.
        let none = PersonSamples.toggling(firstKey, in: [], firstKey: firstKey)
        #expect(none == [PersonSamples.collapsedMarker])
        #expect(samples(PersonSamples.items(karan, localChannel: "iphone", expanded: none)).isEmpty)
    }

    @Test func aChannelsOnlyUnlabelledGroupIsNamedByItsPlace() {
        let only = group("iphone", title: "Group 1", labelled: false, from: "From “Standup”", indexes: [0, 1, 2],
                         showsHeader: false)
        let view = VoiceSampleGroupsView(
            channels: [ChannelSection(channel: "iphone", groups: [only], ungroupedIndexes: [], ungroupedSubtitle: nil)],
            showsNote: false, showsChannelHeaders: false, clipStates: [:])
        let h = headers(PersonSamples.items(view, localChannel: "iphone", expanded: []))
        #expect(h.count == 1)
        #expect(h[0].title == "On this iPhone · 3")
        #expect(h[0].subtitle == "From “Standup”")
        #expect(h[0].labelAction == nil)
        #expect(h[0].isExpanded)
    }

    @Test func itemIDsAreUnique() {
        let items = PersonSamples.items(karan, localChannel: "mac", expanded: nil)
        #expect(Set(items.map(\.id)).count == items.count)
    }
}
