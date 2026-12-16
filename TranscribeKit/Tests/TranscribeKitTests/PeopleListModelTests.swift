import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// Skeleton (workstream 0.3): People's types exist; tranche 1.6 writes the real tests here.
@Suite("PeopleListModel")
struct PeopleListModelTests {
    @Test func limitsAndAnUnnamedVoicesID() {
        #expect(PeopleListModel.unnamedLimit == 5)
        #expect(PeopleListModel.minimumSeconds == 3)
        let id = UUID()
        let voice = PeopleListModel.UnnamedVoice(recordingID: id, key: "S2", ordinal: 2, slot: 2,
                                                 recordedAt: Date(timeIntervalSince1970: 0), recordingDuration: 60,
                                                 seconds: 12)
        #expect(voice.id == "\(id.uuidString)-S2")
        #expect(PeopleListModel.Content().unnamed.isEmpty)
    }
}
