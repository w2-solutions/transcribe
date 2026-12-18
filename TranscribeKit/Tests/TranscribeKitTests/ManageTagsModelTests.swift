import Foundation
import Testing
@testable import TranscribeKit

@Suite("Manage Tags") struct ManageTagsModelTests {
    let a = UUID(), b = UUID(), c = UUID()

    @Test func theDetailShowsTheChosenTagWhileItIsListedElseTheFirst() {
        #expect(ManageTagsModel.shown(b, in: [a, b, c]) == b)
        #expect(ManageTagsModel.shown(UUID(), in: [a, b, c]) == a)
        #expect(ManageTagsModel.shown(nil, in: [c, a]) == c)
        #expect(ManageTagsModel.shown(a, in: []) == nil)
    }

    @Test func afterADeleteTheNextTagShowsElseThePrevious() {
        #expect(ManageTagsModel.afterRemoving(a, from: [a, b, c]) == b)
        #expect(ManageTagsModel.afterRemoving(c, from: [a, b, c]) == b)
        #expect(ManageTagsModel.afterRemoving(a, from: [a]) == nil)
        #expect(ManageTagsModel.afterRemoving(UUID(), from: [b, c]) == b)
    }

    @Test func aTagMergesIntoAnyOtherTag() {
        let now = Date()
        let options = [TagOption(id: a, name: "💼 Work", createdAt: now),
                       TagOption(id: b, name: "💡 Ideas", createdAt: now),
                       TagOption(id: c, name: "🏠 Home", createdAt: now)]
        #expect(ManageTagsModel.mergeTargets(for: b, in: options).map(\.id) == [a, c])
    }

    @Test func theMacSheetFollowsTheListBetweenAFloorAndACeiling() {
        #expect(ManageTagsMacSize.height(rows: 0) == ManageTagsMacSize.minHeight)
        #expect(ManageTagsMacSize.height(rows: 3) == ManageTagsMacSize.minHeight)
        let ten = ManageTagsMacSize.height(rows: 10)
        #expect(ten > ManageTagsMacSize.minHeight && ten < ManageTagsMacSize.maxHeight)
        #expect(ManageTagsMacSize.height(rows: 11) - ten == ManageTagsMacSize.rowHeight)
        #expect(ManageTagsMacSize.height(rows: 500) == ManageTagsMacSize.maxHeight)
    }

    @Test func usageSaysWhatATagIsOn() {
        #expect(TagCopy.usage(recordings: 0, voices: 0) == "Not used yet")
        #expect(TagCopy.usage(recordings: 1, voices: 0) == "1 recording")
        #expect(TagCopy.usage(recordings: 3, voices: 1) == "3 recordings · 1 voice")
        #expect(TagCopy.usage(recordings: 0, voices: 2) == "2 voices")
    }
}
