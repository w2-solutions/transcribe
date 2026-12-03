import Foundation
import Observation
import TranscribeCore

// The providers a device can make summaries and answer chats with (`summaries-engine.md` "Stub providers" and
// "Choosing a provider"). Apple's on-device model is the only real one; the two stubs hold the place of a model
// server the user runs and of a hosted model with an API key. They are hidden in Settings until they work (Liam,
// 2026-12-03), reachable only with `-showModelProviders`.

/// A model server the user runs (Ollama, LM Studio). A stub: never available, never generates. It has no network
/// code at all (it opens no connection of any kind), so the product rule on network use holds; a real one needs
/// Liam's decision first.
public final class LocalServerProvider: LanguageProviding {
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

/// A hosted model reached with an API key. A stub: never available, never generates, with no network code at all
/// (see `LocalServerProvider`). Its key is never stored (`LanguageProviders.remoteAPIKey`).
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
/// The on-device provider has one availability handler: this object takes it, bumps `availabilityRevision` (views
/// observe it) and tells every observer added with `addAvailabilityObserver`, on the main actor.
@MainActor @Observable
public final class LanguageProviders {
    /// Apple's model (or the fake in test runs).
    public let onDevice: any LanguageProviding
    public let localServer = LocalServerProvider()
    public let remoteAPI = RemoteAPIProvider()
    /// The Mac with `-showModelProviders`: Settings shows the picker, and the saved choice is used.
    public let showsChoice: Bool
    /// The hosted model's API key, in memory only (never UserDefaults or any other store): kept until Transcribe
    /// quits. The stub never sends it anywhere.
    public var remoteAPIKey = ""
    /// Bumped whenever the on-device provider's availability may have changed.
    public private(set) var availabilityRevision = 0

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var observers: [@MainActor () -> Void] = []

    public init(onDevice: any LanguageProviding, settings: AppSettings, platform: DevicePlatform, showsChoice: Bool) {
        self.onDevice = onDevice
        self.settings = settings
        self.showsChoice = showsChoice && platform == .mac
        onDevice.setOnAvailabilityChange { [weak self] in
            Task { @MainActor in self?.availabilityChanged() }
        }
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

    /// Called on the main actor after every availability change of the on-device provider.
    public func addAvailabilityObserver(_ observer: @escaping @MainActor () -> Void) {
        observers.append(observer)
    }

    private func availabilityChanged() {
        availabilityRevision += 1
        for observer in observers { observer() }
    }

    /// A saved `apple` (or `fake`) means the on-device provider, whatever its kind.
    private static func kind(_ saved: LanguageProviderKind, onDevice: LanguageProviderKind) -> LanguageProviderKind {
        switch saved {
        case .localServer, .remoteAPI: saved
        case .apple, .fake: onDevice
        }
    }
}
