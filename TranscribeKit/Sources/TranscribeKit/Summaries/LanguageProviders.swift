import Foundation
import Observation
import TranscribeCore

// The providers a device can make summaries and answer chats with (`summaries-engine.md` "Stub providers" and
// "Choosing a provider"; `model-providers.md`). Apple's on-device model is always there. A model server the user
// runs on this Mac is real, but lives in its own module (`TranscribeLocalModel`), which the Mac app hands in as a
// factory: nothing in this folder can open a connection. A hosted model with an API key is still a stub. Both are
// reachable only with `-showModelProviders` until the model list is built.

/// The place of a model server where none can be reached: on the iPhone and iPad (local servers are Mac only), in
/// tests, and on a Mac until `LanguageProviders` is given a factory. Never available, never generates, and it has no
/// network code at all.
public final class NoLocalServerProvider: LanguageProviding {
    public let kind = LanguageProviderKind.localServer
    public init() {}
    public func availability() -> LanguageAvailability { .unavailable(.notSetUp) }
    public func supports(languageCode: String) -> Bool { false }
    /// Availability never changes, so the handler is never kept or called.
    public func setOnAvailabilityChange(_ handler: @escaping @Sendable () -> Void) {}
    public func generator() throws -> any TextGenerating { throw LanguageError.unavailable(.notSetUp) }
    public func chatSession(instructions: String, toolbox: (any ChatToolbox)?,
                            history: [ChatExchange]) throws -> any ChatSessioning {
        throw LanguageError.unavailable(.notSetUp)
    }
}

/// Makes the provider for a model server on this Mac from the address and model name the user typed. The Mac app
/// passes `TranscribeLocalModel`'s; the provider it returns answers "not set up" for an empty or non-loopback
/// address and then never connects.
public typealias LocalServerFactory = @MainActor (_ address: String, _ model: String) -> any LanguageProviding

/// A hosted model reached with an API key. A stub: never available, never generates, with no network code at all.
/// Its key is never stored (`LanguageProviders.remoteAPIKey`).
public final class RemoteAPIProvider: LanguageProviding {
    public let kind = LanguageProviderKind.remoteAPI
    public init() {}
    public func availability() -> LanguageAvailability { .unavailable(.notSetUp) }
    public func supports(languageCode: String) -> Bool { false }
    /// Availability never changes, so the handler is never kept or called.
    public func setOnAvailabilityChange(_ handler: @escaping @Sendable () -> Void) {}
    public func generator() throws -> any TextGenerating { throw LanguageError.unavailable(.notSetUp) }
    public func chatSession(instructions: String, toolbox: (any ChatToolbox)?,
                            history: [ChatExchange]) throws -> any ChatSessioning {
        throw LanguageError.unavailable(.notSetUp)
    }
}

/// Which provider this device uses. The Mac honours `settings.languageProvider` only when launched with
/// `-showModelProviders` (`showsChoice`); otherwise, and always on the iPhone and iPad, it is the on-device provider
/// (Apple's model, or the scripted fake in fake-engine and UI-test runs), so a stray saved choice can never stop
/// summaries. Shared copies (`sharing.md`) only ever use `onDevice`.
///
/// Each provider has one availability handler: this object takes it, bumps `availabilityRevision` (views observe it)
/// and tells every observer added with `addAvailabilityObserver`, on the main actor.
@MainActor @Observable
public final class LanguageProviders {
    /// Apple's model (or the fake in test runs).
    public let onDevice: any LanguageProviding
    /// The model server on this Mac, made from `settings.localModelURL` and `localModelName` and made again when
    /// either changes. Only with `showsChoice` and a factory; otherwise the placeholder, so a Mac that does not show
    /// the choice never looks for a server.
    public private(set) var localServer: any LanguageProviding = NoLocalServerProvider()
    public let remoteAPI = RemoteAPIProvider()
    /// The Mac with `-showModelProviders`: Settings shows the picker, and the saved choice is used.
    public let showsChoice: Bool
    /// The hosted model's API key, in memory only (never UserDefaults or any other store): kept until Transcribe
    /// quits. The stub never sends it anywhere.
    public var remoteAPIKey = ""
    /// Bumped whenever a provider's availability may have changed, and when the local server's provider is replaced.
    public private(set) var availabilityRevision = 0

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var observers: [@MainActor () -> Void] = []
    @ObservationIgnored private let makeLocalServer: LocalServerFactory?
    /// The address and model name the current `localServer` was made from.
    @ObservationIgnored private var localServerKey: [String]?

    public init(onDevice: any LanguageProviding, settings: AppSettings, platform: DevicePlatform, showsChoice: Bool,
                localServer: LocalServerFactory? = nil) {
        self.onDevice = onDevice
        self.settings = settings
        self.showsChoice = showsChoice && platform == .mac
        makeLocalServer = self.showsChoice ? localServer : nil
        onDevice.setOnAvailabilityChange { [weak self] in
            Task { @MainActor in self?.availabilityChanged() }
        }
        followLocalServerSettings()
    }

    /// The kind in use: the saved choice on a Mac with `showsChoice`, else the on-device provider's.
    public var chosenKind: LanguageProviderKind {
        showsChoice ? Self.kind(settings.languageProvider, onDevice: onDevice.kind) : onDevice.kind
    }

    /// The provider in use (`chosenKind`).
    public var current: any LanguageProviding { provider(for: chosenKind) }

    /// The provider of a kind; `apple` and `fake` are the on-device provider.
    public func provider(for kind: LanguageProviderKind) -> any LanguageProviding {
        switch kind {
        case .localServer: localServer
        case .remoteAPI: remoteAPI
        case .apple, .fake: onDevice
        }
    }

    /// Called on the main actor after every availability change of a provider.
    public func addAvailabilityObserver(_ observer: @escaping @MainActor () -> Void) {
        observers.append(observer)
    }

    private func availabilityChanged() {
        availabilityRevision += 1
        for observer in observers { observer() }
    }

    /// Makes the local server's provider from the saved address and model name, and again whenever either changes.
    /// The provider it replaces is dropped (a job running on it finishes on it).
    private func followLocalServerSettings() {
        guard let makeLocalServer else { return }
        let key = withObservationTracking {
            [settings.localModelURL, settings.localModelName]
        } onChange: { [weak self] in
            Task { @MainActor in self?.followLocalServerSettings() }
        }
        guard key != localServerKey else { return }
        let isFirst = localServerKey == nil
        localServerKey = key
        let provider = makeLocalServer(key[0], key[1])
        provider.setOnAvailabilityChange { [weak self, weak provider] in
            Task { @MainActor in
                // A provider that was replaced meanwhile has nothing to say.
                guard let self, let provider, provider === self.localServer else { return }
                self.availabilityChanged()
            }
        }
        localServer = provider
        if !isFirst { availabilityChanged() }
    }

    /// A saved `apple` (or `fake`) means the on-device provider, whatever its kind.
    private static func kind(_ saved: LanguageProviderKind, onDevice: LanguageProviderKind) -> LanguageProviderKind {
        switch saved {
        case .localServer, .remoteAPI: saved
        case .apple, .fake: onDevice
        }
    }
}
