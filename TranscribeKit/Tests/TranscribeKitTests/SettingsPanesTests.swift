import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The Mac Settings window's sidebar (`settings-redesign.md` "Mac"): the panes, their groups and order, each row's
/// suffix, and the pane a notice, a page or an overview row opens.
@Suite("SettingsPanes")
struct SettingsPanesTests {
    @Test func everyPaneOnceInSidebarOrder() {
        #expect(SettingsPanes.all == [.overview, .iCloud, .sharing, .claude, .recording, .alwaysOn, .shortcuts,
                                      .dictation, .models, .summaries, .general, .about])
        #expect(Set(SettingsPanes.all) == Set(MacSettingsPane.allCases))
        #expect(SettingsPanes.all.count == MacSettingsPane.allCases.count)
        #expect(MacSettingsPane.iCloud.rawValue == "icloud")
    }

    @Test func theGroupsAndTheirHeadings() {
        #expect(SettingsPanes.groups.map(\.heading) == [nil, "Your data", "Recording", "App"])
        #expect(SettingsPanes.groups.map { $0.panes.map(\.title) } == [
            ["Overview"],
            ["iCloud", "Sharing", "AI apps"],
            ["Recording", "Always-on", "Shortcuts", "Dictation"],
            ["Models", "Summaries", "General", "About"],
        ])
    }

    /// The `settings.pane.<raw>` ids of `AX+Settings.swift`.
    @Test func rawValuesAreTheIDSuffixes() {
        #expect(SettingsPanes.all.map(\.rawValue) == ["overview", "icloud", "sharing", "claude", "recording", "alwaysOn",
                                                      "shortcuts", "dictation", "models", "summaries", "general", "about"])
        #expect(Set(MacSettingsPane.allCases.map(\.systemImage)).count == MacSettingsPane.allCases.count)
    }

    // MARK: Suffixes

    static func boardRows(update: String? = "0.8.1") -> [SettingsOverviewRow] {
        var input = SettingsOverview.Input(platform: .mac, appVersion: "0.8.0", build: "412")
        input.syncEnabled = true
        input.syncStatus = .idle(lastSync: nil)
        input.peopleSharedWith = 2
        input.senders = ["Sam"]
        input.claude = .on
        input.alwaysOnSetting = true
        input.alwaysOnStatus = .listening
        input.bufferedSeconds = 48 * 60
        input.availableUpdate = update
        return SettingsOverview.rows(input)
    }

    /// The board's sidebar: iCloud "On", Sharing "2 people", AI apps "On", Always-on "On", About "Update" in accent
    /// blue, nothing on the rest.
    @Test func theBoardsSuffixes() {
        let rows = Self.boardRows()
        let suffixes = SettingsPanes.all.map { SettingsPanes.suffix(for: $0, rows: rows)?.text }
        #expect(suffixes == [nil, "On", "2 people", "On", nil, "On", nil, nil, nil, nil, nil, "Update"])
        #expect(SettingsPanes.suffix(for: .about, rows: rows) == SettingsPanes.Suffix(text: "Update", isBadge: true))
        #expect(SettingsPanes.suffix(for: .iCloud, rows: rows)?.isBadge == false)
        #expect(SettingsPanes.suffix(for: .about, rows: Self.boardRows(update: nil)) == nil)
    }

    @Test func aSuffixCarriesItsProblem() {
        var input = SettingsOverview.Input(platform: .mac, appVersion: "0.8.0")
        input.syncEnabled = true
        input.syncStatus = .paused(.accountChanged)
        let rows = SettingsOverview.rows(input)
        #expect(SettingsPanes.suffix(for: .iCloud, rows: rows) == SettingsPanes.Suffix(text: "On", isProblem: true))
        #expect(SettingsPanes.suffix(for: .sharing, rows: rows) == nil, "no one shared with, nothing shown")
        input.syncEnabled = false
        #expect(SettingsPanes.suffix(for: .sharing, rows: SettingsOverview.rows(input))?.text == "Off")
        #expect(SettingsPanes.suffix(for: .iCloud, rows: []) == nil)
    }

    @Test func whichPanesShowASuffix() {
        #expect(SettingsPanes.all.compactMap(SettingsPanes.area(of:)) == [.icloud, .sharing, .claude, .alwaysOn, .about])
    }

    // MARK: What opens which pane

    @Test func thePaneANoticeOpens() {
        #expect(SettingsPanes.pane(for: NowCardNotice.iCloudDecision) == .iCloud)
        #expect(SettingsPanes.pane(for: NowCardNotice.syncPaused) == .iCloud)
        #expect(SettingsPanes.pane(for: NowCardNotice.shortcutsNeedPermission) == .shortcuts)
        #expect(SettingsPanes.pane(for: NowCardNotice.audioSyncIntro) == nil)
        #expect(SettingsPanes.pane(for: NowCardNotice.updateAvailable(version: "0.8.1")) == nil)
        #expect(SettingsPanes.pane(for: NowCardNotice.macAudioNeedsOK) == nil)
    }

    @Test func thePaneAnOverviewRowOpens() {
        let expected: [SettingsArea: MacSettingsPane] = [
            .device: .recording, .icloud: .iCloud, .sharing: .sharing, .claude: .claude, .alwaysOn: .alwaysOn,
            .recording: .recording, .models: .models, .summaries: .summaries, .general: .general, .about: .about,
            .speechModels: .recording,
        ]
        for area in SettingsArea.allCases { #expect(SettingsPanes.pane(for: area) == expected[area], "\(area)") }
    }

    @Test func thePaneASettingsPageLandsOn() {
        let expected: [SettingsPage: MacSettingsPane] = [
            .icloud: .iCloud, .alwaysOn: .alwaysOn, .troubleshooting: .about, .general: .general,
            .recording: .recording, .shortcuts: .shortcuts, .claude: .claude, .updates: .about, .about: .about,
            .summaries: .summaries, .sharing: .sharing, .models: .models, .summaryInstructions: .summaries,
        ]
        for page in SettingsPage.allCases { #expect(MacSettingsPane(page) == expected[page], "\(page)") }
    }

    // MARK: Keyboard and memory

    @Test func nextAndPreviousStopAtTheEnds() {
        #expect(SettingsPanes.next(after: .overview) == .iCloud)
        #expect(SettingsPanes.next(after: .claude) == .recording, "across a heading")
        #expect(SettingsPanes.next(after: .about) == .about)
        #expect(SettingsPanes.previous(before: .about) == .general)
        #expect(SettingsPanes.previous(before: .recording) == .claude)
        #expect(SettingsPanes.previous(before: .overview) == .overview)
        var pane = MacSettingsPane.overview
        for _ in 0..<20 { pane = SettingsPanes.next(after: pane) }
        #expect(pane == .about)
    }

    @Test func theRememberedPane() {
        #expect(SettingsPanes.restored(nil) == .overview)
        #expect(SettingsPanes.restored("dictation") == .dictation)
        #expect(SettingsPanes.restored("icloud") == .iCloud)
        #expect(SettingsPanes.restored("updates") == .overview, "a value this build doesn't know")
    }
}
