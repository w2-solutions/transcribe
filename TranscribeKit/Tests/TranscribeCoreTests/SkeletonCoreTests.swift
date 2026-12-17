import AVFoundation
import Foundation
import Testing
@testable import TranscribeCore

@Suite("VoiceVector")
struct VoiceVectorTests {
    @Test func normalisesAndIsIdempotent() throws {
        let v = try #require(VoiceVector(raw: [3, 4]))
        #expect(abs(v.values[0] - 0.6) < 1e-6 && abs(v.values[1] - 0.8) < 1e-6)
        let again = try #require(VoiceVector(raw: v.values))
        #expect(again == v)
        #expect(abs(v.cosine(v) - 1) < 1e-6)
    }

    @Test(arguments: [[Float.nan, 1], [Float.infinity, 0], [0, 0], []])
    func rejectsBadInput(_ raw: [Float]) {
        #expect(VoiceVector(raw: raw) == nil)
    }

    @Test func rejectsWrongDimension() {
        #expect(VoiceVector(raw: [1, 2, 3], expectedDimension: 256) == nil)
        #expect(VoiceVector(raw: [1, 2, 3], expectedDimension: 3) != nil)
    }

    @Test func packsLittleEndianAndRoundTrips() throws {
        let v = try #require(VoiceVector(raw: [1, 0]))
        let bytes = [UInt8](v.packed)
        #expect(bytes == [0x00, 0x00, 0x80, 0x3F, 0x00, 0x00, 0x00, 0x00])   // 1.0f LE, 0.0f
        let w = try #require(VoiceVector(raw: (0..<256).map { Float($0) - 100.5 }))
        let back = try #require(VoiceVector(packed: w.packed, expectedDimension: 256))
        #expect(zip(back.values, w.values).allSatisfy { abs($0 - $1) < 1e-6 })
        #expect(VoiceVector(packed: Data([1, 2, 3])) == nil)
    }

    @Test func weightedMean() throws {
        let a = try #require(VoiceVector(raw: [1, 0])), b = try #require(VoiceVector(raw: [0, 1]))
        let m = try #require(VoiceVector.weightedMean([(a, 3), (b, 1)]))
        #expect(abs(m.values[0] - 3 / Float(10).squareRoot()) < 1e-5)
        #expect(VoiceVector.weightedMean([]) == nil)
        let c = try #require(VoiceVector(raw: [1, 0, 0]))
        #expect(VoiceVector.weightedMean([(a, 1), (c, 1)]) == nil)
    }
}

@Suite("DisplayFormat (en_AU, Australia/Sydney)")
struct DisplayFormatTests {
    let locale = Locale(identifier: "en_AU")
    let tz = TimeZone(identifier: "Australia/Sydney")!

    func date(_ day: Int, _ h: Int, _ m: Int) -> Date {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        return cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m))!
    }

    @Test func dates() {
        #expect(DisplayFormat.cardDate(date(18, 14, 29), locale: locale, timeZone: tz) == "Wed 18 Nov · 2:29 pm")
        #expect(DisplayFormat.longDate(date(18, 14, 24), locale: locale, timeZone: tz) == "Wed 18 Nov 2026 · 2:24 pm")
        #expect(DisplayFormat.shortDate(date(18, 14, 24), locale: locale, timeZone: tz) == "18 Nov · 2:24 pm")
        #expect(DisplayFormat.dayMonth(date(18, 14, 24), locale: locale, timeZone: tz) == "18 Nov")
        #expect(DisplayFormat.dayDate(date(17, 9, 2), locale: locale, timeZone: tz) == "Tue 17 Nov")
        #expect(DisplayFormat.time(date(17, 9, 2), locale: Locale(identifier: "en_US"), timeZone: tz) == "9:02 am")
    }

    @Test(arguments: [(7.0, "0:07"), (7.99, "0:07"), (20, "0:20"), (768, "12:48"), (3723, "1:02:03"), (-3, "0:00")])
    func durations(_ t: TimeInterval, _ expected: String) {
        #expect(DisplayFormat.duration(t) == expected)
    }

    @Test func spokenAndRate() {
        #expect(DisplayFormat.spokenDuration(14) == "14 seconds")
        #expect(DisplayFormat.rate(1) == "1×")
    }

    /// Singular units and no zero parts: "1 minute 35 seconds", never "1 minutes 35 seconds" or "0 minutes 7 seconds".
    @Test(arguments: [(0.0, "0 seconds"), (0.9, "0 seconds"), (1, "1 second"), (7, "7 seconds"), (7.99, "7 seconds"),
                      (60, "1 minute"), (61, "1 minute 1 second"), (95, "1 minute 35 seconds"),
                      (768, "12 minutes 48 seconds"), (3600, "1 hour"), (3605, "1 hour 5 seconds"),
                      (3725, "1 hour 2 minutes 5 seconds"), (7322, "2 hours 2 minutes 2 seconds"), (-3, "0 seconds"),
                      (.infinity, "0 seconds"), (.nan, "0 seconds")])
    func spokenDurations(_ t: TimeInterval, _ expected: String) {
        #expect(DisplayFormat.spokenDuration(t) == expected)
    }

    @Test func rates() {
        #expect(DisplayFormat.rate(1) == "1×")
        #expect(DisplayFormat.rate(1.5) == "1.5×")
        #expect(DisplayFormat.rate(2) == "2×")
        #expect(DisplayFormat.rate(0.75) == "0.75×")
    }
}

@Suite("LaunchConfig")
struct LaunchConfigTests {
    @Test func defaults() {
        let c = LaunchConfig(arguments: [], environment: [:])
        #expect(!c.useFakeEngine && !c.uiTesting)
        #expect(c.seed == nil && c.script == .newVoices && c.speed == .demo && c.models == .installed)
        #expect(c.now == nil && c.route == nil && c.mic == .granted)
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: [:]).speed == .instant)
    }

    @Test func parsesEveryVariable() throws {
        let c = LaunchConfig(arguments: ["-useFakeEngine", "-uiTesting"], environment: [
            "TRANSCRIBE_SEED": "library", "TRANSCRIBE_SCRIPT": "knownVoices", "TRANSCRIBE_SPEED": "frozen",
            "TRANSCRIBE_MODELS": "missing", "TRANSCRIBE_NOW": "2026-11-18T14:31:00+11:00",
            "TRANSCRIBE_ROUTE": "voice:Karan", "TRANSCRIBE_MIC": "denied",
        ])
        #expect(c.useFakeEngine && c.uiTesting)
        #expect(c.seed == .library && c.script == .knownVoices && c.speed == .frozen && c.models == .missing)
        #expect(c.route == .voice("Karan") && c.mic == .denied)
        let now = try #require(c.now)
        #expect(now.timeIntervalSince1970 == 1_794_972_660)
        #expect(c.clock.now == now)
        #expect(LaunchConfig(arguments: [], environment: ["TRANSCRIBE_ENGINE": "fake"]).useFakeEngine)
    }

    @Test func firstRunDefaultsToMissingModels() {
        #expect(LaunchConfig(arguments: [], environment: ["TRANSCRIBE_SEED": "firstRun"]).models == .missing)
        #expect(LaunchConfig(arguments: [], environment: ["TRANSCRIBE_SEED": "firstRun", "TRANSCRIBE_MODELS": "installed"]).models == .installed)
    }

    @Test(arguments: [
        ("library", LaunchRoute.library), ("recording", .recording), ("voices", .voices), ("settings", .settings),
        ("models", .modelSettings), ("attributions", .attributions), ("transcript:latest", .transcript("latest")),
        ("transcript:1", .transcript("1")), ("name:latest:S2", .nameSpeaker("latest", "S2")), ("voice:Karan", .voice("Karan")),
    ])
    func routes(_ raw: String, _ expected: LaunchRoute) {
        #expect(LaunchRoute(raw) == expected)
    }

    @Test(arguments: ["", "transcript", "name:latest", "voice", "nowhere"])
    func badRoutes(_ raw: String) {
        #expect(LaunchRoute(raw) == nil)
    }

    /// Claude access for the session (D19): read only with the fake engine or `-uiTesting`, so a stray environment
    /// variable can never turn it on for the real library.
    @Test func mcpLaunchKeysReadOnlyWithFakeOrUITesting() {
        let env = ["TRANSCRIBE_MCP": "on", "TRANSCRIBE_MCP_AUTO_ALLOW": "on", "TRANSCRIBE_MCP_TEST_PORT": "39123"]
        let real = LaunchConfig(arguments: [], environment: env)
        #expect(!real.mcpOn && !real.mcpAutoAllow && real.mcpTestPort == nil)
        for args in [["-useFakeEngine"], ["-uiTesting"]] {
            let c = LaunchConfig(arguments: args, environment: env)
            #expect(c.mcpOn && c.mcpAutoAllow && c.mcpTestPort == 39_123, "\(args)")
        }
        let fake = LaunchConfig(arguments: [], environment: env.merging(["TRANSCRIBE_ENGINE": "fake"]) { $1 })
        #expect(fake.mcpOn && fake.mcpAutoAllow)
        let defaults = LaunchConfig(arguments: ["-useFakeEngine"], environment: [:])
        #expect(!defaults.mcpOn && !defaults.mcpAutoAllow && defaults.mcpTestPort == nil)
        #expect(!LaunchConfig(arguments: ["-useFakeEngine"], environment: ["TRANSCRIBE_MCP": "yes"]).mcpOn)
        #expect(!LaunchConfig(arguments: ["-useFakeEngine"], environment: ["TRANSCRIBE_MCP_AUTO_ALLOW": "1"]).mcpAutoAllow)
        #expect(LaunchConfig(arguments: ["-useFakeEngine"], environment: ["TRANSCRIBE_MCP_AUTO_ALLOW": " ON "]).mcpAutoAllow)
    }

    /// The Mac's "Update available" reminder for UI tests (D23): read only with the fake engine or `-uiTesting`, and
    /// only a version made of digits and dots.
    @Test func updateAvailableReadOnlyWithFakeOrUITesting() {
        let env = ["TRANSCRIBE_UPDATE_AVAILABLE": "9.9.9"]
        #expect(LaunchConfig(arguments: [], environment: env).updateAvailable == nil)
        for args in [["-useFakeEngine"], ["-uiTesting"]] {
            #expect(LaunchConfig(arguments: args, environment: env).updateAvailable == "9.9.9", "\(args)")
        }
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: [:]).updateAvailable == nil)
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_UPDATE_AVAILABLE": " 0.3.1 "]).updateAvailable == "0.3.1")
        for bad in ["", "on", "1.0-beta", ".1", "1.", "v1.0", "1 0", "١.٢"] {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_UPDATE_AVAILABLE": bad]).updateAvailable == nil,
                    "\(bad)")
        }
    }

    @Test func shortcutSimulationReadOnlyInTestRuns() {
        let env = ["TRANSCRIBE_SHORTCUTS": "sim"]
        #expect(LaunchConfig.envShortcuts == "TRANSCRIBE_SHORTCUTS")
        #expect(!LaunchConfig(arguments: [], environment: env).shortcutSimulation)
        for args in [["-useFakeEngine"], ["-uiTesting"], ["-useFakeEngine", "-uiTesting"]] {
            #expect(LaunchConfig(arguments: args, environment: env).shortcutSimulation, "\(args)")
        }
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_SHORTCUTS": " SIM "]).shortcutSimulation)
        #expect(!LaunchConfig(arguments: ["-uiTesting"], environment: [:]).shortcutSimulation)
        for bad in ["", "on", "simulate", "live"] {
            #expect(!LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_SHORTCUTS": bad]).shortcutSimulation, "\(bad)")
        }
    }

    /// `TRANSCRIBE_CALL_PROMPT` (a call played out, test runs only) and `-callDetectionLive` (real detection in a fake
    /// run). Both are DEBUG hooks; `swift test` builds DEBUG.
    @Test func callPromptHooks() {
        #expect(LaunchConfig.envCallPrompt == "TRANSCRIBE_CALL_PROMPT")
        let teams = ["TRANSCRIBE_CALL_PROMPT": "com.microsoft.teams2"]
        #expect(LaunchConfig(arguments: [], environment: teams).fakeCall == nil, "the real app never plays a call")
        for args in [["-useFakeEngine"], ["-uiTesting"]] {
            #expect(LaunchConfig(arguments: args, environment: teams).fakeCall
                    == FakeCall(bundleID: "com.microsoft.teams2", after: 1, ends: nil, offScreen: false), "\(args)")
        }
        let full = LaunchConfig(arguments: ["-uiTesting"],
                                environment: ["TRANSCRIBE_CALL_PROMPT": " us.zoom.xos , after:0, ENDS:8 ,offscreen,loud "])
        #expect(full.fakeCall == FakeCall(bundleID: "us.zoom.xos", after: 0, ends: 8, offScreen: true))
        let outOfRange = LaunchConfig(arguments: ["-uiTesting"],
                                      environment: ["TRANSCRIBE_CALL_PROMPT": "us.zoom.xos,after:601,ends:0"])
        #expect(outOfRange.fakeCall == FakeCall(bundleID: "us.zoom.xos", after: 1, ends: nil, offScreen: false))
        for bad in ["", " ", ",ends:5", "two words"] {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_CALL_PROMPT": bad]).fakeCall == nil, "\(bad)")
        }

        #expect(LaunchConfig.argCallDetectionLive == "-callDetectionLive")
        #expect(LaunchConfig(arguments: ["-useFakeEngine", "-callDetectionLive"], environment: [:]).callDetectionLive)
        #expect(!LaunchConfig(arguments: ["-useFakeEngine"], environment: [:]).callDetectionLive)
    }

    /// `TRANSCRIBE_COMPLETING_HOLD` (M14 review): whole seconds 1–30, read only with `-uiTesting`.
    @Test func completingHoldHook() {
        #expect(LaunchConfig.envCompletingHold == "TRANSCRIBE_COMPLETING_HOLD")
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: [:]).completingHold == nil)
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_COMPLETING_HOLD": " 8 "]).completingHold == 8)
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_COMPLETING_HOLD": "30"]).completingHold == 30)
        for bad in ["", "0", "31", "-1", "1.5", "long"] {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_COMPLETING_HOLD": bad]).completingHold
                    == nil, "\(bad)")
        }
        for args in [[], ["-useFakeEngine"]] {
            #expect(LaunchConfig(arguments: args, environment: ["TRANSCRIBE_COMPLETING_HOLD": "8"]).completingHold == nil,
                    "\(args)")
        }
    }

    /// `TRANSCRIBE_TOAST_HOLD` (F1): whole seconds 1–30, read only with `-uiTesting`, so real users always get 2 s.
    @Test func toastHoldHook() {
        #expect(LaunchConfig.envToastHold == "TRANSCRIBE_TOAST_HOLD")
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: [:]).toastHold == nil)
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_TOAST_HOLD": " 10 "]).toastHold == 10)
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_TOAST_HOLD": "30"]).toastHold == 30)
        for bad in ["", "0", "31", "-1", "1.5", "long"] {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_TOAST_HOLD": bad]).toastHold == nil,
                    "\(bad)")
        }
        for args in [[], ["-useFakeEngine"]] {
            #expect(LaunchConfig(arguments: args, environment: ["TRANSCRIBE_TOAST_HOLD": "10"]).toastHold == nil,
                    "\(args)")
        }
    }

    /// The sharing hooks of the UI scenarios (M22): `TRANSCRIBE_SHARING`, `TRANSCRIBE_SHARE_INVITE` and
    /// `TRANSCRIBE_SHARING_WITHDRAW`, read only with the fake engine or `-uiTesting`; unknown values and a withdrawal
    /// outside 1–600 s are none.
    @Test func sharingHooks() {
        #expect(LaunchConfig.envSharing == "TRANSCRIBE_SHARING" && LaunchConfig.envShareInvite == "TRANSCRIBE_SHARE_INVITE"
                && LaunchConfig.envSharingWithdraw == "TRANSCRIBE_SHARING_WITHDRAW")
        let env = ["TRANSCRIBE_SHARING": "ownerSyncOff", "TRANSCRIBE_SHARE_INVITE": "ended", "TRANSCRIBE_SHARING_WITHDRAW": "30"]
        let real = LaunchConfig(arguments: [], environment: env)
        #expect(real.sharing == nil && real.shareInvite == nil && real.sharingWithdraw == nil, "the real app ignores the hooks")
        // A plain fake-engine run ignores them too: it never prepares a scenario's stores, so sharing would half work.
        let fake = LaunchConfig(arguments: ["-useFakeEngine"], environment: env)
        #expect(fake.sharing == nil && fake.shareInvite == nil && fake.sharingWithdraw == nil, "UI tests only")
        for args in [["-uiTesting"], ["-useFakeEngine", "-uiTesting"]] {
            let c = LaunchConfig(arguments: args, environment: env)
            #expect(c.sharing == .ownerSyncOff && c.shareInvite == .ended && c.sharingWithdraw == 30, "\(args)")
        }
        let none = LaunchConfig(arguments: ["-uiTesting"], environment: [:])
        #expect(none.sharing == nil && none.shareInvite == nil && none.sharingWithdraw == nil)
        // `TRANSCRIBE_SHARING_FETCH_FAILS=1` (M24 review): UI tests only.
        let fails = [LaunchConfig.envSharingFetchFails: "1"]
        #expect(LaunchConfig.envSharingFetchFails == "TRANSCRIBE_SHARING_FETCH_FAILS")
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: fails).sharingFetchFails)
        #expect(!LaunchConfig(arguments: ["-useFakeEngine"], environment: fails).sharingFetchFails)
        #expect(!LaunchConfig(arguments: [], environment: fails).sharingFetchFails)
        #expect(!LaunchConfig(arguments: ["-uiTesting"], environment: [LaunchConfig.envSharingFetchFails: "yes"]).sharingFetchFails)
        #expect(!none.sharingFetchFails)
        for scenario in FakeSharingScenario.allCases {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_SHARING": " \(scenario.rawValue) "]).sharing
                    == scenario)
        }
        for invite in FakeShareInvite.allCases {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_SHARE_INVITE": invite.rawValue]).shareInvite
                    == invite)
        }
        for bad in ["", "Owner", "sending", "fake:owner"] {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_SHARING": bad]).sharing == nil, "\(bad)")
        }
        for bad in ["0", "601", "-1", "x", ""] {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_SHARING_WITHDRAW": bad]).sharingWithdraw == nil,
                    "\(bad)")
        }
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_SHARING_WITHDRAW": "600"]).sharingWithdraw == 600)
        // `TRANSCRIBE_SHARING_WITHDRAW_WHEN` and `TRANSCRIBE_SHARING_WITHDRAW_ONE` (M25 review): UI tests only.
        #expect(LaunchConfig.envSharingWithdrawWhen == "TRANSCRIBE_SHARING_WITHDRAW_WHEN"
                && LaunchConfig.envSharingWithdrawOne == "TRANSCRIBE_SHARING_WITHDRAW_ONE")
        let when = [LaunchConfig.envSharingWithdrawWhen: "playing", LaunchConfig.envSharingWithdrawOne: "1"]
        let ui = LaunchConfig(arguments: ["-uiTesting"], environment: when)
        #expect(ui.sharingWithdrawWhen == .playing && ui.sharingWithdrawOne)
        for args in [[], ["-useFakeEngine"]] {
            let c = LaunchConfig(arguments: args, environment: when)
            #expect(c.sharingWithdrawWhen == nil && !c.sharingWithdrawOne, "\(args)")
        }
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: [LaunchConfig.envSharingWithdrawWhen: " open "])
            .sharingWithdrawWhen == .open)
        for bad in ["", "Open", "later", "5"] {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: [LaunchConfig.envSharingWithdrawWhen: bad])
                .sharingWithdrawWhen == nil, "\(bad)")
        }
        #expect(!LaunchConfig(arguments: ["-uiTesting"], environment: [LaunchConfig.envSharingWithdrawOne: "yes"])
            .sharingWithdrawOne)
        #expect(none.sharingWithdrawWhen == nil && !none.sharingWithdrawOne)
        // `chat` and `listed`, and `TRANSCRIBE_SHARING_LOWER_ONE` (M25 review): UI tests only.
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: [LaunchConfig.envSharingWithdrawWhen: "chat"])
            .sharingWithdrawWhen == .chat)
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: [LaunchConfig.envSharingWithdrawWhen: "listed"])
            .sharingWithdrawWhen == .listed)
        #expect(LaunchConfig.envSharingLowerOne == "TRANSCRIBE_SHARING_LOWER_ONE")
        let lower = [LaunchConfig.envSharingLowerOne: "1"]
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: lower).sharingLowerOne)
        for args in [[], ["-useFakeEngine"]] {
            #expect(!LaunchConfig(arguments: args, environment: lower).sharingLowerOne, "\(args)")
        }
        #expect(!LaunchConfig(arguments: ["-uiTesting"], environment: [LaunchConfig.envSharingLowerOne: "yes"])
            .sharingLowerOne)
        #expect(!none.sharingLowerOne)
    }

    /// The summaries hooks of the UI scenarios (M11): `TRANSCRIBE_SUMMARIES=off` and `TRANSCRIBE_SUMMARIZER`, read only
    /// with the fake engine or `-uiTesting`; the summarizer state is played by the fake model, `TRANSCRIBE_LLM` winning.
    @Test func summaryHooks() {
        #expect(LaunchConfig.envSummaries == "TRANSCRIBE_SUMMARIES" && LaunchConfig.envSummarizer == "TRANSCRIBE_SUMMARIZER")
        let none = LaunchConfig(arguments: ["-uiTesting"], environment: [:])
        #expect(!none.summariesOff && none.summarizer == nil && none.llm == nil)
        let env = ["TRANSCRIBE_SUMMARIES": "off", "TRANSCRIBE_SUMMARIZER": "unsupported"]
        let real = LaunchConfig(arguments: [], environment: env)
        #expect(!real.summariesOff && real.summarizer == nil && real.llm == nil, "the real app ignores the hooks")
        for args in [["-useFakeEngine"], ["-uiTesting"]] {
            let c = LaunchConfig(arguments: args, environment: env)
            #expect(c.summariesOff && c.summarizer == .unsupported && c.llm == .ineligible, "\(args)")
        }
        for raw in ["off", " OFF ", "Off"] {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_SUMMARIES": raw]).summariesOff, "\(raw)")
        }
        for bad in ["", "on", "no", "0"] {
            #expect(!LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_SUMMARIES": bad]).summariesOff, "\(bad)")
        }
        let ready = LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_SUMMARIZER": " ready "])
        #expect(ready.summarizer == .ready && ready.llm == .available)
        let both = LaunchConfig(arguments: ["-uiTesting"],
                                environment: ["TRANSCRIBE_SUMMARIZER": "unsupported", "TRANSCRIBE_LLM": "notEnabled"])
        #expect(both.summarizer == .unsupported && both.llm == .notEnabled, "TRANSCRIBE_LLM wins")
        for bad in ["", "Ready", "off", "ineligible"] {
            let c = LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_SUMMARIZER": bad])
            #expect(c.summarizer == nil && c.llm == nil, "\(bad)")
        }
        #expect(FakeSummarizer.allCases.map(\.rawValue) == ["ready", "unsupported"])
    }

    /// The summaries hooks (M09): `TRANSCRIBE_LLM` and `TRANSCRIBE_LLM_CONTEXT` read only with the fake engine or
    /// `-uiTesting`. The model list shows on every build (M5): `-showModelProviders` is gone, and turns nothing on.
    @Test func languageModelHooks() {
        let defaults = LaunchConfig(arguments: [], environment: [:])
        #expect(defaults.llm == nil && defaults.llmContext == nil && defaults.serverApps == nil)
        #expect(LaunchConfig.envLLM == "TRANSCRIBE_LLM" && LaunchConfig.envLLMContext == "TRANSCRIBE_LLM_CONTEXT")
        let env = ["TRANSCRIBE_LLM": "ineligible", "TRANSCRIBE_LLM_CONTEXT": "8192"]
        let real = LaunchConfig(arguments: [], environment: env)
        #expect(real.llm == nil && real.llmContext == nil, "the real model ignores the hooks")
        for args in [["-useFakeEngine"], ["-uiTesting"]] {
            let c = LaunchConfig(arguments: args, environment: env)
            #expect(c.llm == .ineligible && c.llmContext == 8_192, "\(args)")
        }
        for behaviour in FakeLanguageBehaviour.allCases {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_LLM": " \(behaviour.rawValue) "]).llm
                    == behaviour)
        }
        #expect(FakeLanguageBehaviour.allCases.map(\.rawValue)
                == ["available", "ineligible", "notEnabled", "notReady", "refuse", "loop", "slow", "lingering", "fail", "hold"])
        for bad in ["", "on", "Slow", "unavailable"] {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_LLM": bad]).llm == nil, "\(bad)")
        }
        for (raw, expected) in [("1024", 1_024), ("65536", 65_536), (" 4096 ", 4_096)] {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_LLM_CONTEXT": raw]).llmContext == expected)
        }
        for bad in ["0", "1023", "65537", "-4096", "4k", ""] {
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: ["TRANSCRIBE_LLM_CONTEXT": bad]).llmContext == nil,
                    "\(bad)")
        }
        // The old gate is read by nothing: a run with it is a run without it.
        for args in [[], ["-useFakeEngine"], ["-uiTesting"]] {
            let with = LaunchConfig(arguments: args + ["-showModelProviders"], environment: [:])
            let without = LaunchConfig(arguments: args, environment: [:])
            #expect(with.useFakeEngine == without.useFakeEngine && with.uiTesting == without.uiTesting
                    && with.llm == without.llm && with.serverApps == without.serverApps, "\(args)")
        }
    }

    /// `TRANSCRIBE_SERVER_APPS` (M5): the server apps a fake run's opener calls installed, read only with the fake engine
    /// or `-uiTesting`.
    @Test func serverAppsHook() {
        #expect(LaunchConfig.envServerApps == "TRANSCRIBE_SERVER_APPS")
        let env = [LaunchConfig.envServerApps: " Ollama , lmstudio "]
        #expect(LaunchConfig(arguments: [], environment: env).serverApps == nil, "never with the real engine")
        for args in [["-useFakeEngine"], ["-uiTesting"]] {
            #expect(LaunchConfig(arguments: args, environment: env).serverApps == [.ollama, .lmstudio], "\(args)")
        }
        #expect(LaunchConfig.parseServerApps("ollama,nope") == [.ollama])
        for bad in [nil, "", "nope", " , "] as [String?] {
            #expect(LaunchConfig.parseServerApps(bad) == nil, "\(String(describing: bad))")
        }
    }

    @Test func mcpTestPortValidated() {
        func config(port: String? = nil) -> LaunchConfig {
            var env: [String: String] = [:]
            env["TRANSCRIBE_MCP_TEST_PORT"] = port
            return LaunchConfig(arguments: ["-useFakeEngine"], environment: env)
        }
        #expect(config(port: "1").mcpTestPort == 1)
        #expect(config(port: "65535").mcpTestPort == 65_535)
        for bad in ["0", "65536", "-1", "abc", "", " 40000"] {
            #expect(config(port: bad).mcpTestPort == nil, "\(bad)")
        }
    }
}

@Suite("WAVFileWriter")
struct WAVFileWriterTests {
    func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("wav-\(UUID().uuidString).wav")
    }

    @Test func headerAndSizes() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try WAVFileWriter(url: url)
        try writer.append([Float](repeating: 0.5, count: 16_000))
        try writer.flushHeader()
        var data = try Data(contentsOf: url)
        #expect(data.count == 44 + 32_000)
        #expect(String(decoding: data[0..<4], as: UTF8.self) == "RIFF")
        #expect(String(decoding: data[8..<16], as: UTF8.self) == "WAVEfmt ")
        #expect(String(decoding: data[36..<40], as: UTF8.self) == "data")
        func u32(_ o: Int) -> UInt32 { data[o..<o + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) } }
        func u16(_ o: Int) -> UInt16 { UInt16(data[o]) | UInt16(data[o + 1]) << 8 }
        #expect(u32(4) == 36 + 32_000 && u32(40) == 32_000)
        #expect(u16(20) == 1 && u16(22) == 1 && u32(24) == 16_000 && u32(28) == 32_000 && u16(32) == 2 && u16(34) == 16)
        try writer.append([2, -2])   // clamped
        let duration = try writer.finish()
        #expect(abs(duration - 16_002.0 / 16_000.0) < 1e-9)
        data = try Data(contentsOf: url)
        #expect(u32(40) == 32_004)
        #expect(data[data.count - 4] == 0xFF && data[data.count - 3] == 0x7F)   // +32767
    }

    @Test func avAudioFileReadsIt() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try WAVFileWriter(url: url)
        try writer.append((0..<8_000).map { Float(sin(Double($0) * 0.1)) * 0.3 })
        try writer.finish()
        let file = try AVAudioFile(forReading: url)
        #expect(file.fileFormat.sampleRate == 16_000)
        #expect(file.fileFormat.channelCount == 1)
        #expect(file.length == 8_000)
    }
}

@Suite("ProcessingCopy")
struct ProcessingCopyTests {
    @Test func joinNames() {
        #expect(ProcessingCopy.joinNames([]) == "")
        #expect(ProcessingCopy.joinNames(["Liam"]) == "Liam")
        #expect(ProcessingCopy.joinNames(["Liam", "Karan"]) == "Liam and Karan")
        #expect(ProcessingCopy.joinNames(["Liam", "Karan", "Mei"]) == "Liam, Karan and Mei")
    }

    @Test func subtitles() {
        func s(_ step: ProcessingStep, _ state: StepState, _ n: Int? = nil, _ names: [String] = []) -> String {
            ProcessingCopy.subtitle(step: step, state: state, voicesFound: n, comparedWith: names)
        }
        #expect(s(.transcribing, .done) == "Parakeet, on device")
        #expect(s(.transcribing, .active(fraction: 0.42)) == "Turning speech into text · 42%")
        #expect(s(.separating, .active(fraction: nil)) == "Listening for different voices")
        #expect(s(.separating, .done, 2) == "2 voices found")
        #expect(s(.separating, .done, 1) == "1 voice found")
        #expect(s(.separating, .done, 0) == "No speech found")
        #expect(s(.separating, .waiting) == "Finds who spoke when")
        #expect(s(.matching, .waiting) == "No saved voices yet")
        #expect(s(.matching, .waiting, nil, ["Liam", "Karan"]) == "Compares with your saved voices")
        #expect(s(.matching, .active(fraction: nil), nil, ["Liam", "Karan"]) == "Compared with Liam and Karan")
        #expect(s(.matching, .skipped("Identify speakers is off")) == "Identify speakers is off")
    }

    @Test func snapshotStepCounter() {
        let steps = [
            StepStatus(step: .transcribing, state: .done, subtitle: ""),
            StepStatus(step: .separating, state: .active(fraction: 0.6), subtitle: ""),
            StepStatus(step: .matching, state: .waiting, subtitle: ""),
        ]
        let snap = ProcessingSnapshot(recordingID: UUID(), steps: steps, overall: 0.72, voicesFound: nil, comparedWith: [], phase: .running)
        #expect(snap.currentStep == .separating)
        #expect(snap.stepCounterText == "Step 2 of 3")
        #expect(steps.map(\.axValue) == ["done", "inProgress", "waiting"])
    }
}
