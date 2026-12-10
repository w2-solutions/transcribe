import Foundation
import TranscribeCore

/// Moves milestone 1's model settings into the model list's keys, once per device (`model-providers.md` D26, blueprint
/// §4 "Old-settings migration"). Those settings were reachable only with `-showModelProviders` (DEBUG test runs), so
/// most devices have none and the move only marks itself done.
///
/// 1. A typed server address on this Mac that is not one of the three ports Transcribe looks at by itself (11434, 1234,
///    8080) is added to `localServerAddresses`.
/// 2. A Mac that used its model server (`languageProvider` `localServer`) with a model name gets that model pinned to the
///    top of the list the first time it is reported (`pinFirstWhenFound`, for 30 days). An Ollama name without a tag
///    gets `:latest`, as its key will.
/// 3. The five old keys are deleted.
///
/// The old values are read as raw strings under the run's own prefix (`AppSettings.fakeKeyPrefix`): a plain fake-engine
/// run reads, moves and deletes only the `fake.` copies, so it never touches the installed app's settings; every other
/// run reads and deletes only the unprefixed keys. Nothing is logged.
@MainActor
public enum ModelSettingsMigration {
    /// The milestone 1 keys, without the prefix.
    static let languageProvider = "settings.languageProvider"
    static let localModelURL = "settings.localModelURL"
    static let localModelName = "settings.localModelName"
    static let remoteModelURL = "settings.remoteModelURL"
    static let remoteModelName = "settings.remoteModelName"
    static let oldKeys = [languageProvider, localModelURL, localModelName, remoteModelURL, remoteModelName]

    /// The ports Transcribe looks at by itself (D20): an address on one of them is not kept.
    static let standardPorts: Set<Int> = [11434, 1234, 8080]
    /// Ollama's port: a model name typed for it is an Ollama name.
    static let ollamaPort = 11434
    /// How long the pin waits for the model to be reported.
    static let pinFor: TimeInterval = 30 * 24 * 3600

    /// Runs the move unless it ran before on this device (under this run's prefix). Returns whether it ran.
    @discardableResult
    public static func run(settings: AppSettings, now: Date) -> Bool {
        guard !settings.modelListMigrated else { return false }
        let defaults = settings.userDefaults
        let prefix = settings.fakeKeyPrefix
        let address = defaults.string(forKey: prefix + localModelURL)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let port = loopbackPort(address)
        if let port, !standardPorts.contains(port), !settings.localServerAddresses.contains(address) {
            settings.localServerAddresses.append(address)
        }
        let provider = defaults.string(forKey: prefix + languageProvider)
        let name = defaults.string(forKey: prefix + localModelName)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if provider == LanguageProviderKind.localServer.rawValue, !name.isEmpty {
            // Only Ollama tags its names; on another server (or one not known) the name is kept as typed.
            let model = port == ollamaPort ? ModelKey.normalisedModel(name, server: .ollama) : name
            settings.pinFirstWhenFound = model
            settings.pinFirstUntil = now.addingTimeInterval(pinFor)
        }
        for key in oldKeys { defaults.removeObject(forKey: prefix + key) }
        settings.modelListMigrated = true
        return true
    }

    /// The port of an address on this Mac, read with the same rules as `LoopbackEndpoint` (only plain `http`, a
    /// loopback host, a port from 1 to 65535, 80 when left out, no user, query or fragment, and no path but `/v1`);
    /// nil for anything else. A text check only: nothing is looked up or connected to.
    static func loopbackPort(_ typed: String) -> Int? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 0x20 && $0.value != 0x7F }) else {
            return nil
        }
        if !text.contains("://") { text = "http://" + text }
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "http",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let rawHost = parts.host?.lowercased() else { return nil }
        let bare = rawHost.hasPrefix("[") && rawHost.hasSuffix("]") ? String(rawHost.dropFirst().dropLast()) : rawHost
        guard ["127.0.0.1", "::1", "localhost"].contains(bare) else { return nil }
        let path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard path.isEmpty || path.lowercased() == "v1" else { return nil }
        let port = parts.port ?? 80
        return (1...65_535).contains(port) ? port : nil
    }
}
