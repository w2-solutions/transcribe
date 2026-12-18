import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// A recording's sections and a tag's description across devices (schema V13, `tag-sections.md`).
    @Suite("Sync: sections and tag descriptions (V13)")
    @MainActor
    struct SyncSectionsTests {
        static let account = "account-1"

        private func server(_ t: TwoDevices, _ id: SyncRecordID) async throws -> SyncRecord {
            try #require(await t.cloud.record(account: Self.account, recordName: id.recordName))
        }

        @Test func sectionsMadeOnOneDeviceReachTheOtherAndARemovalToo() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let tag = try t.a.store.createTag(name: "Budget", emoji: "💰")
            await t.settleBoth()
            let id = try t.a.store.addSection(recordingID: t.r1, start: 12, title: "Numbers")
            try t.a.store.updateSection(recordingID: t.r1, sectionID: id, title: nil, tagIDs: [tag])
            await t.settleBoth()

            let onB = try #require(t.b.recording(t.r1)).sections
            #expect(onB.sections.count == 1 && onB.sections[0].title == "Numbers" && onB.sections[0].tagIDs == [tag])
            // Sections are never the recording's tags.
            #expect(!(try #require(t.b.recording(t.r1)).tagIDSet.contains(tag)))
            let record = try await server(t, SyncRecordID(type: .recording, entityID: t.r1))
            #expect(record.fields["sections"]?.bytesValue != nil)

            try t.b.store.removeSection(recordingID: t.r1, sectionID: id)
            await t.settleBoth()
            #expect(try #require(t.a.recording(t.r1)).sections.sections.isEmpty)
            #expect(try #require(t.a.recording(t.r1)).sectionsData != nil, "a clear is a value")
        }

        @Test func aRecordWithoutSectionsNeverClearsThem() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            _ = try t.a.store.addSection(recordingID: t.r1, start: 0, title: "Intro")
            await t.settleBoth()
            // A change of another group on the other device leaves the sections as they are.
            try t.b.store.rename(id: t.r1, title: "Standup")
            await t.settleBoth()
            #expect(try #require(t.a.recording(t.r1)).sections.sections.map(\.title) == ["Intro"])
            #expect(try #require(t.b.recording(t.r1)).sections.sections.map(\.title) == ["Intro"])
        }

        @Test func aDescriptionSyncsAndTheAINeverOverwritesOneTypedByHand() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let tag = try t.a.store.createTag(name: "Clients", emoji: "💼")
            try t.a.store.setTagDescription(id: tag, text: "Calls with clients about their projects.")
            await t.settleBoth()
            let onB = try t.b.store.folder(tag)
            #expect(onB.tagDescription == "Calls with clients about their projects.")
            #expect(try t.b.store.writeTagDescriptionByAI(id: tag, text: "Something else.", basedOn: 4, replacingHand: false) == false)
            #expect(try t.b.store.writeTagDescriptionByAI(id: tag, text: "Client calls.", basedOn: 4, replacingHand: true))
            await t.settleBoth()
            #expect(try t.a.store.folder(tag).tagDescription == "Client calls.")
            #expect(try t.a.store.folder(tag).storedDescription?.byHand == false)

            try t.a.store.setTagDescription(id: tag, text: "")
            await t.settleBoth()
            #expect(try t.b.store.folder(tag).tagDescription == nil)
            #expect(try t.b.store.folder(tag).storedDescription?.byHand == true, "a clear by hand stops the AI")
        }

        @Test func mergingTagsMovesSectionTagsAndKeepsADescription() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let old = try t.a.store.createTag(name: "Money", emoji: "💰")
            let keep = try t.a.store.createTag(name: "Budget", emoji: "💰")
            try t.a.store.setTagDescription(id: old, text: "Spending.")
            let s = try t.a.store.addSection(recordingID: t.r1, start: 5, title: "Costs")
            try t.a.store.updateSection(recordingID: t.r1, sectionID: s, title: nil, tagIDs: [old])
            try t.a.store.renameTag(id: old, name: "💰 Budget")   // onto a taken name: merges into Budget
            #expect(try #require(t.a.recording(t.r1)).sections.sections[0].tagIDs == [keep])
            #expect(try t.a.store.folder(keep).tagDescription == "Spending.")
            try t.a.store.deleteTag(id: keep)
            #expect(try #require(t.a.recording(t.r1)).sections.sections[0].tagIDs.isEmpty)
        }
    }
}
