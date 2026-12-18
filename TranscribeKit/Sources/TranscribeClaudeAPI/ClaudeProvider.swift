import Foundation
import Synchronization
import TranscribeCore

/// The user's Claude key on this device and what Anthropic last said about it, shared by every Claude model's
/// provider. Thread-safe: generators report back from any thread. Never logs the key.
public final class ClaudeAccount: Sendable {
    /// After Anthropic says the credit is spent, a job tries again after this long (the plan's credit comes back at the
    /// start of each billing month, or the user buys some).
    public static let creditRecheck: TimeInterval = 3_600

    struct State {
        var key: String?
        var state: HostedKeyState = .none
        var outOfCreditAt: Date?
        var observers: [UUID: @Sendable () -> Void] = [:]
    }

    private let state = Mutex(State())
    private let clock: @Sendable () -> Date

    public init(clock: @escaping @Sendable () -> Date = { Date() }) { self.clock = clock }

    public var key: String? { state.withLock { $0.key } }
    public var keyState: HostedKeyState { state.withLock { $0.state } }

    /// A key came from the Keychain or was saved: it is taken as good until Anthropic says otherwise.
    func setKey(_ key: String?, state newState: HostedKeyState? = nil) {
        change { s in
            s.key = key
            s.state = key == nil ? .none : (newState ?? (s.state == .none ? .valid : s.state))
            if key == nil { s.outOfCreditAt = nil }
        }
    }

    func setState(_ newState: HostedKeyState) { change { $0.state = newState } }

    /// What a request learnt.
    func noteFailure(_ error: LanguageError) {
        switch error {
        case .unavailable(.keyRejected): change { $0.state = .rejected }
        case .unavailable(.outOfCredit):
            let now = clock()
            change { $0.state = .outOfCredit; $0.outOfCreditAt = now }
        default: return
        }
    }

    func noteSuccess() {
        guard state.withLock({ $0.state != .valid && $0.key != nil }) else { return }
        change { $0.state = .valid; $0.outOfCreditAt = nil }
    }

    /// Whether a model can run now. Out of credit, a job may try again once `creditRecheck` has passed.
    public func availability() -> LanguageAvailability {
        let now = clock()
        return state.withLock { s in
            guard s.key != nil else { return .unavailable(.notSetUp) }
            switch s.state {
            case .none: return .unavailable(.notSetUp)
            case .rejected: return .unavailable(.keyRejected)
            case .outOfCredit:
                if let at = s.outOfCreditAt, now.timeIntervalSince(at) >= Self.creditRecheck { return .available }
                return .unavailable(.outOfCredit)
            case .checking, .valid: return .available
            }
        }
    }

    func addObserver(_ id: UUID, _ handler: @escaping @Sendable () -> Void) {
        state.withLock { $0.observers[id] = handler }
    }

    func removeObserver(_ id: UUID) { _ = state.withLock { $0.observers.removeValue(forKey: id) } }

    private func change(_ body: (inout State) -> Void) {
        let handlers: [@Sendable () -> Void] = state.withLock { s in
            let before = (s.key, s.state)
            body(&s)
            return before == (s.key, s.state) ? [] : Array(s.observers.values)
        }
        handlers.forEach { $0() }
    }
}

/// One Claude model behind TranscribeCore's language protocols (`claude-summaries.md`). Its availability comes from
/// the account alone, so asking never touches the network. What it sends Anthropic is what Apple's model is given:
/// transcript text with speaker names, titles and the instructions; never audio, voice data or device names.
public final class ClaudeProvider: LanguageProviding {
    public let kind = LanguageProviderKind.remoteAPI
    public let model: String
    let account: ClaudeAccount
    private let transport: any ClaudeTransport
    private let maxInputTokens: Int?
    private let observerID = UUID()

    private struct Handler {
        var onChange: (@Sendable () -> Void)?
        var announced: LanguageAvailability
        var missed = false
    }

    private let handler: Mutex<Handler>

    public init(account: ClaudeAccount, model: String, transport: any ClaudeTransport, maxInputTokens: Int? = nil) {
        self.account = account
        self.model = model
        self.transport = transport
        self.maxInputTokens = maxInputTokens
        handler = Mutex(Handler(announced: account.availability()))
        account.addObserver(observerID) { [weak self] in self?.accountChanged() }
    }

    deinit { account.removeObserver(observerID) }

    var profile: ClaudeModelProfile { ClaudeModelProfile(model: model, maxInputTokens: maxInputTokens) }

    public func availability() -> LanguageAvailability { account.availability() }

    /// Claude's models write most languages well.
    public func supports(languageCode: String) -> Bool { true }

    public func setOnAvailabilityChange(_ handler: @escaping @Sendable () -> Void) {
        let missed = self.handler.withLock { h in
            h.onChange = handler
            defer { h.missed = false }
            return h.missed
        }
        if missed { handler() }
    }

    public func generator() throws -> any TextGenerating {
        let key = try readyKey()
        let account = account
        return ClaudeTextGenerator(profile: profile, transport: transport, apiKey: key,
                                   onFailure: { account.noteFailure($0) }, onSuccess: { account.noteSuccess() })
    }

    public func chatSession(instructions: String, toolbox: (any ChatToolbox)?,
                            history: [ChatExchange]) throws -> any ChatSessioning {
        let key = try readyKey()
        let account = account
        return ClaudeChatSession(profile: profile, transport: transport, apiKey: key, instructions: instructions,
                                 toolbox: toolbox, history: history,
                                 onFailure: { account.noteFailure($0) }, onSuccess: { account.noteSuccess() })
    }

    private func readyKey() throws -> String {
        if case .unavailable(let reason) = availability() { throw LanguageError.unavailable(reason) }
        guard let key = account.key else { throw LanguageError.unavailable(.notSetUp) }
        return key
    }

    private func accountChanged() {
        let now = availability()
        let call: (@Sendable () -> Void)? = handler.withLock { h in
            guard h.announced != now else { return nil }
            h.announced = now
            if h.onChange == nil { h.missed = true }
            return h.onChange
        }
        call?()
    }
}
