import Foundation
import Testing
@testable import TranscribeCore

/// Launch routes to a Settings page (redesign §5.11): "settings:<page>" opens one page; "settings" alone the root.
@Suite("Launch routes: Settings pages")
struct LaunchRouteTests {
    @Test func settingsAloneStaysTheSettingsRoot() {
        #expect(LaunchRoute("settings") == .settings)
    }

    @Test(arguments: SettingsPage.allCases)
    func settingsPageRouteParsesEveryPage(_ page: SettingsPage) {
        #expect(LaunchRoute("settings:\(page.rawValue)") == .settingsPage(page))
    }

    @Test func settingsPageNamesAreTheSpecsRawValues() {
        #expect(SettingsPage.allCases.map(\.rawValue)
                == ["icloud", "alwaysOn", "troubleshooting", "general", "recording", "shortcuts", "claude", "updates", "about",
                   "summaries"])
    }

    /// Settings → Summaries (M14): the iPhone's root (the section is on it), the Mac's Summaries tab.
    @Test func settingsSummariesOpensTheSummariesPage() {
        #expect(LaunchRoute("settings:summaries") == .settingsPage(.summaries))
        let config = LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_ROUTE": "settings:summaries"])
        #expect(config.route == .settingsPage(.summaries))
    }

    @Test(arguments: ["settings:nowhere", "settings:iCloud", "settings:alwayson", "settings:icloud:extra"])
    func unknownSettingsPagesAreNoRoute(_ raw: String) {
        #expect(LaunchRoute(raw) == nil)
    }

    @Test func theRouteComesFromTheEnvironment() {
        let config = LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_ROUTE": "settings:alwaysOn"])
        #expect(config.route == .settingsPage(.alwaysOn))
    }
}
