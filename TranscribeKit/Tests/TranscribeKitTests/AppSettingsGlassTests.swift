import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The glass build's device-local settings (`AppSettings`): their defaults, their keys, and that a fake-engine run
/// keeps its own.
@Suite("AppSettings: glass build")
@MainActor
struct AppSettingsGlassTests {
    static func freshDefaults() -> UserDefaults {
        let name = "appsettings-glass-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    static let keys = ["coach.namingDone", "coach.firstAutoLabelSeen", "mac.inspectorOpen", "mac.inspectorTab",
                       "mac.sidebarHidden"]

    @Test func defaultsInAFreshSuite() {
        let defaults = Self.freshDefaults()
        let s = AppSettings(defaults: defaults)
        #expect(!s.namingCoachDone)
        #expect(!s.firstAutoLabelSeen)
        #expect(s.macInspectorOpen)
        #expect(s.macInspectorTab == "summary")
        #expect(!s.macSidebarHidden)
        // Reading the defaults writes nothing.
        for key in Self.keys { #expect(defaults.object(forKey: key) == nil, "\(key)") }
    }

    @Test func eachIsStoredUnderItsKeyAndReadBack() {
        let defaults = Self.freshDefaults()
        let s = AppSettings(defaults: defaults)
        s.namingCoachDone = true
        s.firstAutoLabelSeen = true
        s.macInspectorOpen = false
        s.macInspectorTab = "chat"
        s.macSidebarHidden = true
        #expect(defaults.bool(forKey: "coach.namingDone"))
        #expect(defaults.bool(forKey: "coach.firstAutoLabelSeen"))
        #expect(defaults.object(forKey: "mac.inspectorOpen") as? Bool == false)
        #expect(defaults.string(forKey: "mac.inspectorTab") == "chat")
        #expect(defaults.bool(forKey: "mac.sidebarHidden"))

        let again = AppSettings(defaults: defaults)
        #expect(again.namingCoachDone && again.firstAutoLabelSeen && !again.macInspectorOpen && again.macSidebarHidden)
        #expect(again.macInspectorTab == "chat")
        #expect(TranscriptInspectorState(isOpen: again.macInspectorOpen, tabRaw: again.macInspectorTab)
                == TranscriptInspectorState(isOpen: false, tab: .chat))
    }

    /// A plain fake-engine run shares the Mac's defaults with the installed app: its answers go under "fake.".
    @Test func aFakeRunKeepsItsOwn() {
        let defaults = Self.freshDefaults()
        let fake = AppSettings(defaults: defaults, fakeKeyPrefix: AppSettings.fakeKeyPrefix)
        fake.namingCoachDone = true
        fake.firstAutoLabelSeen = true
        fake.macInspectorOpen = false
        fake.macInspectorTab = "info"
        fake.macSidebarHidden = true
        for key in Self.keys {
            #expect(defaults.object(forKey: key) == nil, "\(key)")
            #expect(defaults.object(forKey: "fake." + key) != nil, "\(key)")
        }
        let real = AppSettings(defaults: defaults)
        #expect(!real.namingCoachDone && !real.firstAutoLabelSeen && real.macInspectorOpen && !real.macSidebarHidden)
        #expect(real.macInspectorTab == "summary")
        let fakeAgain = AppSettings(defaults: defaults, fakeKeyPrefix: AppSettings.fakeKeyPrefix)
        #expect(fakeAgain.namingCoachDone && fakeAgain.macInspectorTab == "info")
    }
}
