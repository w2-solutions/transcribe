import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// Skeleton (workstream 0.3): the Mac pane list exists; tranche 1.9 extends these tests.
@Suite("SettingsPanes")
struct SettingsPanesTests {
    @Test func everyPaneOnceInSidebarOrder() {
        #expect(SettingsPanes.all == [.overview, .iCloud, .sharing, .claude, .recording, .alwaysOn, .shortcuts,
                                      .dictation, .summaries, .general, .about])
        #expect(Set(SettingsPanes.all) == Set(MacSettingsPane.allCases))
        #expect(MacSettingsPane.iCloud.rawValue == "icloud")
    }
}
