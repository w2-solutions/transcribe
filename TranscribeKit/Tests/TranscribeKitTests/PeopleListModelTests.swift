import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// People's list (`people.md` "People", `PeopleListModel.swift`): unnamed voices first, then the voices, then who the
/// user shares with and who shares with them, scoped by space.
@Suite("PeopleListModel")
@MainActor
struct PeopleListModelTests {
    typealias M = PeopleListModel
    let work = UUID(), home = UUID()
    let today = Date(timeIntervalSince1970: 1_765_000_000)

    private func voice(_ recording: UUID, _ key: SpeakerKey, ordinal: Int, daysAgo: Double, suggested: String? = nil,
                       seconds: Double = 12, space: UUID? = nil, discarded: Bool = false) -> M.UnnamedVoice {
        M.UnnamedVoice(recordingID: recording, key: key, ordinal: ordinal, slot: ordinal - 1, suggestedName: suggested,
                       recordedAt: today.addingTimeInterval(-daysAgo * 86_400), recordingDuration: 1_620,
                       seconds: seconds, spaceID: space, isDiscarded: discarded)
    }

    @Test func limitsAndAnUnnamedVoicesID() {
        #expect(M.unnamedLimit == 5)
        #expect(M.minimumSeconds == 3)
        let id = UUID()
        let voice = M.UnnamedVoice(recordingID: id, key: "S2", ordinal: 2, slot: 2,
                                   recordedAt: Date(timeIntervalSince1970: 0), recordingDuration: 60, seconds: 12)
        #expect(voice.id == "\(id.uuidString)-S2")
        #expect(voice.title == "Speaker 2")
        #expect(M.Content().unnamed.isEmpty && M.Content().isEmpty)
    }

    // MARK: Unnamed voices

    @Test func unnamedVoicesNewestFirstSuggestedFirstWithinARecording() {
        let physio = UUID(), weekly = UUID(), footy = UUID()
        let input = [
            voice(footy, "S3", ordinal: 3, daysAgo: 6),
            voice(physio, "S1", ordinal: 1, daysAgo: 0),
            voice(physio, "S2", ordinal: 2, daysAgo: 0, suggested: "Priya"),
            voice(weekly, "S4", ordinal: 4, daysAgo: 1),
        ]
        let content = M.content(unnamed: input, people: [], spaceID: nil, showAllUnnamed: false)
        #expect(content.unnamed.map(\.title) == ["Priya?", "Speaker 1", "Speaker 4", "Speaker 3"])
        #expect(content.unnamedTotal == 4 && !content.showsShowAll)
        #expect(content.unnamedHeading == "Unnamed voices · 4")
    }

    @Test func discardedAndShortVoicesAreNotListed() {
        let r = UUID()
        let input = [
            voice(r, "S1", ordinal: 1, daysAgo: 0, discarded: true),
            voice(r, "S2", ordinal: 2, daysAgo: 0, seconds: 2.9),
            voice(r, "S3", ordinal: 3, daysAgo: 0, seconds: 3),
        ]
        let content = M.content(unnamed: input, people: [], spaceID: nil, showAllUnnamed: true)
        #expect(content.unnamed.map(\.key) == ["S3"] && content.unnamedTotal == 1)
        let none = M.content(unnamed: [input[0]], people: [], spaceID: nil, showAllUnnamed: true)
        #expect(none.unnamedHeading == nil && none.unnamed.isEmpty)
    }

    @Test func atMostFiveThenShowAll() {
        let input = (1...12).map { voice(UUID(), "S1", ordinal: 1, daysAgo: Double($0)) }
        let content = M.content(unnamed: input, people: [], spaceID: nil, showAllUnnamed: false)
        #expect(content.unnamed.count == 5 && content.unnamedTotal == 12 && content.showsShowAll)
        #expect(content.showAllTitle == "Show all 12")
        #expect(content.unnamed.first?.recordedAt == input[0].recordedAt)
        let all = M.content(unnamed: input, people: [], spaceID: nil, showAllUnnamed: true)
        #expect(all.unnamed.count == 12 && !all.showsShowAll)
    }

    // MARK: Voices

    @Test func youFirstThenByName() {
        let people = [M.Person(id: UUID(), name: "sam", slot: 1), M.Person(id: UUID(), name: "Karan", slot: 0),
                      M.Person(id: UUID(), name: "Liam", slot: 3, isMe: true), M.Person(id: UUID(), name: "Mei", slot: 5)]
        let content = M.content(unnamed: [], people: people, spaceID: nil, showAllUnnamed: false)
        #expect(content.voices.map(\.name) == ["Liam", "Karan", "Mei", "sam"])
        #expect(content.voicesCount == "4 voices")
        #expect(M.content(unnamed: [], people: [people[0]], spaceID: nil, showAllUnnamed: false).voicesCount == "1 voice")
    }

    @Test func aVoicesSubtitle() {
        #expect(M.Person(id: UUID(), name: "Karan", slot: 0, recordingCount: 12).subtitle() == "In 12 recordings")
        #expect(M.Person(id: UUID(), name: "Karan", slot: 0, recordingCount: 1).subtitle() == "In 1 recording")
        #expect(M.Person(id: UUID(), name: "Liam", slot: 0, isMe: true, recordingCount: 61).subtitle() == "In 61 recordings")
        let priya = M.Person(id: UUID(), name: "Priya", slot: 2, recordingCount: 3, needsResample: true)
        #expect(priya.subtitle(platform: .iPhone) == "Needs a new sample on this iPhone" && priya.isWarning)
        #expect(priya.subtitle(platform: .mac) == "Needs a new sample on this Mac")
        #expect(M.Person(id: UUID(), name: "Mei", slot: 5, recordingCount: 4, autoLabel: false).subtitle()
                == "Auto-label off · In 4 recordings")
        // "You" never shows auto-label off: the user is never asked about anyway.
        #expect(M.Person(id: UUID(), name: "Liam", slot: 0, isMe: true, recordingCount: 2, autoLabel: false).subtitle()
                == "In 2 recordings")
        #expect(M.Person(id: UUID(), name: "Karan", slot: 0, recordingCount: 12, company: "Northside Build").subtitle()
                == "Northside Build · In 12 recordings")
        #expect(M.Person(id: UUID(), name: "Karan", slot: 0, recordingCount: 12, company: " ").subtitle()
                == "In 12 recordings")
        #expect(M.Person(id: UUID(), name: "karan", slot: 0).initial == "K")
    }

    @Test func needsASampleHere() {
        typealias F = M.SampleFact
        #expect(M.needsSampleHere(needsResample: true, samples: [F(channel: "iphone", isTrusted: true)],
                                  localChannel: "iphone"))
        #expect(!M.needsSampleHere(needsResample: false, samples: [F(channel: "iphone", isTrusted: true)],
                                   localChannel: "iphone"))
        // Learned only on the Mac, or only from automatic or short samples here.
        #expect(M.needsSampleHere(needsResample: false, samples: [F(channel: "mac", isTrusted: true)],
                                  localChannel: "iphone"))
        #expect(M.needsSampleHere(needsResample: false, samples: [F(channel: "iphone", isTrusted: false)],
                                  localChannel: "iphone"))
        #expect(M.needsSampleHere(needsResample: false, samples: [], localChannel: "iphone"))
        #expect(!M.needsSampleHere(needsResample: false, samples: [F(channel: nil, isTrusted: true)], localChannel: nil))
    }

    // MARK: Spaces

    @Test func aSpaceShowsItsOwnVoicesAndPeopleOnly() {
        let inWork = voice(UUID(), "S2", ordinal: 2, daysAgo: 0, suggested: "Priya", space: work)
        let inHome = voice(UUID(), "S3", ordinal: 3, daysAgo: 1, space: home)
        let nowhere = voice(UUID(), "S4", ordinal: 4, daysAgo: 2)
        let karan = M.Person(id: UUID(), name: "Karan", slot: 0, spaceIDs: [work])
        let sam = M.Person(id: UUID(), name: "Sam", slot: 1, spaceIDs: [home])
        let me = M.Person(id: UUID(), name: "Liam", slot: 3, isMe: true, spaceIDs: [work, home])
        let mei = M.Person(id: UUID(), name: "Mei", slot: 5)
        let dana = M.SharingPerson(id: UUID(), label: "Dana")
        let sender = M.Sender(ownerKey: "owner-sam", name: "Sam", recordingCount: 2)

        let underWork = M.content(unnamed: [inWork, inHome, nowhere], people: [karan, sam, me, mei], spaceID: work,
                                  showAllUnnamed: false, sharingWith: [dana], sharedWithYou: [sender])
        #expect(underWork.unnamed.map(\.key) == ["S2"] && underWork.unnamedTotal == 1)
        #expect(underWork.voices.map(\.name) == ["Liam", "Karan"])
        #expect(underWork.sharingWith.isEmpty && underWork.sharedWithYou.isEmpty)

        let all = M.content(unnamed: [inWork, inHome, nowhere], people: [karan, sam, me, mei], spaceID: nil,
                            showAllUnnamed: false, sharingWith: [dana], sharedWithYou: [sender])
        #expect(all.unnamedTotal == 3 && all.voices.count == 4)
        #expect(all.sharingWith == [dana] && all.sharedWithYou == [sender])
    }

    // MARK: Sharing

    @Test func sharingWithLeavesOutPeopleReachedThroughTheirVoice() {
        let karan = M.Person(id: UUID(), name: "Karan", slot: 0)
        let sam = M.SharingPerson(id: UUID(), label: "Sam", voiceProfileID: karan.id, recordingCount: 3,
                                  tagNames: ["Work"], status: .accepted)
        let dana = M.SharingPerson(id: UUID(), label: "Dana")
        let ghost = M.SharingPerson(id: UUID(), label: "Ari", voiceProfileID: UUID())   // the voice is not here
        let content = M.content(unnamed: [], people: [karan], spaceID: nil, showAllUnnamed: false,
                                sharingWith: [dana, sam, ghost])
        #expect(content.sharingWith.map(\.label) == ["Dana", "Ari"])
    }

    @Test func sharingRowsText() {
        #expect(M.SharingPerson(id: UUID(), label: "Dana").subtitle == "Nothing shared yet")
        let sam = M.SharingPerson(id: UUID(), label: "sam", recordingCount: 3, tagNames: ["Work"], status: .invited)
        #expect(sam.subtitle == "3 recordings · Work" && sam.statusText == "Invited" && sam.initial == "S")
        #expect(M.SharingPerson(id: UUID(), label: "Dana", status: .notInvited).statusText == nil)
        #expect(M.SharingPerson(id: UUID(), label: "Dana").statusText == nil)
        #expect(M.Sender(ownerKey: "a", name: "Sam", recordingCount: 2).subtitle == "2 recordings")
        #expect(M.Sender(ownerKey: "a", name: "Sam", recordingCount: 1).subtitle == "1 recording")
        #expect(M.Sender(ownerKey: "a", name: "Sam", recordingCount: 0).subtitle == "Nothing shared yet")
    }

    @Test func sendersByName() {
        let senders = [M.Sender(ownerKey: "b", name: "Sam", recordingCount: 1),
                       M.Sender(ownerKey: "a", name: "priya", recordingCount: 1),
                       M.Sender(ownerKey: "a2", name: "Sam", recordingCount: 1)]
        let content = M.content(unnamed: [], people: [], spaceID: nil, showAllUnnamed: false, sharedWithYou: senders)
        #expect(content.sharedWithYou.map(\.ownerKey) == ["a", "a2", "b"])
    }

    @Test func aSenderFromSharedWithMe() {
        let item = SharedItem(key: "k", ownerKey: "owner", zoneName: "z", recordingID: UUID(), level: .transcript,
                              title: "Quote for the deck", createdAt: today, duration: 1_080, preview: "",
                              newerFormat: false, isUnseen: false)
        let section = SharedSection(ownerKey: "owner", name: "Sam", zoneNames: ["z"], items: [item])
        #expect(M.Sender(section) == M.Sender(ownerKey: "owner", name: "Sam", recordingCount: 1))
    }

    // MARK: Read from the store

    @Test func readsTheLibrarysUnnamedVoicesAndPeople() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.askKaran)
        let recordings = try h.context.fetch(FetchDescriptor<Recording>())
        let names = [Seeds.ID.karan: "Karan", Seeds.ID.liam: "Liam"]
        let voices = M.unnamedVoices(in: recordings, profileNames: names)
        let d = try #require(voices.first { $0.recordingID == Seeds.ID.recordingD })
        #expect(d.key == "S2" && d.title == "Karan?" && d.seconds == 11.5 && !d.isDiscarded)
        let c = try #require(voices.first { $0.recordingID == Seeds.ID.recordingC })
        #expect(c.key == "S2" && c.title == "Speaker 2" && c.seconds == 42)
        // Named and auto-labelled voices are never here.
        #expect(!voices.contains { $0.recordingID == Seeds.ID.recordingA || $0.recordingID == Seeds.ID.recordingB })

        let karan = try h.store.profile(Seeds.ID.karan)
        let person = M.person(karan, spaceIDs: [], localChannel: CaptureChannel.ipad)
        #expect(person.id == Seeds.ID.karan && person.name == "Karan" && person.recordingCount == karan.recordingCount)
        #expect(person.needsResample, "no sample at all heard on an iPad")
        #expect(person.spaceIDs.isEmpty && person.autoLabel == karan.autoLabel)
    }

    /// People counts each voice's recordings in one pass (performance, 2026-12-17): the same numbers as
    /// `VoiceProfile.recordingCount`, which walks each voice's speakers.
    @Test func recordingCountsInOnePassMatchEachVoicesOwnCount() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.library)
        let recordings = try h.context.fetch(FetchDescriptor<Recording>())
        let counts = M.recordingCounts(in: recordings)
        let profiles = try h.context.fetch(FetchDescriptor<VoiceProfile>())
        #expect(!profiles.isEmpty)
        for p in profiles {
            #expect((counts[p.id] ?? 0) == p.recordingCount, "\(p.name)")
            #expect(M.person(p, spaceIDs: [], localChannel: nil, recordingCount: counts[p.id] ?? 0).recordingCount
                        == p.recordingCount)
        }
        #expect(profiles.contains { (counts[$0.id] ?? 0) > 0 })
    }

    @Test func aPersonsSpacesAreTheirTagsThatAreSpaces() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.library)
        let karan = try h.store.profile(Seeds.ID.karan)
        let space = UUID(), tag = UUID()
        karan.tagIDs = [space, tag]
        #expect(M.person(karan, spaceIDs: [space], localChannel: nil).spaceIDs == [space])
    }
}
