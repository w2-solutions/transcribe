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
        #expect(!s.macAudioFallbackSeen)
        #expect(!s.unnamedVoicesExpanded)
        #expect(!s.macAudioExplained)
        #expect(AskDismissals(defaults: defaults).list.entries.isEmpty)
        // Reading the defaults writes nothing, so a later default change still reaches a user who never chose.
        for key in ["settings.recordingSource", "settings.autoCopy", "settings.libraryGroupByTag",
                    "settings.macAudioFallbackSeen", "voices.unnamedExpanded", "transcript.dismissedAsks"] {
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
        #expect(defaults.bool(forKey: "settings.macAudioFallbackSeen"))
        #expect(defaults.bool(forKey: "voices.unnamedExpanded"))
        #expect(defaults.string(forKey: "settings.autoCopy") == "off")
        let again = AppSettings(defaults: defaults)
        #expect(again.libraryGroupByTag && again.macAudioFallbackSeen && again.unnamedVoicesExpanded && again.autoCopy == .off)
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

    @Test func theIPhoneStillRecordsTheMicrophone() {
        let s = AppSettings(defaults: Self.freshDefaults())
        #expect(s.effectiveRecordingSource(systemAudioAvailable: false) == .microphone)
        #expect(s.effectiveRecordingSource(systemAudioAvailable: true) == .both)
    }

    // MARK: Summaries (M09)

    static let summaryKeys = ["settings.autoSummaries", "settings.languageProvider", "settings.localModelURL",
                              "settings.localModelName", "settings.remoteModelURL", "settings.remoteModelName"]

    @Test func summarySettingsDefaultsAndKeys() {
        let defaults = Self.freshDefaults()
        let s = AppSettings(defaults: defaults)
        #expect(s.autoSummaries && s.languageProvider == .apple)
        #expect(s.localModelURL.isEmpty && s.localModelName.isEmpty && s.remoteModelURL.isEmpty && s.remoteModelName.isEmpty)
        for key in Self.summaryKeys { #expect(defaults.object(forKey: key) == nil, "reading writes nothing: \(key)") }
        s.autoSummaries = false
        s.languageProvider = .remoteAPI
        s.localModelURL = "http://localhost:11434"
        s.localModelName = "llama"
        s.remoteModelURL = "https://models.example"
        s.remoteModelName = "big"
        let again = AppSettings(defaults: defaults)
        #expect(!again.autoSummaries && again.languageProvider == .remoteAPI)
        #expect(again.localModelURL == "http://localhost:11434" && again.localModelName == "llama")
        #expect(again.remoteModelURL == "https://models.example" && again.remoteModelName == "big")
        // A saved `fake`, or a kind this build does not know, reads as Apple's model.
        for raw in ["fake", "someFutureModel"] {
            defaults.set(raw, forKey: "settings.languageProvider")
            #expect(AppSettings(defaults: defaults).languageProvider == .apple, "\(raw)")
        }
    }

    /// A plain fake-engine run shares this Mac's defaults with the installed app: every summary key (and the four
    /// always-on keys) goes under "fake.", so a test run never changes the installed app's settings. UI tests have a
    /// suite of their own and no prefix.
    @Test func fakeRunsUseTheFakePrefix() throws {
        #expect(AppSettings.fakeKeyPrefix == "fake.")
        let defaults = Self.freshDefaults()
        // The installed app's choices.
        let installed = AppSettings(defaults: defaults)
        installed.autoSummaries = true
        installed.languageProvider = .apple
        installed.localModelName = "installed"

        let fake = AppSettings(defaults: defaults, fakeKeyPrefix: AppSettings.fakeKeyPrefix)
        #expect(fake.localModelName.isEmpty, "the installed app's keys are not read")
        fake.autoSummaries = false
        fake.languageProvider = .localServer
        fake.localModelURL = "http://fake"
        fake.localModelName = "fake-model"
        fake.remoteModelURL = "https://fake"
        fake.remoteModelName = "fake-remote"
        fake.alwaysOn = true
        for key in Self.summaryKeys + ["settings.alwaysOn"] {
            #expect(defaults.object(forKey: "fake." + key) != nil, "\(key)")
        }
        let after = AppSettings(defaults: defaults)
        #expect(after.autoSummaries && after.languageProvider == .apple && after.localModelName == "installed")
        #expect(after.localModelURL.isEmpty && after.remoteModelURL.isEmpty && after.remoteModelName.isEmpty && !after.alwaysOn)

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
        plain.settings.languageProvider = .remoteAPI
        #expect(plainDefaults.object(forKey: "fake.settings.autoSummaries") as? Bool == false)
        #expect(plainDefaults.string(forKey: "fake.settings.languageProvider") == "remoteAPI")
        #expect(plainDefaults.object(forKey: "settings.autoSummaries") == nil)
        #expect(plainDefaults.object(forKey: "settings.languageProvider") == nil)
        let uiDefaults = Self.freshDefaults()
        let ui = try app([LaunchConfig.argUseFakeEngine, LaunchConfig.argUITesting], uiDefaults)
        ui.settings.autoSummaries = false
        #expect(uiDefaults.object(forKey: "settings.autoSummaries") as? Bool == false)
        #expect(uiDefaults.object(forKey: "fake.settings.autoSummaries") == nil)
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
