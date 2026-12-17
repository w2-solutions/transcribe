import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Tags on voices as the tag picker shows them (V11, `voice-tags.md`): each voice's tags in the list model, the counts
/// of voices per tag, and the tag wording that names voices. Runs on the `library` seed's tags (Work, Personal, Ideas)
/// and voices.
@Suite("Tags: voices")
@MainActor
struct VoiceTagGroupingTests {
    typealias ID = Seeds.ID

    func seeded() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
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

    /// The `voiceTags` seed (by-hand runs): Karan carries Work and Ideas, Tom Work and Personal, Liam none.
    @Test func theVoiceTagsSeedCountsItsVoices() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try h.seed(.voiceTags)
        let profiles = try h.context.fetch(FetchDescriptor<VoiceProfile>())
        #expect(VoiceTagGrouping.counts(profiles) == [ID.tagWork: 2, ID.tagIdeas: 1, ID.tagPersonal: 1])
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
    }
}
