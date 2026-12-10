import Foundation
import Testing
import TranscribeCore
import TranscribeFakes
@testable import TranscribeKit

/// Milestone 1's model settings moved into the model list's keys (`ModelSettingsMigration`, `model-providers.md` D26):
/// once per device, under the run's own prefix, so a fake-engine run never reads, moves or deletes the installed app's
/// keys.
@Suite("Model settings migration")
@MainActor
struct ModelSettingsMigrationTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func defaults() -> (UserDefaults, String) {
        let name = "model-migration-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return (d, name)
    }

    /// Writes milestone 1's five keys under `prefix`.
    static func writeOld(_ d: UserDefaults, prefix: String = "", provider: String = "localServer",
                         url: String = "http://127.0.0.1:11434", model: String = "qwen3") {
        d.set(provider, forKey: prefix + "settings.languageProvider")
        d.set(url, forKey: prefix + "settings.localModelURL")
        d.set(model, forKey: prefix + "settings.localModelName")
        d.set("https://models.example/v1", forKey: prefix + "settings.remoteModelURL")
        d.set("big", forKey: prefix + "settings.remoteModelName")
    }

    static func oldKeys(_ d: UserDefaults, prefix: String = "") -> [String] {
        ModelSettingsMigration.oldKeys.filter { d.object(forKey: prefix + $0) != nil }
    }

    @Test func aBareOllamaNameIsPinnedWithLatestAndTheOldKeysGo() {
        let (d, name) = Self.defaults()
        defer { d.removePersistentDomain(forName: name) }
        Self.writeOld(d)
        let s = AppSettings(defaults: d)
        #expect(ModelSettingsMigration.run(settings: s, now: Self.now))
        #expect(s.pinFirstWhenFound == "qwen3:latest")
        #expect(s.pinFirstUntil == Self.now.addingTimeInterval(30 * 24 * 3600))
        // 11434 is a standard port: Transcribe looks there by itself, so it is not kept.
        #expect(s.localServerAddresses.isEmpty)
        #expect(Self.oldKeys(d).isEmpty && s.modelListMigrated)
        // Once only: a second run changes nothing, even with old keys written again.
        Self.writeOld(d, model: "llama3.2")
        #expect(!ModelSettingsMigration.run(settings: s, now: Self.now.addingTimeInterval(60)))
        #expect(s.pinFirstWhenFound == "qwen3:latest" && Self.oldKeys(d).count == 5)
    }

    @Test func aTaggedNameIsKeptAndAnotherServersNameIsNotTagged() {
        let (d, name) = Self.defaults()
        defer { d.removePersistentDomain(forName: name) }
        Self.writeOld(d, url: "localhost:11434/v1", model: " qwen3:14b ")
        let s = AppSettings(defaults: d)
        ModelSettingsMigration.run(settings: s, now: Self.now)
        #expect(s.pinFirstWhenFound == "qwen3:14b")

        // LM Studio's port: its names have no tags, so the name is kept as typed.
        let (d2, name2) = Self.defaults()
        defer { d2.removePersistentDomain(forName: name2) }
        Self.writeOld(d2, url: "http://localhost:1234", model: "qwen/qwen3-8b")
        let s2 = AppSettings(defaults: d2)
        ModelSettingsMigration.run(settings: s2, now: Self.now)
        #expect(s2.pinFirstWhenFound == "qwen/qwen3-8b" && s2.localServerAddresses.isEmpty)
    }

    @Test func anAddressOnAnotherPortIsKeptAndOthersAreNot() {
        for (url, kept) in [("http://127.0.0.1:9000", true), ("http://[::1]:5001/v1/", true), ("localhost:7000", true),
                            ("http://localhost:8080", false), ("http://localhost:1234", false),
                            ("http://192.168.1.4:9000", false), ("https://localhost:9000", false),
                            ("http://localhost:9000/api", false), ("http://user@localhost:9000", false), ("", false)] {
            let (d, name) = Self.defaults()
            Self.writeOld(d, url: url)
            let s = AppSettings(defaults: d)
            ModelSettingsMigration.run(settings: s, now: Self.now)
            #expect(s.localServerAddresses == (kept ? [url] : []), "\(url)")
            #expect(Self.oldKeys(d).isEmpty, "\(url)")
            d.removePersistentDomain(forName: name)
        }
    }

    @Test func withoutTheServerChosenNothingIsPinned() {
        for provider in ["apple", "remoteAPI", "fake", ""] {
            let (d, name) = Self.defaults()
            Self.writeOld(d, provider: provider, url: "http://127.0.0.1:9000")
            let s = AppSettings(defaults: d)
            ModelSettingsMigration.run(settings: s, now: Self.now)
            #expect(s.pinFirstWhenFound == nil && s.pinFirstUntil == nil, "\(provider)")
            #expect(s.localServerAddresses == ["http://127.0.0.1:9000"], "an address typed is kept anyway: \(provider)")
            d.removePersistentDomain(forName: name)
        }
        // The server chosen with no model name: nothing to pin.
        let (d, name) = Self.defaults()
        defer { d.removePersistentDomain(forName: name) }
        Self.writeOld(d, model: "  ")
        let s = AppSettings(defaults: d)
        ModelSettingsMigration.run(settings: s, now: Self.now)
        #expect(s.pinFirstWhenFound == nil)
        // A device that never had any of them: only marked done.
        let (fresh, freshName) = Self.defaults()
        defer { fresh.removePersistentDomain(forName: freshName) }
        let f = AppSettings(defaults: fresh)
        #expect(ModelSettingsMigration.run(settings: f, now: Self.now))
        #expect(f.modelListMigrated && f.pinFirstWhenFound == nil && f.localServerAddresses.isEmpty)
    }

    /// A plain fake-engine run reads, moves and deletes only the `fake.` copies; the installed app's keys are left
    /// exactly as they are, and its own migration runs later, on its own keys.
    @Test func aFakeRunTouchesOnlyTheFakeCopies() throws {
        let (d, name) = Self.defaults()
        defer { d.removePersistentDomain(forName: name) }
        Self.writeOld(d, url: "http://127.0.0.1:9000", model: "installed")
        Self.writeOld(d, prefix: "fake.", url: "http://127.0.0.1:9100", model: "gemma3")
        let fake = AppSettings(defaults: d, fakeKeyPrefix: AppSettings.fakeKeyPrefix)
        #expect(ModelSettingsMigration.run(settings: fake, now: Self.now))
        #expect(fake.pinFirstWhenFound == "gemma3", "not an Ollama port: kept as typed")
        #expect(fake.localServerAddresses == ["http://127.0.0.1:9100"])
        #expect(Self.oldKeys(d, prefix: "fake.").isEmpty)
        #expect(Self.oldKeys(d).count == 5, "the installed app's keys are untouched")
        #expect(d.object(forKey: "settings.modelListMigrated") == nil && d.object(forKey: "settings.pinFirstWhenFound") == nil)
        #expect(d.object(forKey: "settings.localServerAddresses") == nil)

        // The installed app's own run moves its keys.
        let installed = AppSettings(defaults: d)
        #expect(ModelSettingsMigration.run(settings: installed, now: Self.now))
        #expect(installed.pinFirstWhenFound == "installed" && installed.localServerAddresses == ["http://127.0.0.1:9000"])
        #expect(Self.oldKeys(d).isEmpty)

        // The environment runs it at launch, under the run's prefix: a fake-engine run here, on the same defaults.
        Self.writeOld(d, prefix: "fake.", model: "again")
        d.removeObject(forKey: "fake.settings.modelListMigrated")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("migration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let config = LaunchConfig(arguments: [LaunchConfig.argUseFakeEngine], environment: [:])
        let env = try AppEnvironment(config: config, engine: FakeSpeechEngine(config: config, script: FakeScript.named(config.script)),
                                     background: NoopBackgroundTaskBridge(), deviceIdentity: FixedDeviceIdentity("migration"),
                                     seeder: nil, paths: AppPaths(root: root), defaults: d)
        #expect(env.settings.pinFirstWhenFound == "again:latest" && Self.oldKeys(d, prefix: "fake.").isEmpty)
        #expect(env.settings.modelListMigrated)
    }

    @Test func theLoopbackCheckFollowsTheEndpointsRules() {
        #expect(ModelSettingsMigration.loopbackPort("http://localhost") == 80)
        #expect(ModelSettingsMigration.loopbackPort("127.0.0.1:65535") == 65_535)
        #expect(ModelSettingsMigration.loopbackPort("http://LOCALHOST:11434/V1") == 11434)
        #expect(ModelSettingsMigration.loopbackPort("http://localhost:0") == nil)
        #expect(ModelSettingsMigration.loopbackPort("http://localhost:9000?x=1") == nil)
        #expect(ModelSettingsMigration.loopbackPort("http://localhost:9000#a") == nil)
        #expect(ModelSettingsMigration.loopbackPort("http://example.com:9000") == nil)
        #expect(ModelSettingsMigration.loopbackPort("http://local host:9000") == nil)
    }
}
