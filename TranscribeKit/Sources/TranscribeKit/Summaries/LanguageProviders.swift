import Foundation
import Observation
import TranscribeCore

// The providers a device can make summaries and answer chats with (`summaries-engine.md` "Stub providers";
// `model-providers.md`). Apple's on-device model is always there. Models on a model server the user runs on this Mac
// are real, but live in their own module (`TranscribeLocalModel`), which the Mac app hands in as a `LocalModelSource`;
// Claude's models, with the user's own API key, live in `TranscribeClaudeAPI`, which both apps hand in as a
// `HostedModelSource` (`claude-summaries.md`): nothing in this folder can open a connection.

/// A hosted model of another company. A stub: never available, never generates, with no network code at all, and no
/// row in the model list (only Claude's hosted models are built, through `HostedModelSource`).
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

/// The providers of this device's rows of the model list (`model-providers.md`, blueprint §5): Apple's model (or the
/// scripted fake in fake-engine and UI-test runs) as the row `apple`, and, on a Mac, the models on model servers on
/// this Mac as the rows a `LocalModelSource` reports. One provider per row (`provider(for:)`); `ownRows()` gives the
/// rows with their status and the identity they write in a summary's `by`. Shared copies (`sharing.md`) only ever use
/// `onDevice`.
///
/// Each provider has one availability handler: this object takes Apple's, and the local source's change handler, bumps
/// `availabilityRevision` (views observe it) and tells every observer added with `addAvailabilityObserver`, on the main
/// actor.
@MainActor @Observable
public final class LanguageProviders {
    /// Apple's model (or the fake in test runs): the row `apple`.
    public let onDevice: any LanguageProviding
    /// The models on model servers on this Mac; nil on the iPhone and iPad, and until the detection milestone builds it.
    public let local: (any LocalModelSource)?
    /// Claude's models with the user's API key (`claude-summaries.md`); nil when the app hands in none.
    public let hosted: (any HostedModelSource)?
    public let platform: DevicePlatform
    /// Bumped whenever a provider's availability or the local source's rows may have changed.
    public private(set) var availabilityRevision = 0

    @ObservationIgnored private var observers: [@MainActor () -> Void] = []
    /// The model id Apple's provider last named while available (`by.model`), and the availability it was read at.
    @ObservationIgnored private var onDeviceModel: (availability: LanguageAvailability, id: String?)?

    /// `local` counts on a Mac only: local servers are Mac only.
    public init(onDevice: any LanguageProviding, local: (any LocalModelSource)? = nil,
                hosted: (any HostedModelSource)? = nil, platform: DevicePlatform) {
        self.onDevice = onDevice
        self.local = platform == .mac ? local : nil
        self.hosted = hosted
        self.platform = platform
        onDevice.setOnAvailabilityChange { [weak self] in
            Task { @MainActor in self?.availabilityChanged() }
        }
        self.local?.setOnChange { [weak self] in self?.availabilityChanged() }
        self.hosted?.setOnChange { [weak self] in self?.availabilityChanged() }
    }

    // MARK: Rows

    /// This device's rows: Apple's (none on a device that can't run it), then the local source's, in its order. Each
    /// carries the provider kind and model id it writes in a summary's `by` (the identity "retry once by another model"
    /// compares, D15): a model server's row writes the model of its key (`SummaryJobs.byModel`), so the identity is that
    /// string too.
    ///
    /// Apple's row: available or `unsupportedLanguage` → ready; Apple Intelligence off → `a`; the model not ready → `p`;
    /// `deviceNotEligible` → no row; anything else → `u`. The fake provider gives the key `apple` with its own kind and
    /// model id, so fake runs compare like real ones.
    public func ownRows() -> [ModelReporter.OwnRow] {
        var rows: [ModelReporter.OwnRow] = []
        let availability = onDevice.availability()
        if let status = Self.appleStatus(availability) {
            rows.append(ModelReporter.OwnRow(key: .apple, status: status, provider: onDevice.kind.rawValue,
                                             model: onDeviceModelID(availability)))
        }
        for row in local?.rows ?? [] {
            guard case .local = row.key else { continue }
            rows.append(ModelReporter.OwnRow(key: row.key, status: row.status,
                                             provider: LanguageProviderKind.localServer.rawValue,
                                             model: row.key.model, contextSize: row.contextSize,
                                             supportsTools: row.supportsTools))
        }
        // Claude's rows write the model of their key, as a model server's do, with the kind `remoteAPI`.
        for row in hosted?.rows ?? [] where ClaudeModels.isClaude(row.key) {
            rows.append(ModelReporter.OwnRow(key: row.key, status: row.status,
                                             provider: LanguageProviderKind.remoteAPI.rawValue,
                                             model: row.key.model, contextSize: row.contextSize,
                                             supportsTools: row.supportsTools))
        }
        return rows
    }

    /// The provider of one of this device's rows: Apple's (or the fake) for `apple`, the local source's for a local
    /// key, the hosted source's for a chosen Claude model; nil for any other key, or a key its source does not have.
    public func provider(for key: ModelKey) -> (any LanguageProviding)? {
        switch key {
        case .apple: onDevice
        case .local: local?.provider(for: key)
        case .hosted: hosted?.provider(for: key)
        case .unknown: nil
        }
    }

    /// Apple's row status for an availability (blueprint §5 "Apple row mapping"); nil: no row.
    public nonisolated static func appleStatus(_ availability: LanguageAvailability) -> RowStatus? {
        switch availability {
        case .available, .unavailable(.unsupportedLanguage): .ready
        case .unavailable(.appleIntelligenceOff): .aiOff
        case .unavailable(.modelNotReady): .preparing
        case .unavailable(.deviceNotEligible): nil
        case .unavailable: .unavailable
        }
    }

    /// The model id Apple's provider names, read from a generator only when the availability changed since the last
    /// read (a generator is not made for every status read). The last id read is kept while the model is unavailable.
    private func onDeviceModelID(_ availability: LanguageAvailability) -> String? {
        if let cached = onDeviceModel, cached.availability == availability { return cached.id }
        let id = availability.isAvailable ? ((try? onDevice.generator())?.info.modelID ?? onDeviceModel?.id)
            : onDeviceModel?.id
        onDeviceModel = (availability, id)
        return id
    }

    // MARK: Observers

    /// Called on the main actor after every availability change of a provider.
    public func addAvailabilityObserver(_ observer: @escaping @MainActor () -> Void) {
        observers.append(observer)
    }

    private func availabilityChanged() {
        availabilityRevision += 1
        for observer in observers { observer() }
    }
}
