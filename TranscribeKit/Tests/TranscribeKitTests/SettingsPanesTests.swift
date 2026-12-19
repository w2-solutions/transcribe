import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The Mac Settings window's sidebar (`settings-redesign.md` "Mac"): the panes, their groups and order, each row's
/// suffix, and the pane a notice, a page or an overview row opens.
@Suite("SettingsPanes")
struct SettingsPanesTests {
    /// The glass build's sidebar: 11 panes by job; Shortcuts and Models are no longer rows of their own.
    @Test func theElevenShownPanesInSidebarOrder() {
        #expect(SettingsPanes.all == [.overview, .recording, .calls, .alwaysOn, .dictation, .summaries, .iCloud,
                                      .sharing, .claude, .general, .about])
        #expect(SettingsPanes.all.count == 11)
        #expect(Set(SettingsPanes.all).count == 11)
        #expect(Set(SettingsPanes.all) == Set(MacSettingsPane.allCases).subtracting([.shortcuts, .models]))
        #expect(MacSettingsPane.iCloud.rawValue == "icloud")
    }

    @Test func theGroupsAndTheirHeadings() {
        #expect(SettingsPanes.groups.map(\.heading) == [nil, "Record", "Dictate", "After recording", "Your data", "App"])
        #expect(SettingsPanes.groups.map { $0.panes.map(\.title) } == [
            ["Overview"],
            ["Recording", "Calls", "Always-on"],
            ["Dictation"],
            ["Summaries & Models"],
            ["iCloud", "Sharing", "AI app access"],
            ["General", "About"],
        ])
    }

    /// The `settings.pane.<raw>` ids of `AX+Settings.swift`; every raw value an older build stored still decodes.
    @Test func rawValuesAreTheIDSuffixes() {
        #expect(SettingsPanes.all.map(\.rawValue) == ["overview", "recording", "calls", "alwaysOn", "dictation",
                                                      "summaries", "icloud", "sharing", "claude", "general", "about"])
        for raw in ["overview", "icloud", "sharing", "claude", "recording", "alwaysOn", "shortcuts", "dictation",
                    "models", "summaries", "general", "about", "calls"] {
            #expect(MacSettingsPane(rawValue: raw) != nil, "\(raw)")
        }
        #expect(MacSettingsPane.allCases.count == 13)
        #expect(Set(MacSettingsPane.allCases.map(\.systemImage)).count == MacSettingsPane.allCases.count)
    }

    /// Every pane maps to one the sidebar shows; a shown pane is itself.
    @Test func everyPaneMapsToAShownPane() {
        for pane in MacSettingsPane.allCases {
            let shown = SettingsPanes.shown(pane)
            #expect(SettingsPanes.all.contains(shown), "\(pane)")
            #expect(SettingsPanes.shown(shown) == shown, "\(pane)")
        }
        for pane in SettingsPanes.all { #expect(SettingsPanes.shown(pane) == pane, "\(pane)") }
        #expect(SettingsPanes.shown(.shortcuts) == .general)
        #expect(SettingsPanes.shown(.models) == .summaries)
    }

    @Test func theSegmentAPaneOpens() {
        #expect(SettingsPanes.segment(for: .models) == .models)
        #expect(SettingsPanes.segment(for: .summaries) == .summaries)
        for pane in MacSettingsPane.allCases where pane != .models && pane != .summaries {
            #expect(SettingsPanes.segment(for: pane) == nil, "\(pane)")
        }
        #expect(SummariesSegment.allCases.map(\.title) == ["Summaries", "Models"])
        #expect(SummariesSegment.allCases.map(\.rawValue) == ["summaries", "models"])
    }

    @Test func titlesAndSubtitles() {
        #expect(MacSettingsPane.claude.title == "AI app access")
        #expect(MacSettingsPane.summaries.title == "Summaries & Models")
        #expect(MacSettingsPane.calls.title == "Calls")
        #expect(MacSettingsPane.alwaysOn.title == "Always-on")
        #expect(MacSettingsPane.models.title == "Models" && MacSettingsPane.shortcuts.title == "Shortcuts")
        #expect(MacSettingsPane.claude.subtitle
                == "Claude and other MCP apps on this Mac. Read-only, and off until you turn it on.")
        #expect(MacSettingsPane.calls.subtitle == "Transcribe can offer to record when a call starts in another app.")
        #expect(MacSettingsPane.overview.subtitle
                == "What Transcribe does on this Mac, what is on, and where your recordings go.")
        for pane in MacSettingsPane.allCases {
            #expect(!pane.subtitle.isEmpty && pane.subtitle.hasSuffix("."), "\(pane)")
            #expect(pane.subtitle == SettingsPanes.shown(pane).subtitle, "\(pane)")
            #expect(!pane.subtitle.lowercased().contains("meeting"), "\(pane)")
        }
    }

    @Test func searchFindsAPaneByTitleOrKeyword() {
        for pane in SettingsPanes.all {
            #expect(SettingsPanes.matches(pane, search: ""), "\(pane)")
            #expect(SettingsPanes.matches(pane, search: "   "), "\(pane)")
            #expect(SettingsPanes.matches(pane, search: pane.title.uppercased()), "\(pane)")
        }
        func found(_ search: String) -> [MacSettingsPane] {
            SettingsPanes.all.filter { SettingsPanes.matches($0, search: search) }
        }
        #expect(found("calls") == [.calls])
        #expect(found("mcp") == [.claude])
        #expect(found("filler") == [.general])
        #expect(found("ollama") == [.summaries])
        #expect(found("word list") == [.dictation])
        #expect(found("keyboard shortcuts") == [.general])
        #expect(found("zzzz").isEmpty)
        #expect(found("sync audio") == [.iCloud], "every word must be found")
        #expect(SettingsPanes.searchPrompt == "Search Settings")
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
        #expect(suffixes == [nil, nil, nil, "On", nil, nil, "On", "2 people", "On", nil, "Update"])
        #expect(SettingsPanes.suffix(for: .about, rows: rows) == SettingsPanes.Suffix(text: "Update", isBadge: true))
        #expect(SettingsPanes.suffix(for: .iCloud, rows: rows)?.isBadge == false)
        #expect(SettingsPanes.suffix(for: .about, rows: Self.boardRows(update: nil))
                == SettingsPanes.Suffix(text: "0.8.0"), "the version, not a badge")
    }

    /// Calls and Dictation take their suffix from the input: "On" / "Off", and the hold-to-talk key.
    @Test func callsAndDictationSuffixes() {
        var input = SettingsOverview.Input(platform: .mac, appVersion: "0.15.0", build: "412")
        let rows = SettingsOverview.rows(input)
        #expect(SettingsPanes.suffix(for: .calls, rows: rows, input: input) == SettingsPanes.Suffix(text: "On"))
        #expect(SettingsPanes.suffix(for: .dictation, rows: rows, input: input) == nil, "the shortcut is Off")
        input.askToRecordCalls = false
        input.dictateKey = "fn X"
        #expect(SettingsPanes.suffix(for: .calls, rows: rows, input: input)?.text == "Off")
        #expect(SettingsPanes.suffix(for: .dictation, rows: rows, input: input) == SettingsPanes.Suffix(text: "fn X"))
        #expect(SettingsPanes.suffix(for: .about, rows: rows, input: input)?.text == "0.15.0")
        #expect(SettingsPanes.suffix(for: .recording, rows: rows, input: input) == nil)
        // Without the input the two show none, as before.
        #expect(SettingsPanes.suffix(for: .calls, rows: rows) == nil)
        #expect(SettingsPanes.suffix(for: .dictation, rows: rows) == nil)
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
        #expect(SettingsPanes.all.compactMap(SettingsPanes.area(of:)) == [.alwaysOn, .icloud, .sharing, .claude, .about])
    }

    // MARK: What opens which pane

    @Test func thePaneANoticeOpens() {
        #expect(SettingsPanes.pane(for: NowCardNotice.iCloudDecision) == .iCloud)
        #expect(SettingsPanes.pane(for: NowCardNotice.syncPaused) == .iCloud)
        #expect(SettingsPanes.pane(for: NowCardNotice.shortcutsNeedPermission) == .dictation)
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
        #expect(SettingsPanes.next(after: .overview) == .recording)
        #expect(SettingsPanes.next(after: .alwaysOn) == .dictation, "across a heading")
        #expect(SettingsPanes.next(after: .claude) == .general)
        #expect(SettingsPanes.next(after: .about) == .about)
        #expect(SettingsPanes.previous(before: .about) == .general)
        #expect(SettingsPanes.previous(before: .recording) == .overview)
        #expect(SettingsPanes.previous(before: .overview) == .overview)
        var pane = MacSettingsPane.overview
        var walked = [pane]
        for _ in 0..<20 {
            pane = SettingsPanes.next(after: pane)
            if walked.last != pane { walked.append(pane) }
        }
        #expect(pane == .about)
        #expect(walked == SettingsPanes.all, "the arrows walk the 11")
        // From a pane that shows inside another, the walk goes on from the one that holds it.
        #expect(SettingsPanes.next(after: .models) == .iCloud)
        #expect(SettingsPanes.previous(before: .models) == .dictation)
        #expect(SettingsPanes.next(after: .shortcuts) == .about)
        #expect(SettingsPanes.previous(before: .shortcuts) == .claude)
    }

    @Test func theRememberedPane() {
        #expect(SettingsPanes.restored(nil) == .overview)
        #expect(SettingsPanes.restored("dictation") == .dictation)
        #expect(SettingsPanes.restored("icloud") == .iCloud)
        #expect(SettingsPanes.restored("updates") == .overview, "a value this build doesn't know")
        #expect(SettingsPanes.restored("calls") == .calls)
        #expect(SettingsPanes.restored("shortcuts") == .general, "an older build's pane opens the one that holds it")
        #expect(SettingsPanes.restored("models") == .summaries)
    }
}
