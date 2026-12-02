import Foundation
import Testing
import TranscribeCore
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
}
