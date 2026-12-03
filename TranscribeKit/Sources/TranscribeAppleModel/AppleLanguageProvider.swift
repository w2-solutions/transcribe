import Foundation
import FoundationModels
import Observation
import Synchronization
import TranscribeCore

/// Apple's on-device model as a `LanguageProviding` (`summaries-engine.md` "Targets"): the general use case with
/// permissive guardrails for content transformations (summarising what people said). Availability is read from
/// `SystemLanguageModel.availability` and watched with `Observations` (the model is `Observable`), which hands over
/// each value after it is set and watches without a gap; the handler is called on no particular thread.
///
/// Chat runs in an `AppleChatSession` (M15) on the same model.
public final class AppleLanguageProvider: LanguageProviding {
    public let kind = LanguageProviderKind.apple
    private let model: SystemLanguageModel

    private struct State {
        var onChange: (@Sendable () -> Void)?
        var watcher: Task<Void, Never>?
    }
    private let state = Mutex(State())

    public init() {
        model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
    }

    deinit { state.withLock { $0.watcher?.cancel() } }

    public func availability() -> LanguageAvailability { AppleErrors.availability(model.availability) }

    public func supports(languageCode: String) -> Bool {
        model.supportsLocale(Locale(identifier: languageCode))
    }

    public func setOnAvailabilityChange(_ handler: @escaping @Sendable () -> Void) {
        let model = model
        let initial = availability()
        state.withLock { s in
            s.onChange = handler
            guard s.watcher == nil else { return }
            s.watcher = Self.watch(initial: initial, { AppleErrors.availability(model.availability) }) { [weak self] in
                self?.state.withLock { $0.onChange }?()
            }
        }
    }

    /// Calls `onChange` whenever `read` gives a value other than the last one seen (starting from `initial`, read
    /// when watching began, so a change before the first value arrives is not missed). `Observations` hands over
    /// values after they are set, and keeps watching between them, so `onChange` always finds the new value and a
    /// quick second change is never lost. Runs until the task is cancelled.
    static func watch(initial: LanguageAvailability,
                      _ read: @escaping @isolated(any) @Sendable () -> LanguageAvailability,
                      onChange: @escaping @Sendable () -> Void) -> Task<Void, Never> {
        Task {
            var last = initial
            for await value in Observations(read) where value != last {
                last = value
                onChange()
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
        return AppleChatSession(model: model, instructions: instructions, toolbox: toolbox, history: history)
    }
}
