import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The Voices screen's tag chips, filter and "Group by tag" (V11, `voice-tags.md`), built as the Library's, and the
/// tag wording that names voices. Runs on the `library` seed's tags (Work, Personal, Ideas) and voices.
@Suite("Tags: the Voices screen")
@MainActor
struct VoiceTagGroupingTests {
    typealias ID = Seeds.ID

    func seeded() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
    }

    func tags(_ h: WP3Harness) throws -> [Folder] { try h.context.fetch(FetchDescriptor<Folder>()) }

    func row(_ name: String, _ tagIDs: [UUID]) -> SavedVoiceRow {
        SavedVoiceRow(id: UUID(), name: name, initial: String(name.prefix(1)), isMe: false, slot: 0, recordingCount: 1,
                      needsResample: false, subtitle: "", bars: [], tagIDs: tagIDs)
    }

    @Test func chipsAreOnlyTheTagsASavedVoiceCarriesInDisplayOrder() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let all = try tags(h)
        #expect(VoiceTagGrouping.chipTags([row("Ana", []), row("Ben", [])], tags: all).isEmpty, "no chip without a voice tag")
        let voices = [row("Ana", [ID.tagWork]), row("Ben", [ID.tagIdeas, ID.tagWork]), row("Cy", [UUID()])]
        // Personal is on no voice; the unknown id names no tag. Ideas sorts before Work.
        #expect(VoiceTagGrouping.chipTags(voices, tags: all).map(\.id) == [ID.tagIdeas, ID.tagWork])
    }

    @Test func aFilterKeepsTheVoicesCarryingTheTagInOrder() {
        let voices = [row("Ana", [ID.tagWork]), row("Ben", [ID.tagIdeas]), row("Cy", [ID.tagWork, ID.tagIdeas])]
        #expect(VoiceTagGrouping.filtered(voices, tagID: nil).map(\.name) == ["Ana", "Ben", "Cy"])
        #expect(VoiceTagGrouping.filtered(voices, tagID: ID.tagWork).map(\.name) == ["Ana", "Cy"])
        #expect(VoiceTagGrouping.filtered(voices, tagID: ID.tagPersonal).isEmpty)
    }

    /// The Library's rules (`LibraryQuery.groupedByTag`): a section per tag holding a voice, in display order; a voice
    /// in every section of its tags; "No tag" last, also for a voice whose only tag has not arrived; no empty section.
    @Test func sectionsFollowTheLibrarysRules() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let voices = [row("Ana", [ID.tagWork, ID.tagIdeas]), row("Ben", [ID.tagIdeas]), row("Cy", []),
                      row("Di", [UUID()])]
        let sections = VoiceTagGrouping.sections(voices, tags: try tags(h))
        #expect(sections.map(\.id) == [ID.tagIdeas, ID.tagWork, nil])
        #expect(sections.map { $0.voices.map(\.name) } == [["Ana", "Ben"], ["Ana"], ["Cy", "Di"]])
        #expect(VoiceTagGrouping.sections([row("Ana", [ID.tagWork])], tags: try tags(h)).map(\.id) == [ID.tagWork],
                "no empty No tag section")
        #expect(VoiceTagGrouping.sections([], tags: try tags(h)).isEmpty)
    }

    @Test func theListModelCarriesEachVoicesTagsAndCountsAreOfVoices() throws {
        let h = try seeded()
        defer { h.cleanup() }
        try h.store.setVoiceTags(profileID: ID.liam, tagIDs: [ID.tagWork])
        try h.store.setVoiceTags(profileID: ID.karan, tagIDs: [ID.tagWork, ID.tagIdeas])
        let profiles = try h.context.fetch(FetchDescriptor<VoiceProfile>())
        let recordings = try h.context.fetch(FetchDescriptor<Recording>())
        let model = VoicesListModel(profiles: profiles, recordings: recordings)
        let byID = Dictionary(uniqueKeysWithValues: model.saved.map { ($0.id, $0) })
        #expect(byID[ID.liam]?.tagIDs == [ID.tagWork])
        #expect(byID[ID.karan]?.tagIDs == [ID.tagWork, ID.tagIdeas].sorted { $0.uuidString < $1.uuidString })
        #expect(VoiceTagGrouping.counts(profiles) == [ID.tagWork: 2, ID.tagIdeas: 1])
        // Recordings' counts are their own: Work is on A and B, Ideas on B.
        #expect(LibraryQuery.tagCounts(recordings)[ID.tagWork] == 2)
    }

    /// The `voiceTags` seed (the UI's screenshots and by-hand runs) gives every kind of section.
    @Test func theVoiceTagsSeedShowsEveryKindOfSection() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.voiceTags)
        let profiles = try h.context.fetch(FetchDescriptor<VoiceProfile>())
        let model = VoicesListModel(profiles: profiles, recordings: try h.context.fetch(FetchDescriptor<Recording>()))
        let all = try tags(h)
        #expect(VoiceTagGrouping.chipTags(model.saved, tags: all).map(\.id) == [ID.tagIdeas, ID.tagPersonal, ID.tagWork])
        let sections = VoiceTagGrouping.sections(model.saved, tags: all)
        #expect(sections.map(\.id) == [ID.tagIdeas, ID.tagPersonal, ID.tagWork, nil])
        #expect(sections.map { $0.voices.map(\.name) } == [["Karan"], ["Tom"], ["Karan", "Tom"], ["Liam"]])
    }

    /// Without a voice carrying the tag every string is exactly as before V11, so the existing prompts never change.
    @Test func tagWordingWithoutVoicesIsUnchanged() {
        #expect(TagCopy.deleteMessage(count: 0, syncOn: true) == "No recordings use it.")
        #expect(TagCopy.deleteMessage(count: 1, syncOn: false) == "It comes off 1 recording. The recording stays.")
        #expect(TagCopy.deleteMessage(count: 3, voiceCount: 0, syncOn: true)
                == "It comes off 3 recordings on all your devices. The recordings stay.")
        #expect(TagCopy.mergeMessage(from: "Wrok", into: "Work") == "Recordings tagged Wrok will be tagged Work instead.")
        let option = TagOption(id: UUID(), name: "💼 Work", count: 2, isApplied: true, createdAt: Date())
        #expect(TagCopy.highlightAnnouncement(option, applies: true) == "Work, applied, 2 recordings")
    }

    @Test func tagWordingNamesVoices() {
        #expect(TagCopy.deleteMessage(count: 0, voiceCount: 1, syncOn: false) == "No recordings use it. It comes off 1 saved voice.")
        #expect(TagCopy.deleteMessage(count: 0, voiceCount: 2, syncOn: true)
                == "No recordings use it. It comes off 2 saved voices on all your devices.")
        #expect(TagCopy.deleteMessage(count: 3, voiceCount: 1, syncOn: true)
                == "It comes off 3 recordings on all your devices. The recordings stay. It also comes off 1 saved voice.")
        #expect(TagCopy.mergeMessage(from: "Wrok", into: "Work", includesVoices: true)
                == "Recordings and voices tagged Wrok will be tagged Work instead.")
        let one = TagOption(id: UUID(), name: "💼 Work", count: 1, isApplied: false, createdAt: Date())
        #expect(TagCopy.highlightAnnouncement(one, applies: true, countsVoices: true) == "Work, not applied, 1 voice")
        #expect(VoiceTagCopy.count(0) == "0 voices" && VoiceTagCopy.count(1) == "1 voice")
        #expect(VoiceTagCopy.sectionAccessibilityLabel("Work", count: 2) == "Work, 2 voices")
        #expect(VoiceTagCopy.sectionAccessibilityLabel(nil, count: 1) == "No tag, 1 voice")
        #expect(VoiceTagCopy.sectionAccessibilityHint(isCollapsed: true) == "Shows these voices")
        #expect(VoiceTagCopy.sectionAccessibilityHint(isCollapsed: false) == "Hides these voices")
        #expect(VoiceTagCopy.showVoicesTagged("Work", mac: false) == "Show voices tagged Work")
        #expect(VoiceTagCopy.showVoicesTagged("Work", mac: true) == "Show Voices Tagged Work")
    }
}
