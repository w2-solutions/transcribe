import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// "What Transcribe can do" (boards S-Mac-Overview and M-FirstLaunch): the Overview's seven rows and the first-launch
/// pane's four.
@Suite("SettingsCapabilities")
struct SettingsCapabilitiesTests {
    /// Board S-Mac-Overview.
    static func board() -> SettingsOverview.Input {
        var input = SettingsOverview.Input(platform: .mac, appVersion: "0.15.0", build: "412")
        input.recordingSource = .both
        input.recordKey = "fn Z"
        input.dictateKey = "fn X"
        input.pastingNeedsPermission = true
        input.askToRecordCalls = true
        input.autoSummaries = true
        input.firstReadyModel = "Apple’s on-device model"
        input.syncEnabled = true
        input.syncStatus = .idle(lastSync: nil)
        input.peopleSharedWith = 1
        return input
    }

    static func row(_ capability: SettingsCapability, _ input: SettingsOverview.Input) -> SettingsCapabilityRow? {
        SettingsCapabilities.overview(input).first { $0.capability == capability }
    }

    @Test func theOverviewBoard() {
        let rows = SettingsCapabilities.overview(Self.board())
        #expect(rows.map(\.capability) == SettingsCapability.allCases)
        #expect(rows.map(\.capability) == [.record, .calls, .dictate, .alwaysOn, .summaries, .aiApps, .syncShare])
        #expect(rows.map(\.title) == ["Record a conversation", "Record calls", "Dictate anywhere", "Keep the last hour",
                                      "Summaries and chat", "Let AI apps read transcripts", "Sync and share"])
        #expect(rows.map(\.state) == ["Ready · Microphone and Mac audio", "On · asks when a call starts",
                                      "Pasting needs a one-time permission", "Off · Always-on",
                                      "On · Apple’s on-device model", "Off · Claude and other MCP apps",
                                      "iCloud on · sharing with 1 person"])
        #expect(rows.map(\.actionTitle) == ["Record", "Change…", "Turn On Pasting…", "Turn On…", "Choose Models",
                                            "Set Up…", "Manage"])
        #expect(rows.map(\.keyCap) == ["fn Z", nil, "fn X", nil, nil, nil, nil])
        #expect(rows.map(\.tone) == [.on, .on, .problem, .off, .on, .off, .on])
        #expect(rows.map(\.isPrimary) == [true, false, false, false, false, false, false], "one primary action")
        #expect(rows.map(\.pane) == [nil, .calls, .dictation, .alwaysOn, .models, .claude, .iCloud])
        #expect(rows.allSatisfy { $0.detail.isEmpty })
        #expect(rows.map(\.id) == rows.map(\.capability))
        #expect(SettingsCapabilities.heading == "What Transcribe can do")
        // Every pane a row opens lands on one the sidebar shows.
        for row in rows {
            if let pane = row.pane { #expect(SettingsPanes.all.contains(SettingsPanes.shown(pane)), "\(row.capability)") }
        }
    }

    @Test func record() {
        var input = Self.board()
        input.recordingSource = .microphone
        input.recordKey = nil
        #expect(Self.row(.record, input)?.state == "Ready · Microphone" && Self.row(.record, input)?.keyCap == nil)
        input.speechModels = .gettingReady(percent: 34)
        #expect(Self.row(.record, input)?.tone == .on, "recording works while setup runs")
        input.speechModels = .failed
        let failed = Self.row(.record, input)
        #expect(failed?.state == "Speech models couldn’t load" && failed?.tone == .problem)
        #expect(failed?.pane == .recording && failed?.isPrimary == false && failed?.actionTitle == "Change…")
    }

    @Test func callsAndDictation() {
        var input = Self.board()
        input.askToRecordCalls = false
        #expect(Self.row(.calls, input)?.state == "Off" && Self.row(.calls, input)?.tone == .off)
        input.pastingNeedsPermission = false
        let ready = Self.row(.dictate, input)
        #expect(ready?.state == "Ready" && ready?.tone == .on && ready?.actionTitle == "Change…" && ready?.keyCap == "fn X")
        input.dictateKey = nil
        let off = Self.row(.dictate, input)
        #expect(off?.state == "Off · no shortcut set" && off?.tone == .off && off?.actionTitle == "Set Up…")
        #expect(off?.keyCap == nil && off?.pane == .dictation)
        input.pastingNeedsPermission = true
        #expect(Self.row(.dictate, input)?.tone == .off, "no shortcut: the permission is not the thing to fix first")
    }

    @Test func alwaysOn() {
        var input = Self.board()
        input.alwaysOnSetting = true
        input.alwaysOnStatus = .listening
        input.bufferedSeconds = 48 * 60
        let listening = Self.row(.alwaysOn, input)
        #expect(listening?.state == "Listening · last 48 min" && listening?.tone == .on)
        #expect(listening?.actionTitle == "Change…")
        input.alwaysOnStatus = .unavailable(.micDenied)
        let denied = Self.row(.alwaysOn, input)
        #expect(denied?.state == "Not available" && denied?.tone == .problem && denied?.actionTitle == "Learn More")
        input.alwaysOnStatus = .unavailable(.noBuiltInMic)
        #expect(Self.row(.alwaysOn, input)?.tone == .off)
    }

    @Test func summaries() {
        var input = Self.board()
        input.firstReadyModel = nil
        let none = Self.row(.summaries, input)
        #expect(none?.state == "On · No model ready" && none?.tone == .problem)
        input.firstReadyModel = SummaryCopy.noModelReady
        #expect(Self.row(.summaries, input)?.tone == .problem)
        input.autoSummaries = false
        input.firstReadyModel = "qwen3:14b on MacBook Pro"
        #expect(Self.row(.summaries, input)?.state == "Off" && Self.row(.summaries, input)?.tone == .off)
        #expect(SettingsPanes.segment(for: Self.row(.summaries, input)?.pane ?? .overview) == .models,
                "Choose Models opens the Models half")
    }

    @Test func aiApps() {
        var input = Self.board()
        input.claude = .on
        let on = Self.row(.aiApps, input)
        #expect(on?.state == "On · reads transcripts on this Mac, never audio" && on?.tone == .on)
        #expect(on?.actionTitle == "Manage")
        input.claudeWaiting = 1
        #expect(Self.row(.aiApps, input)?.state == "On · 1 app waiting")
        input.claude = .unavailable("Ports in use")
        #expect(Self.row(.aiApps, input)?.state == "On · Ports in use" && Self.row(.aiApps, input)?.tone == .problem)
    }

    @Test func syncAndShare() {
        var input = Self.board()
        input.senders = ["Tom"]
        #expect(Self.row(.syncShare, input)?.state == "iCloud on · sharing with 1 person · receiving from Tom")
        input.peopleSharedWith = 0
        input.senders = []
        #expect(Self.row(.syncShare, input)?.state == "iCloud on")
        input.syncStatus = .paused(.noAccount)
        let paused = Self.row(.syncShare, input)
        #expect(paused?.state == "Not signed in" && paused?.tone == .problem && paused?.actionTitle == "Manage")
        input.syncEnabled = false
        let off = Self.row(.syncShare, input)
        #expect(off?.state == "Off" && off?.tone == .off && off?.actionTitle == "Set Up…" && off?.pane == .iCloud)
        input.senders = ["Sam"]
        let receiving = Self.row(.syncShare, input)
        #expect(receiving?.state == "Receiving from Sam" && receiving?.tone == .on && receiving?.pane == .sharing)
    }

    // MARK: First launch

    /// Board M-FirstLaunch: a fresh Mac, nothing turned on, Mac audio not yet explained.
    @Test func theFirstLaunchBoard() {
        var input = SettingsOverview.Input(platform: .mac, appVersion: "0.15.0", build: "412")
        input.recordingSource = .both
        input.macAudioExplained = false
        input.dictateKey = "fn X"
        let rows = SettingsCapabilities.firstLaunch(input)
        #expect(rows.map(\.capability) == [.calls, .dictate, .alwaysOn, .syncShare])
        #expect(rows.map(\.title) == ["Record calls and other apps", "Dictate in any app", "Keep the last hour",
                                      "Sync, share and AI app access"])
        #expect(rows.map(\.detail) == [
            "Mac audio (calls and other apps) is recorded with your microphone. macOS asks once.",
            "Hold fn X and talk. The words are typed where your cursor is.",
            "Always-on keeps the last hour on this Mac, so you can save what was just said.",
            "iCloud sync, sharing with people, and read-only access for Claude and other MCP apps.",
        ])
        #expect(rows.map(\.state) == ["Not allowed yet", "Ready", "Off", "Off"])
        #expect(rows.map(\.actionTitle) == ["Allow Mac Audio…", "Try It", "Learn More", "Set Up…"])
        #expect(rows.map(\.tone) == [.off, .on, .off, .off])
        #expect(rows.map(\.pane) == [nil, .dictation, .alwaysOn, .iCloud])
        #expect(rows.map(\.keyCap) == [nil, "fn X", nil, nil])
        #expect(rows.allSatisfy { !$0.isPrimary })
        #expect(SettingsCapabilities.firstLaunchHeading == "When you want more")
    }

    @Test func firstLaunchStates() {
        var input = SettingsOverview.Input(platform: .mac, appVersion: "0.15.0")
        input.recordingSource = .both
        input.macAudioExplained = true
        var rows = SettingsCapabilities.firstLaunch(input)
        #expect(rows[0].state == "On" && rows[0].tone == .on && rows[0].actionTitle == "Change…")
        #expect(rows[0].pane == .recording)
        #expect(rows[1].state == "Off" && rows[1].actionTitle == "Set Up…", "no dictation shortcut")

        input.recordingSource = .microphone
        input.macAudioExplained = false
        input.dictateKey = "fn X"
        input.pastingNeedsPermission = true
        input.alwaysOnSetting = true
        input.alwaysOnStatus = .listening
        input.claude = .on
        rows = SettingsCapabilities.firstLaunch(input)
        #expect(rows[0].state == "Off · Microphone only" && rows[0].actionTitle == "Change…")
        #expect(rows[1].state == "Needs a one-time permission" && rows[1].tone == .problem)
        #expect(rows[2].state == "On" && rows[2].tone == .on)
        #expect(rows[3].state == "On" && rows[3].tone == .on, "AI app access is on")
    }
}
