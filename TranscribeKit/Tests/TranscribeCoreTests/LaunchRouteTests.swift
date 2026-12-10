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
                   "summaries", "sharing", "models", "summaryInstructions"])
    }

    /// Settings → Summaries (M14): the iPhone's root (the section is on it), the Mac's Summaries tab.
    @Test func settingsSummariesOpensTheSummariesPage() {
        #expect(LaunchRoute("settings:summaries") == .settingsPage(.summaries))
        let config = LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_ROUTE": "settings:summaries"])
        #expect(config.route == .settingsPage(.summaries))
    }

    /// Settings → Sharing (M22): the iPhone's Sharing page, the Mac's Sharing tab.
    @Test func settingsSharingOpensTheSharingPage() {
        #expect(LaunchRoute("settings:sharing") == .settingsPage(.sharing))
        let config = LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_ROUTE": "settings:sharing"])
        #expect(config.route == .settingsPage(.sharing))
        #expect(LaunchRoute("settings:Sharing") == nil)
    }

    @Test(arguments: ["settings:nowhere", "settings:iCloud", "settings:alwayson", "settings:icloud:extra"])
    func unknownSettingsPagesAreNoRoute(_ raw: String) {
        #expect(LaunchRoute(raw) == nil)
    }

    @Test func theRouteComesFromTheEnvironment() {
        let config = LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_ROUTE": "settings:alwaysOn"])
        #expect(config.route == .settingsPage(.alwaysOn))
    }

    /// The chat panel (M16): "chat:latest" or a library index opens that transcript with its chat; a bare "chat" or
    /// one with more parts is no route.
    @Test func chatLatestOpensTheTranscriptsChat() {
        #expect(LaunchRoute("chat:latest") == .chat("latest"))
        #expect(LaunchRoute("chat:2") == .chat("2"))
        #expect(LaunchRoute("chat") == nil)
        #expect(LaunchRoute("chat:latest:extra") == nil)
        let config = LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_ROUTE": "chat:latest"])
        #expect(config.route == .chat("latest"))
    }

    /// Shared with me (M24): "shared" opens the list, "shared:<n>" the n-th copy in it (from 0); anything else after
    /// "shared" is no route.
    @Test func sharedOpensSharedWithMeAndSharedNAnItem() {
        #expect(LaunchRoute("shared") == .sharedWithMe)
        #expect(LaunchRoute("shared:1") == .sharedItem(1))
        #expect(LaunchRoute("shared:0") == .sharedItem(0))
        #expect(LaunchRoute("shared:-1") == nil)
        #expect(LaunchRoute("shared:latest") == nil)
        #expect(LaunchRoute("shared:1:extra") == nil)
        let config = LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_ROUTE": "shared:1"])
        #expect(config.route == .sharedItem(1))
    }
}
