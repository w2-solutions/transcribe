import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// Skeleton (workstream 0.3): Settings' state types exist; tranche 1.9 writes the real tests here.
@Suite("SettingsOverview")
struct SettingsOverviewTests {
    @Test func aRowsIDIsItsArea() {
        let row = SettingsOverviewRow(area: .icloud, title: "iCloud", state: "On · Up to date", shortState: "On")
        #expect(row.id == .icloud && !row.isProblem)
        #expect(SettingsArea.allCases.count == 10)
    }
}
