import Foundation
import Testing
import TranscribeCore
import TranscribeFakes
@testable import TranscribeKit

/// The settings defaults that change with the redesign, and what existing users keep (redesign §5.10).
@Suite("Settings defaults")
@MainActor
struct SettingsDefaultsTests {
    static func freshDefaults() -> UserDefaults {
        let name = "settings-defaults-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func everyDefaultInAFreshSuite() {
        let defaults = Self.freshDefaults()
        let s = AppSettings(defaults: defaults)
        #expect(s.recordingSource == .both)
        #expect(AppSettings.defaultRecordingSource == .both)
        #expect(s.autoCopy == .withSpeakers)
        #expect(AppSettings.defaultAutoCopy == .withSpeakers)
        #expect(!s.libraryGroupByTag)
        #expect(!s.voicesGroupByTag)
        #expect(!s.macAudioFallbackSeen)
        #expect(!s.unnamedVoicesExpanded)
        #expect(!s.macAudioExplained)
        #expect(AskDismissals(defaults: defaults).list.entries.isEmpty)
        // Reading the defaults writes nothing, so a later default change still reaches a user who never chose.
        for key in ["settings.recordingSource", "settings.autoCopy", "settings.libraryGroupByTag",
                    "settings.voicesGroupByTag", "settings.macAudioFallbackSeen", "voices.unnamedExpanded", "transcript.dismissedAsks"] {
            #expect(defaults.object(forKey: key) == nil, "\(key)")
        }
    }

    @Test func storedChoicesSurvive() {
        let defaults = Self.freshDefaults()
        defaults.set("microphone", forKey: "settings.recordingSource")
        defaults.set("textOnly", forKey: "settings.autoCopy")
        defaults.set(true, forKey: "settings.libraryGroupByTag")
        defaults.set(true, forKey: "settings.macAudioFallbackSeen")
        defaults.set(true, forKey: "voices.unnamedExpanded")
        let s = AppSettings(defaults: defaults)
        #expect(s.recordingSource == .microphone, "a user who chose the microphone keeps it")
        #expect(s.autoCopy == .textOnly, "a stored auto copy choice is kept")
        #expect(s.libraryGroupByTag && s.macAudioFallbackSeen && s.unnamedVoicesExpanded)
        defaults.set("off", forKey: "settings.autoCopy")
        #expect(AppSettings(defaults: defaults).autoCopy == .off)
    }

    @Test func newSettingsAreWrittenUnderTheirKeys() {
        let defaults = Self.freshDefaults()
        let s = AppSettings(defaults: defaults)
        s.libraryGroupByTag = true
        s.macAudioFallbackSeen = true
        s.unnamedVoicesExpanded = true
        s.autoCopy = .off
        #expect(defaults.bool(forKey: "settings.libraryGroupByTag"))
        #expect(defaults.object(forKey: "settings.voicesGroupByTag") == nil, "the Voices screen groups on its own")
        s.voicesGroupByTag = true
        #expect(defaults.bool(forKey: "settings.voicesGroupByTag"))
        #expect(AppSettings(defaults: defaults).voicesGroupByTag)
        #expect(defaults.bool(forKey: "settings.macAudioFallbackSeen"))
        #expect(defaults.bool(forKey: "voices.unnamedExpanded"))
        #expect(defaults.string(forKey: "settings.autoCopy") == "off")
        let again = AppSettings(defaults: defaults)
        #expect(again.libraryGroupByTag && again.macAudioFallbackSeen && again.unnamedVoicesExpanded && again.autoCopy == .off)
    }

    /// Tag icons (Settings → General) start on emoji, write nothing until chosen, and keep a choice; a value this
    /// build does not know reads as emoji.
    @Test func tagIconsDefaultToEmojiAndKeepAChoice() {
        let defaults = Self.freshDefaults()
        let s = AppSettings(defaults: defaults)
        #expect(s.tagIconStyle == .emoji)
        #expect(defaults.object(forKey: "settings.tagIcons") == nil, "reading the default writes nothing")
        s.tagIconStyle = .symbols
        #expect(defaults.string(forKey: "settings.tagIcons") == "symbols")
        #expect(AppSettings(defaults: defaults).tagIconStyle == .symbols)
        defaults.set("stickers", forKey: "settings.tagIcons")
        #expect(AppSettings(defaults: defaults).tagIconStyle == .emoji)
    }

    @Test func macAudioNeedsOKAfterAFallbackUntilExplained() {
        let s = AppSettings(defaults: Self.freshDefaults())
        #expect(!s.macAudioNeedsOK, "no fallback yet")
        s.macAudioFallbackSeen = true
        #expect(s.macAudioNeedsOK)
        s.recordingSource = .microphone
        #expect(!s.macAudioNeedsOK, "the microphone needs no OK")
        s.recordingSource = .macAudio
        #expect(s.macAudioNeedsOK)
        s.macAudioExplained = true
        #expect(!s.macAudioNeedsOK, "answered")
    }

    @Test func askToRecordCallsIsOnByDefaultAndAFakeRunKeepsItsOwn() {
        let defaults = Self.freshDefaults()
        let s = AppSettings(defaults: defaults)
        #expect(s.askToRecordCalls && AppSettings.defaultAskToRecordCalls)
        #expect(defaults.object(forKey: "settings.askToRecordCalls") == nil, "reading the default writes nothing")
        s.askToRecordCalls = false
        #expect(defaults.object(forKey: "settings.askToRecordCalls") as? Bool == false)
        #expect(!AppSettings(defaults: defaults).askToRecordCalls)
        let fake = AppSettings(defaults: defaults, fakeKeyPrefix: AppSettings.fakeKeyPrefix)
        #expect(fake.askToRecordCalls, "a fake run never reads the installed app's switch")
        fake.askToRecordCalls = false
        fake.askToRecordCalls = true
        #expect(defaults.object(forKey: "fake.settings.askToRecordCalls") as? Bool == true)
        #expect(defaults.object(forKey: "settings.askToRecordCalls") as? Bool == false, "nor writes it")
    }

    @Test func theIPhoneStillRecordsTheMicrophone() {
        let s = AppSettings(defaults: Self.freshDefaults())
        #expect(s.effectiveRecordingSource(systemAudioAvailable: false) == .microphone)
        #expect(s.effectiveRecordingSource(systemAudioAvailable: true) == .both)
    }

    // MARK: Summaries (M09)

    /// The summary switch and the model list's per-Mac keys (`model-providers.md` §2.4): none is synced, and each goes
    /// behind the fake-engine prefix.
    static let summaryKeys = ["settings.autoSummaries", "settings.localServerAddresses", "settings.serverKinds",
                              "settings.serverApps", "settings.modelListMigrated", "settings.pinFirstWhenFound",
                              "settings.pinFirstUntil"]

    /// Sets every summary and model list key on `s`.
    static func setEveryModelKey(_ s: AppSettings, _ value: String) {
        s.autoSummaries = false
        s.localServerAddresses = ["http://127.0.0.1:9\(value.count)"]
        s.serverKinds = ["http://127.0.0.1:8080": value]
        s.serverApps = ["ollama": "open"]
        s.modelListMigrated = true
        s.pinFirstWhenFound = value
        s.pinFirstUntil = Date(timeIntervalSince1970: 1_000)
    }

    @Test func summarySettingsDefaultsAndKeys() {
        let defaults = Self.freshDefaults()
        let s = AppSettings(defaults: defaults)
        #expect(s.autoSummaries && s.localServerAddresses.isEmpty && s.serverKinds.isEmpty && s.serverApps.isEmpty)
        #expect(!s.modelListMigrated && s.pinFirstWhenFound == nil && s.pinFirstUntil == nil)
        #expect(ServerKind.allCases.allSatisfy { s.serverAppAnswer($0) == .ask })
        for key in Self.summaryKeys { #expect(defaults.object(forKey: key) == nil, "reading writes nothing: \(key)") }
        Self.setEveryModelKey(s, "qwen3:14b")
        for key in Self.summaryKeys { #expect(defaults.object(forKey: key) != nil, "\(key)") }
        let again = AppSettings(defaults: defaults)
        #expect(!again.autoSummaries && again.localServerAddresses == ["http://127.0.0.1:99"])
        #expect(again.serverKinds == ["http://127.0.0.1:8080": "qwen3:14b"] && again.serverApps == ["ollama": "open"])
        #expect(again.modelListMigrated && again.pinFirstWhenFound == "qwen3:14b")
        #expect(again.pinFirstUntil == Date(timeIntervalSince1970: 1_000))
        #expect(again.serverAppAnswer(.ollama) == .open && again.serverAppAnswer(.lmstudio) == .ask)
        // An answer this build does not know reads as ask.
        again.serverApps = ["lmstudio": "someday"]
        #expect(again.serverAppAnswer(.lmstudio) == .ask)
        // Milestone 1's keys are never written.
        for key in ModelSettingsMigration.oldKeys { #expect(defaults.object(forKey: key) == nil, "\(key)") }
    }

    /// A plain fake-engine run shares this Mac's defaults with the installed app: the summary switch, each of the model
    /// list's keys and the four always-on keys go under "fake.", so a test run never changes the installed app's
    /// settings. UI tests have a suite of their own and no prefix.
    @Test func fakeRunsUseTheFakePrefix() throws {
        #expect(AppSettings.fakeKeyPrefix == "fake.")
        let defaults = Self.freshDefaults()
        // The installed app's choices.
        let installed = AppSettings(defaults: defaults)
        installed.autoSummaries = true
        installed.serverApps = ["ollama": "never"]
        installed.localServerAddresses = ["http://localhost:9000"]

        let fake = AppSettings(defaults: defaults, fakeKeyPrefix: AppSettings.fakeKeyPrefix)
        #expect(fake.serverApps.isEmpty && fake.localServerAddresses.isEmpty, "the installed app's keys are not read")
        Self.setEveryModelKey(fake, "fake-model")
        fake.alwaysOn = true
        for key in Self.summaryKeys + ["settings.alwaysOn"] {
            #expect(defaults.object(forKey: "fake." + key) != nil, "\(key)")
        }
        let after = AppSettings(defaults: defaults)
        #expect(after.autoSummaries && after.serverApps == ["ollama": "never"] && !after.alwaysOn)
        #expect(after.localServerAddresses == ["http://localhost:9000"] && after.serverKinds.isEmpty)
        #expect(!after.modelListMigrated && after.pinFirstWhenFound == nil && after.pinFirstUntil == nil)

        // The environment gives a plain fake-engine run the prefix, and a UI test none.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func app(_ arguments: [String], _ suite: UserDefaults) throws -> AppEnvironment {
            let config = LaunchConfig(arguments: arguments, environment: [:])
            return try AppEnvironment(config: config, engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                      background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("settings"),
                                      seeder: nil, paths: AppPaths(root: root), defaults: suite)
        }
        let plainDefaults = Self.freshDefaults()
        let plain = try app([LaunchConfig.argUseFakeEngine], plainDefaults)
        plain.settings.autoSummaries = false
        plain.settings.serverApps = ["lmstudio": "open"]
        #expect(plainDefaults.object(forKey: "fake.settings.autoSummaries") as? Bool == false)
        #expect(plainDefaults.dictionary(forKey: "fake.settings.serverApps") as? [String: String] == ["lmstudio": "open"])
        // The environment's own migration ran under the prefix too.
        #expect(plainDefaults.bool(forKey: "fake.settings.modelListMigrated"))
        for key in Self.summaryKeys { #expect(plainDefaults.object(forKey: key) == nil, "\(key)") }
        let uiDefaults = Self.freshDefaults()
        let ui = try app([LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting], uiDefaults)
        ui.settings.autoSummaries = false
        ui.settings.pinFirstWhenFound = "qwen3:14b"
        #expect(uiDefaults.object(forKey: "settings.autoSummaries") as? Bool == false)
        #expect(uiDefaults.string(forKey: "settings.pinFirstWhenFound") == "qwen3:14b")
        #expect(uiDefaults.bool(forKey: "settings.modelListMigrated"))
        for key in Self.summaryKeys { #expect(uiDefaults.object(forKey: "fake." + key) == nil, "\(key)") }
    }

    /// A Debug build with the real engine shares the installed app's container and defaults on the Mac: its
    /// automatic summaries are off unless switched on. Release builds, fake-engine runs and UI tests have them on.
    /// `TRANSCRIBE_SUMMARIES=off` (fake engine and UI tests only) starts "Summarise recordings automatically" off,
    /// without writing the key; the real app ignores it.
    @Test func theSummariesOffHookStartsTheSwitchOff() {
        let env = ["TRANSCRIBE_SUMMARIES": "off"]
        for args in [[LaunchConfig.argUseFakeEngine], [LaunchConfig.argUITesting]] {
            let config = LaunchConfig(arguments: args, environment: env)
            #expect(!AppSettings.autoSummariesDefault(config: config, debugBuild: true), "\(args)")
            #expect(!AppSettings.autoSummariesDefault(config: config, debugBuild: false), "\(args)")
        }
        let real = LaunchConfig(arguments: [], environment: env)
        #expect(AppSettings.autoSummariesDefault(config: real, debugBuild: false))
        let defaults = Self.freshDefaults()
        let off = AppSettings(defaults: defaults, autoSummariesDefault: false)
        #expect(!off.autoSummaries && defaults.object(forKey: "settings.autoSummaries") == nil)
    }

    @Test func autoSummariesOffInRealEngineDebug() {
        let real = LaunchConfig(arguments: [], environment: [:])
        let fakeEngine = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine], environment: [:])
        let uiTest = LaunchConfig(arguments: [LaunchConfig.argUITesting], environment: [:])
        #expect(!AppSettings.autoSummariesDefault(config: real, debugBuild: true))
        #expect(AppSettings.autoSummariesDefault(config: fakeEngine, debugBuild: true))
        #expect(AppSettings.autoSummariesDefault(config: uiTest, debugBuild: true))
        for config in [real, fakeEngine, uiTest] {
            #expect(AppSettings.autoSummariesDefault(config: config, debugBuild: false))
        }
        let defaults = Self.freshDefaults()
        let debug = AppSettings(defaults: defaults, autoSummariesDefault: false)
        #expect(!debug.autoSummaries)
        #expect(defaults.object(forKey: "settings.autoSummaries") == nil, "the default is never written")
        debug.autoSummaries = true
        #expect(AppSettings(defaults: defaults, autoSummariesDefault: false).autoSummaries, "a choice is kept")
        // The environment passes its default through.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let config = LaunchConfig(arguments: [LaunchConfig.argUITesting], environment: [:])
        let env = try? AppEnvironment(config: config, engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                      background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("settings"),
                                      seeder: nil, paths: AppPaths(root: root), defaults: Self.freshDefaults(),
                                      autoSummariesDefault: false)
        #expect(env?.settings.autoSummaries == false)
    }
}
