import Foundation
import Synchronization
import TranscribeCore

/// The scripted `LanguageProviding` (`summaries-engine.md` "Targets"). Availability and the supported languages are
/// set by the test; `setAvailability` fires the change handler as a real availability change would. `generator()`
/// hands out the one `ScriptedTextGenerator` it holds (so a test reads every request from it), and `chatSession`
/// makes a `FakeChatSession` with the provider's chat reply and remembers it.
///
/// `Behaviour` is what the launch hook `TRANSCRIBE_LLM` names (read by `LaunchConfig` from M09): the raw values are
/// the hook's values.
public final class FakeLanguageProvider: LanguageProviding {
    public enum Behaviour: String, Sendable, CaseIterable {
        /// Available, default scripted replies.
        case available
        case ineligible
        case notEnabled
        case notReady
        /// Every call refuses.
        case refuse
        /// Every plain-text call loops (the guard cuts it); every draft fails with `.repetition`; chat loops.
        case loop
        /// 1 s per call and per snapshot.
        case slow
        /// Every call fails with a transient error.
        case fail
        /// No call ever finishes.
        case hold
    }

    /// The error `.fail` scripts: transient, by code only.
    public static let failure = LanguageError.other(code: -1)

    public let kind: LanguageProviderKind
    /// The generator every `generator()` call returns.
    public let textGenerator: ScriptedTextGenerator
    public let chatReply: FakeChatSession.Reply
    public let chatSnapshotDelay: Duration

    private struct State {
        var availability: LanguageAvailability
        var supportedLanguages: Set<String>?
        var onChange: (@Sendable () -> Void)?
        var chatSessions: [FakeChatSession] = []
        var generatorCalls = 0
    }
    private let state: Mutex<State>

    /// `supportedLanguages` nil supports every language.
    public init(kind: LanguageProviderKind = .fake, availability: LanguageAvailability = .available,
                supportedLanguages: Set<String>? = nil, generator: ScriptedTextGenerator = ScriptedTextGenerator(),
                chatReply: FakeChatSession.Reply = .answer(FakeChatSession.answer),
                chatSnapshotDelay: Duration = .zero) {
        self.kind = kind
        self.textGenerator = generator
        self.chatReply = chatReply
        self.chatSnapshotDelay = chatSnapshotDelay
        state = Mutex(State(availability: availability, supportedLanguages: supportedLanguages))
    }

    /// A provider that behaves as the launch hook says.
    public convenience init(behaviour: Behaviour, contextSize: Int = 4096) {
        let availability: LanguageAvailability = switch behaviour {
        case .ineligible: .unavailable(.deviceNotEligible)
        case .notEnabled: .unavailable(.appleIntelligenceOff)
        case .notReady: .unavailable(.modelNotReady)
        case .available, .refuse, .loop, .slow, .fail, .hold: .available
        }
        let slow = behaviour == .slow ? Duration.seconds(1) : .zero
        let responder: ScriptedTextGenerator.Responder = switch behaviour {
        case .refuse: { _ in .fail(.refusal) }
        case .fail: { _ in .fail(FakeLanguageProvider.failure) }
        case .hold: { _ in .hold }
        case .loop: { request in
            request.purpose == .draft
                ? .fail(.repetition)
                : .text(Array(repeating: FakeChatSession.loopSentence, count: 12).joined(separator: " "))
        }
        case .available, .ineligible, .notEnabled, .notReady, .slow: ScriptedTextGenerator.defaultReply
        }
        let chatReply: FakeChatSession.Reply = switch behaviour {
        case .refuse: .fail(.refusal)
        case .fail: .fail(FakeLanguageProvider.failure)
        case .hold: .hold
        case .loop: .loop
        case .available, .ineligible, .notEnabled, .notReady, .slow: .answer(FakeChatSession.answer)
        }
        let generator = ScriptedTextGenerator(contextSize: contextSize, callDelay: slow, snapshotDelay: slow,
                                              responder: responder)
        self.init(availability: availability, generator: generator, chatReply: chatReply, chatSnapshotDelay: slow)
    }

    public func availability() -> LanguageAvailability { state.withLock { $0.availability } }

    /// Sets the availability and, when it changed, fires the change handler.
    public func setAvailability(_ availability: LanguageAvailability) {
        let handler: (@Sendable () -> Void)? = state.withLock { s in
            guard s.availability != availability else { return nil }
            s.availability = availability
            return s.onChange
        }
        handler?()
    }

    public func setSupportedLanguages(_ languages: Set<String>?) {
        state.withLock { $0.supportedLanguages = languages }
    }

    public func supports(languageCode: String) -> Bool {
        let code = String(languageCode.lowercased().prefix(while: { $0 != "-" && $0 != "_" }))
        return state.withLock { $0.supportedLanguages.map { $0.contains(code) } ?? true }
    }

    public func setOnAvailabilityChange(_ handler: @escaping @Sendable () -> Void) {
        state.withLock { $0.onChange = handler }
    }

    public func generator() throws -> any TextGenerating {
        try state.withLock { s in
            if case .unavailable(let reason) = s.availability { throw LanguageError.unavailable(reason) }
            s.generatorCalls += 1
        }
        return textGenerator
    }

    public func chatSession(instructions: String, toolbox: (any ChatToolbox)?,
                            history: [ChatExchange]) throws -> any ChatSessioning {
        try state.withLock { s in
            if case .unavailable(let reason) = s.availability { throw LanguageError.unavailable(reason) }
            let session = FakeChatSession(info: textGenerator.info, instructions: instructions, toolbox: toolbox,
                                          history: history, reply: chatReply, snapshotDelay: chatSnapshotDelay)
            s.chatSessions.append(session)
            return session
        }
    }

    /// Every chat session made, in order.
    public var chatSessions: [FakeChatSession] { state.withLock { $0.chatSessions } }
    /// How many generators were handed out.
    public var generatorCalls: Int { state.withLock { $0.generatorCalls } }
}
