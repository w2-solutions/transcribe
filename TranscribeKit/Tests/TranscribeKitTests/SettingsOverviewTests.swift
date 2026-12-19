import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Settings' state text (`settings-redesign.md` "State text"): every state of the table, the problem states, the Mac
/// sidebar's short forms, the first ready model and the sharing forms.
@Suite("SettingsOverview")
struct SettingsOverviewTests {
    static func iPhone() -> SettingsOverview.Input {
        SettingsOverview.Input(platform: .iPhone, appVersion: "0.8.0", build: "412")
    }

    static func mac() -> SettingsOverview.Input {
        SettingsOverview.Input(platform: .mac, appVersion: "0.8.0", build: "412")
    }

    static func row(_ area: SettingsArea, _ input: SettingsOverview.Input) -> SettingsOverviewRow? {
        SettingsOverview.rows(input).first { $0.area == area }
    }

    /// The board's library: sync on and up to date, two people, receiving from Sam, always-on listening for 48 min,
    /// Apple’s model ready on this iPhone.
    static func boardInput(_ base: SettingsOverview.Input) -> SettingsOverview.Input {
        var input = base
        input.syncEnabled = true
        input.syncStatus = .idle(lastSync: nil)
        input.peopleSharedWith = 2
        input.senders = ["Sam"]
        input.alwaysOnSetting = true
        input.alwaysOnStatus = .listening
        input.bufferedSeconds = 48 * 60
        input.firstReadyModel = "Apple’s model on this iPhone"
        input.claude = .on
        return input
    }

    @Test func aRowsIDIsItsArea() {
        let row = SettingsOverviewRow(area: .icloud, title: "iCloud", state: "On · Up to date", shortState: "On")
        #expect(row.id == .icloud && !row.isProblem)
        #expect(SettingsArea.allCases.count == 11)
    }

    // MARK: Order and titles

    @Test func theIPhoneBoard() {
        let rows = SettingsOverview.rows(Self.boardInput(Self.iPhone()))
        #expect(rows.map(\.area) == [.device, .icloud, .sharing, .alwaysOn, .recording, .models, .summaries, .general,
                                     .about])
        #expect(rows.map(\.title) == ["This iPhone", "iCloud", "Sharing", "Always-on", "Recording",
                                      "Models", "Summaries & Models", "General", "About"])
        #expect(rows.map(\.state) == ["All audio is processed on this device.", "On · Up to date",
                                      "2 people · Receiving from Sam", "Listening", "Language and speakers",
                                      "Apple’s model on this iPhone", "On", "Appearance and copying", "Version 0.8.0"])
        #expect(rows.allSatisfy { !$0.isProblem })
        #expect(SettingsOverview.whereRows(rows).map(\.area) == [.device, .icloud, .sharing])
        #expect(SettingsOverview.listRows(rows).map(\.area) == [.alwaysOn, .recording, .models, .summaries, .general, .about])
    }

    @Test func theMacBoard() {
        let rows = SettingsOverview.rows(Self.boardInput(Self.mac()))
        #expect(rows.map(\.area) == [.device, .icloud, .sharing, .claude, .speechModels, .alwaysOn, .about])
        #expect(rows.map(\.title) == ["This Mac", "iCloud", "Sharing", "AI app access", "Speech models",
                                      "Always-on", "Version"])
        #expect(rows.map(\.state) == ["All audio is processed on this device.", "On · Up to date",
                                      "2 people · Receiving from Sam", "On · reads transcripts on this Mac, never audio",
                                      "Parakeet TDT v3 · Ready", "Listening · last 48 min", "0.8.0 (412)"])
        #expect(SettingsOverview.whereRows(rows).map(\.area) == [.device, .icloud, .sharing, .claude])
        #expect(SettingsOverview.listRows(rows).map(\.area) == [.speechModels, .alwaysOn, .about])
        // The sidebar's suffixes on the board.
        #expect(rows.map(\.shortState) == [nil, "On", "2 people", "On", nil, "On", "0.8.0"])
    }

    @Test func theCardsHeading() {
        #expect(SettingsOverview.whereTitle == "Where your recordings are")
        #expect(SettingsOverview.whereSubtitle(.iPhone) == "This iPhone, your iCloud and people you share with")
        #expect(SettingsOverview.whereSubtitle(.mac) == "This Mac, your iCloud and people you share with")
        var iPad = Self.iPhone()
        iPad.platform = .iPad
        #expect(Self.row(.device, iPad)?.title == "This iPad")
    }

    @Test func theSkeletonInitAndIsMac() {
        var input = SettingsOverview.Input(isMac: true, appVersion: "0.8.0")
        #expect(input.platform == .mac && input.isMac && input.build.isEmpty)
        input.isMac = false
        #expect(input.platform == .iPhone)
        #expect(SettingsOverview.Input(isMac: false, appVersion: "1").platform == .iPhone)
    }

    @Test func eachAreaOpensItsPage() {
        #expect(SettingsArea.device.page == .recording)
        #expect(SettingsArea.speechModels.page == .recording)
        #expect(SettingsArea.icloud.page == .icloud)
        #expect(SettingsArea.sharing.page == .sharing)
        #expect(SettingsArea.claude.page == .claude)
        #expect(SettingsArea.alwaysOn.page == .alwaysOn)
        #expect(SettingsArea.recording.page == .recording)
        #expect(SettingsArea.summaries.page == .summaries)
        #expect(SettingsArea.models.page == .models)
        #expect(SettingsArea.general.page == .general)
        #expect(SettingsArea.about.page == .about)
    }

    // MARK: iCloud

    static func icloud(_ status: SyncStatus?, enabled: Bool = true) -> SettingsOverviewRow? {
        var input = iPhone()
        input.syncEnabled = enabled
        input.syncStatus = status
        return row(.icloud, input)
    }

    @Test func icloudStates() {
        let cases: [(SyncStatus?, Bool, String, String, Bool)] = [
            (.idle(lastSync: Date()), false, "Off", "Off", false),
            (nil, true, "Off", "Off", false),
            (.off, true, "Off", "Off", false),
            (.idle(lastSync: nil), true, "On · Up to date", "On", false),
            (.idle(lastSync: Date(timeIntervalSince1970: 0)), true, "On · Up to date", "On", false),
            (.syncing(pending: 3), true, "On · Syncing…", "On", false),
            (.joining("Adding 4 items to iCloud…"), true, "On · Syncing…", "On", false),
            (.paused(.noAccount), true, "Not signed in", "On", true),
            (.paused(.accountChanged), true, "On · Needs a decision", "On", true),
            (.paused(.massDelete), true, "On · Needs a decision", "On", true),
            (.paused(.quotaFull), true, "On · iCloud storage is full", "On", true),
            (.paused(.needsUpdate), true, "On · Update Transcribe to sync", "On", true),
            (.paused(.zoneRemoved), true, "On · Paused", "On", true),
            (.paused(.restricted), true, "On · Paused", "On", true),
        ]
        for (status, enabled, state, short, problem) in cases {
            let row = Self.icloud(status, enabled: enabled)
            #expect(row?.state == state, "\(String(describing: status)) \(enabled)")
            #expect(row?.shortState == short, "\(String(describing: status)) \(enabled)")
            #expect(row?.isProblem == problem, "\(String(describing: status)) \(enabled)")
        }
    }

    // MARK: Sharing

    static func sharing(sync: Bool = true, people: Int, senders: [String]) -> SettingsOverviewRow? {
        var input = mac()
        input.syncEnabled = sync
        input.syncStatus = sync ? .idle(lastSync: nil) : .off
        input.peopleSharedWith = people
        input.senders = senders
        return row(.sharing, input)
    }

    @Test func sharingStatesWithSyncOn() {
        let cases: [(Int, [String], String, String?)] = [
            (0, [], "No one yet", nil),
            (1, [], "1 person", "1 person"),
            (2, [], "2 people", "2 people"),
            (2, ["Sam"], "2 people · Receiving from Sam", "2 people"),
            (1, ["Sam", "Dana"], "1 person · Receiving from Sam and Dana", "1 person"),
            (2, ["Sam", "Dana", "Priya"], "2 people · Receiving from 3 people", "2 people"),
            (0, ["Sam"], "Receiving from Sam", nil),
            (0, ["Sam", "Dana"], "Receiving from Sam and Dana", nil),
            (0, ["Sam", "Dana", "Priya"], "Receiving from 3 people", nil),
            (0, ["Someone"], "Receiving from Someone", nil),
        ]
        for (people, senders, state, short) in cases {
            let row = Self.sharing(people: people, senders: senders)
            #expect(row?.state == state, "\(people) \(senders)")
            #expect(row?.shortState == short, "\(people) \(senders)")
            #expect(row?.isProblem == false)
            #expect(row?.title == "Sharing")
        }
    }

    @Test func sharingNeedsICloud() {
        let none = Self.sharing(sync: false, people: 0, senders: [])
        #expect(none?.state == "Needs iCloud" && none?.shortState == "Off" && none?.isProblem == false)
        let paused = Self.sharing(sync: false, people: 2, senders: ["Sam"])
        #expect(paused?.state == "Needs iCloud" && paused?.shortState == "Off")
        #expect(paused?.isProblem == true, "the people shared with stop getting changes")
        let receivingOnly = Self.sharing(sync: false, people: 0, senders: ["Sam"])
        #expect(receivingOnly?.state == "Receiving from Sam" && receivingOnly?.shortState == "Off")
        #expect(receivingOnly?.isProblem == false)
    }

    // MARK: Claude

    @Test func claudeStates() {
        func claude(_ state: SettingsOverview.ClaudeState, waiting: Int = 0) -> SettingsOverviewRow? {
            var input = Self.mac()
            input.claude = state
            input.claudeWaiting = waiting
            return Self.row(.claude, input)
        }
        #expect(claude(.off)?.state == "Off" && claude(.off)?.shortState == "Off")
        #expect(claude(.off, waiting: 2)?.state == "Off", "nothing waits while it is off")
        #expect(claude(.on)?.state == "On · reads transcripts on this Mac, never audio")
        #expect(claude(.on)?.shortState == "On" && claude(.on)?.isProblem == false)
        #expect(claude(.on, waiting: 1)?.state == "On · 1 app waiting")
        #expect(claude(.on, waiting: 2)?.state == "On · 2 apps waiting")
        #expect(claude(.starting)?.state == "On · Starting…")
        #expect(claude(.starting, waiting: 1)?.state == "On · 1 app waiting")
        let failed = claude(.unavailable("Ports in use"), waiting: 1)
        #expect(failed?.state == "On · Ports in use" && failed?.shortState == "On" && failed?.isProblem == true)
        #expect(Self.row(.claude, Self.iPhone()) == nil, "the iPhone has no Claude row")
    }

    // MARK: Always-on

    static func alwaysOn(_ base: SettingsOverview.Input, on: Bool = true, status: AlwaysOnStatus,
                         mayChange: Bool = true, keepGoing: Bool = false, kept: TimeInterval = 0,
                         buffered: TimeInterval = 0) -> SettingsOverviewRow? {
        var input = base
        input.alwaysOnSetting = on
        input.alwaysOnStatus = status
        input.alwaysOnMayChange = mayChange
        input.keepGoing = keepGoing
        input.keptSeconds = kept
        input.bufferedSeconds = buffered
        return row(.alwaysOn, input)
    }

    @Test func alwaysOnOnTheIPhoneList() {
        let phone = Self.iPhone()
        let listening = Self.alwaysOn(phone, status: .listening, buffered: 48 * 60)
        #expect(listening?.state == "Listening" && listening?.shortState == "On" && listening?.isProblem == false)
        #expect(listening?.title == "Always-on")
        #expect(SettingsOverview.alwaysOnTitle == "Always-on" && SettingsOverview.alwaysOnDetail == "Keeps the last hour")
        #expect(Self.alwaysOn(phone, status: .listening, keepGoing: true, kept: 600)?.state == "Keep going")
        #expect(Self.alwaysOn(phone, on: false, status: .off)?.state == "Off")
        #expect(Self.alwaysOn(phone, status: .off)?.state == "Off")
        #expect(Self.alwaysOn(phone, on: false, status: .listening)?.state == "Off")
        #expect(Self.alwaysOn(phone, status: .starting)?.state == "Starting…")
        let lowPower = Self.alwaysOn(phone, status: .paused(.lowPower))
        #expect(lowPower?.state == "Paused · Low Power Mode" && lowPower?.shortState == "On" && lowPower?.isProblem == false)
        #expect(Self.alwaysOn(phone, status: .paused(.hot))?.state == "Paused · iPhone is hot")
        #expect(Self.alwaysOn(phone, status: .paused(.recording))?.state == "Paused while recording")
        let needsYou = Self.alwaysOn(phone, status: .needsYou(.call))
        #expect(needsYou?.state == "Paused · open Transcribe to listen" && needsYou?.isProblem == true)
    }

    @Test func alwaysOnOnTheMacOverview() {
        let mac = Self.mac()
        #expect(Self.alwaysOn(mac, status: .listening, buffered: 48 * 60)?.state == "Listening · last 48 min")
        #expect(Self.alwaysOn(mac, status: .listening, buffered: 20)?.state == "Listening · under 1 min")
        #expect(Self.alwaysOn(mac, status: .listening, buffered: 3_600)?.state == "Listening · last hour")
        #expect(Self.alwaysOn(mac, status: .listening, keepGoing: true, kept: 72 * 60)?.state
                == "Keep going · 1 h 12 min kept")
        #expect(Self.alwaysOn(mac, status: .paused(.asleep))?.state == "Paused while the Mac sleeps")
        #expect(Self.alwaysOn(mac, status: .listening)?.shortState == "On")
        #expect(Self.alwaysOn(mac, on: false, status: .off)?.shortState == "Off")
    }

    @Test func alwaysOnNotAvailable() {
        let phone = Self.iPhone()
        let debug = Self.alwaysOn(phone, on: false, status: .off, mayChange: false)
        #expect(debug?.state == "Not available" && debug?.shortState == "Off" && debug?.isProblem == false)
        let noMic = Self.alwaysOn(Self.mac(), status: .unavailable(.noBuiltInMic))
        #expect(noMic?.state == "Not available" && noMic?.isProblem == false)
        let otherCopy = Self.alwaysOn(phone, status: .unavailable(.otherCopy), mayChange: false)
        #expect(otherCopy?.state == "Not available")
        let denied = Self.alwaysOn(phone, status: .unavailable(.micDenied))
        #expect(denied?.state == "Not available" && denied?.isProblem == true, "the user can allow the microphone")
    }

    // MARK: Summaries

    /// Models names the first ready row of the list, else "No model ready" (never a problem); Summaries is On or Off.
    /// Neither is on the Mac Overview.
    @Test func modelsAndSummariesStates() {
        func row(_ area: SettingsArea, auto: Bool = true, first: String?) -> SettingsOverviewRow? {
            var input = Self.iPhone()
            input.autoSummaries = auto
            input.firstReadyModel = first
            return Self.row(area, input)
        }
        #expect(row(.models, first: "Apple’s model on this iPhone")?.state == "Apple’s model on this iPhone")
        #expect(row(.models, first: "qwen3:14b on MacBook Pro")?.state == "qwen3:14b on MacBook Pro")
        #expect(row(.models, first: nil)?.state == "No model ready")
        #expect(row(.models, first: "")?.state == "No model ready")
        #expect(row(.models, first: SummaryCopy.noModelReady)?.state == "No model ready")
        #expect(row(.models, auto: false, first: "qwen3:14b on MacBook Pro")?.state == "qwen3:14b on MacBook Pro",
                "the models stay listed while automatic summaries are off")
        #expect(row(.models, first: nil)?.isProblem == false && row(.models, first: nil)?.shortState == nil)
        #expect(row(.summaries, first: "qwen3:14b on MacBook Pro")?.state == "On")
        #expect(row(.summaries, auto: false, first: "qwen3:14b on MacBook Pro")?.state == "Off")
        #expect(Self.row(.summaries, Self.mac()) == nil, "the Mac Overview has no Summaries row")
        #expect(Self.row(.models, Self.mac()) == nil, "the Mac Overview has no Models row")
    }

    /// The model list's own first ready row is what Settings shows (`ModelListPresentation.firstReady`).
    @Test func theFirstReadyModelNamesItsDevice() {
        #expect(SummaryCopy.modelOnDevice("Apple’s model", device: "this iPhone") == "Apple’s model on this iPhone")
    }

    // MARK: Speech models

    @Test func speechModelsStates() {
        func models(_ state: SettingsOverview.SpeechModelsState) -> SettingsOverviewRow? {
            var input = Self.mac()
            input.speechModels = state
            return Self.row(.speechModels, input)
        }
        #expect(models(.ready)?.state == "Parakeet TDT v3 · Ready" && models(.ready)?.isProblem == false)
        #expect(models(.gettingReady(percent: 60))?.state == "Getting ready · 60%")
        #expect(models(.gettingReady(percent: 0))?.state == "Getting ready · 0%")
        #expect(models(.gettingReady(percent: 140))?.state == "Getting ready · 100%")
        #expect(models(.gettingReady(percent: nil))?.state == "Getting ready")
        #expect(models(.failed)?.state == "Couldn't load" && models(.failed)?.isProblem == true)
        #expect(models(.ready)?.shortState == nil)
        #expect(Self.row(.speechModels, Self.iPhone()) == nil)
    }

    // MARK: Static rows and About

    @Test func staticRows() {
        let phone = Self.iPhone()
        #expect(Self.row(.recording, phone)?.state == "Language and speakers")
        #expect(Self.row(.general, phone)?.state == "Appearance and copying")
        #expect(Self.row(.device, phone)?.state == "All audio is processed on this device.")
        #expect(Self.row(.device, Self.mac())?.state == "All audio is processed on this device.")
        #expect(Self.row(.recording, Self.mac()) == nil && Self.row(.general, Self.mac()) == nil)
    }

    /// The glass build's inputs default to what an older caller meant, so its rows are unchanged.
    @Test func theGlassBuildsInputsHaveQuietDefaults() {
        let input = Self.mac()
        #expect(input.askToRecordCalls && input.recordingSource == .microphone && input.macAudioExplained)
        #expect(input.recordKey == nil && input.dictateKey == nil)
        #expect(!input.pastingNeedsPermission && input.recordingsCount == 0)
        var changed = input
        changed.askToRecordCalls = false
        changed.recordKey = "fn Z"
        changed.recordingsCount = 18
        #expect(SettingsOverview.rows(changed) == SettingsOverview.rows(input), "the rows read none of them")
        #expect(SettingsOverview.aiAppsTitle == "AI app access")
        #expect(SettingsOverview.aiAppsSubtitle == "Claude and other MCP apps")
    }

    @Test func aboutAndTheUpdateBadge() {
        var phone = Self.iPhone()
        phone.availableUpdate = "0.8.1"
        let phoneAbout = Self.row(.about, phone)
        #expect(phoneAbout?.title == "About" && phoneAbout?.state == "Version 0.8.0" && phoneAbout?.shortState == nil)

        var mac = Self.mac()
        #expect(Self.row(.about, mac)?.state == "0.8.0 (412)" && Self.row(.about, mac)?.shortState == "0.8.0")
        mac.availableUpdate = "0.8.1"
        #expect(Self.row(.about, mac)?.shortState == "Update" && Self.row(.about, mac)?.isProblem == false)
        mac.availableUpdate = ""
        #expect(Self.row(.about, mac)?.shortState == "0.8.0", "no update waiting: the version")
        mac.appVersion = ""
        #expect(Self.row(.about, mac)?.shortState == nil)
        mac.appVersion = "0.8.0"
        mac.build = ""
        #expect(Self.row(.about, mac)?.state == "0.8.0")
        #expect(SettingsOverview.versionWithBuild(Self.mac()) == "0.8.0 (412)")
    }

    // MARK: Problems

    /// Amber only for warnings: a fresh install shows none, and nothing but the listed states is a problem.
    @Test func aFreshInstallHasNoProblems() {
        #expect(SettingsOverview.rows(Self.iPhone()).allSatisfy { !$0.isProblem })
        #expect(SettingsOverview.rows(Self.mac()).allSatisfy { !$0.isProblem })
        let fresh = SettingsOverview.rows(Self.iPhone())
        #expect(fresh.first { $0.area == .icloud }?.state == "Off")
        #expect(fresh.first { $0.area == .sharing }?.state == "Needs iCloud")
        #expect(fresh.first { $0.area == .alwaysOn }?.state == "Off")
        #expect(fresh.first { $0.area == .models }?.state == "No model ready")
        #expect(fresh.first { $0.area == .summaries }?.state == "On")
    }
}
