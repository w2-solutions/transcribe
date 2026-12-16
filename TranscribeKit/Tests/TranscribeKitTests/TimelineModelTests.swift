import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// Skeleton (workstream 0.3): the timeline's types exist; tranche 1.1 writes the real tests here.
@Suite("TimelineModel")
struct TimelineModelTests {
    @Test func groupingsAndWhose() {
        #expect(TimelineGrouping.allCases == [.day, .week, .month, .year])
        #expect(TimelineGrouping.day.title == "Day")
        #expect(WhoseFilter.allCases == [.all, .mine, .sharedWithMe])
    }

    @Test func anOwnItemsIdAndDate() {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 1_000)
        let item = TimelineItem.own(TimelineRecording(id: id, createdAt: date, title: "Weekly sync", duration: 60,
                                                      preview: ""))
        #expect(item.id == "recording:\(id.uuidString)")
        #expect(item.createdAt == date && item.title == "Weekly sync" && !item.isShared)
        #expect(TimelineSection(start: date, heading: "Today", rows: [TimelineRow(item: item, time: "2:24 pm")]).count == 1)
    }
}
