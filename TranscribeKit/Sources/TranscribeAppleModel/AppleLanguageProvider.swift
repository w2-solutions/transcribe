import Foundation
import FoundationModels
import Observation
import Synchronization
import TranscribeCore

/// Apple's on-device model as a `LanguageProviding` (`summaries-engine.md` "Targets"): the general use case with
/// permissive guardrails for content transformations (summarising what people said). Availability is read from
/// `SystemLanguageModel.availability` and watched with `withObservationTracking` (the model is `Observable`); the
/// handler is called after the change has landed, on no particular thread.
///
/// Chat (`AppleChatSession`) is built later (M15): until then `chatSession` throws `.unsupportedCapability`.
public final class AppleLanguageProvider: LanguageProviding {
    public let kind = LanguageProviderKind.apple
    private let model: SystemLanguageModel

    private struct State {
        var onChange: (@Sendable () -> Void)?
        var observing = false
    }
    private let state = Mutex(State())

    public init() {
        model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
    }

    public func availability() -> LanguageAvailability { AppleErrors.availability(model.availability) }

    public func supports(languageCode: String) -> Bool {
        model.supportsLocale(Locale(identifier: languageCode))
    }

    public func setOnAvailabilityChange(_ handler: @escaping @Sendable () -> Void) {
        let start = state.withLock { s in
            s.onChange = handler
            defer { s.observing = true }
            return !s.observing
        }
        if start { observe() }
    }

    /// Re-armed after every change: `withObservationTracking` fires once, before the new value is set, so the
    /// handler runs from a task that starts after it.
    private func observe() {
        withObservationTracking {
            _ = model.availability
        } onChange: { [weak self] in
            Task { [weak self] in
                guard let self else { return }
                self.state.withLock { $0.onChange }?()
                self.observe()
            }
        }
    }

    public func generator() throws -> any TextGenerating {
        if case .unavailable(let reason) = availability() { throw LanguageError.unavailable(reason) }
        return AppleTextGenerator(model: model)
    }

    public func chatSession(instructions: String, toolbox: (any ChatToolbox)?,
                            history: [ChatExchange]) throws -> any ChatSessioning {
        if case .unavailable(let reason) = availability() { throw LanguageError.unavailable(reason) }
        throw LanguageError.unsupportedCapability
    }
}
