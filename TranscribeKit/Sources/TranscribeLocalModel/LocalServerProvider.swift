import Foundation
import os
import Synchronization
import TranscribeCore

/// A model server the user runs on this Mac (Ollama, LM Studio, `mlx_lm.server`, llama.cpp), behind TranscribeCore's
/// language protocols (`model-providers.md`). It speaks the OpenAI-compatible API and reaches only this Mac's
/// loopback address (`LoopbackEndpoint`, `LoopbackHTTPClient`).
///
/// `availability()`, `generator()` and `chatSession` are called from the main actor, also from view bodies, so they
/// never touch the network: they answer from the last look at the server (`refresh()`), which a quiet task repeats
/// while the provider lives (every 10 s while the server or the model is missing, every 60 s while it is ready) and
/// which any failed call triggers at once.
///
/// Ollama's context is learnt from Transcribe's own answers, not from looking (`LocalServerProbe.serverFacts` says
/// why): after each answer `confirmContext` reads what the model is loaded with, later jobs use that, and an answer
/// made with less than its job was budgeted for is failed as `contextExceeded` rather than kept.
///
/// What the model is sent is what Apple's model is sent: transcript text, speaker names and titles. Never audio or
/// voice data. Prompts and answers are never logged.
public final class LocalServerProvider: LanguageProviding {
    public let kind = LanguageProviderKind.localServer
    /// The address and model name as the user wrote them.
    public let address: String
    public let model: String
    /// Nil when the address is not a loopback address: nothing is ever sent.
    public let endpoint: LoopbackEndpoint?

    private let client: LoopbackHTTPClient?
    private let traits = LocalModelTraits()
    private let intervals: (missing: Duration, ready: Duration)
    private let polls: Bool

    private struct State {
        var status: LocalServerStatus
        var onChange: (@Sendable () -> Void)?
        var poller: Task<Void, Never>?
        /// Counts the looks started, so that of two looks running at once the later one decides.
        var looks = 0
        /// A change came before there was a handler to tell.
        var missedChange = false
        var isOllama = false
        /// The context Ollama held straight after one of Transcribe's own answers.
        var ollamaContext: Int?
    }

    private let state: Mutex<State>

    /// - Parameter polls: whether the provider keeps looking at the server by itself; tests turn it off and call
    ///   `refresh()`.
    public init(address: String, model: String, polls: Bool = true,
                missingInterval: Duration = .seconds(10), readyInterval: Duration = .seconds(60)) {
        self.address = address
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = LoopbackEndpoint(address)
        self.endpoint = endpoint
        intervals = (missingInterval, readyInterval)
        let isSetUp = endpoint != nil && !self.model.isEmpty
        client = isSetUp ? endpoint.map { LoopbackHTTPClient(endpoint: $0) } : nil
        // Until the first look ends the server counts as not running; on loopback that is a few milliseconds.
        state = Mutex(State(status: isSetUp ? .serverNotRunning : .notSetUp))
        self.polls = polls && isSetUp
        if self.polls { startPolling() }
    }

    deinit { state.withLock { $0.poller?.cancel() } }

    /// What the last look at the server found.
    public var status: LocalServerStatus { state.withLock { $0.status } }

    public func availability() -> LanguageAvailability {
        switch status {
        case .ready: .available
        case .notSetUp: .unavailable(.notSetUp)
        case .serverNotRunning: .unavailable(.serverNotRunning)
        case .modelNotDownloaded: .unavailable(.modelNotDownloaded)
        // Never used, so to the rest of the app it is a model that is not set up; Settings says why.
        case .notOnThisMac: .unavailable(.notSetUp)
        }
    }

    /// The models people run locally are multilingual, and the server does not say which languages one knows.
    public func supports(languageCode: String) -> Bool { true }

    public func setOnAvailabilityChange(_ handler: @escaping @Sendable () -> Void) {
        // The first look starts in `init` and can end before the handler is here: that change is told now.
        let missed = state.withLock { state in
            state.onChange = handler
            defer { state.missedChange = false }
            return state.missedChange
        }
        if missed { handler() }
    }

    public func generator() throws -> any TextGenerating {
        let (client, profile) = try ready()
        return LocalTextGenerator(client: client, profile: profile, traits: traits,
                                  confirm: { [weak self] in try await self?.confirmContext(profile) },
                                  onFailure: { [weak self] error in self?.noteFailure(error) })
    }

    public func chatSession(instructions: String, toolbox: (any ChatToolbox)?,
                            history: [ChatExchange]) throws -> any ChatSessioning {
        let (client, profile) = try ready()
        return LocalChatSession(client: client, profile: profile, traits: traits, instructions: instructions,
                                history: history,
                                confirm: { [weak self] in try await self?.confirmContext(profile) },
                                onFailure: { [weak self] error in self?.noteFailure(error) })
    }

    /// After an answer from Ollama: the context the model is loaded with now is the one that answer got. It is kept
    /// for the jobs that follow, and an answer that got less than `profile` promised its job is not kept: the start
    /// of its prompt, instructions included, may have been cut.
    func confirmContext(_ profile: LocalModelProfile) async throws {
        guard let client, state.withLock({ $0.isOllama }) else { return }
        guard let answer = try? await client.get("/api/ps", timeout: 1), answer.status == 200,
              let loaded = LocalServerProbe.ollamaContext(in: answer.body, model: profile.model) else { return }
        let context = LocalModelProfile(model: profile.model, serverContext: loaded).serverContext
        state.withLock { state in
            state.ollamaContext = context
            if case .ready(let model, let old) = state.status, old != context {
                Self.log.notice("local model: context \(context, privacy: .public)")
                state.status = .ready(model: model, serverContext: context)
            }
        }
        if context < profile.serverContext { throw LanguageError.contextExceeded(limit: context, used: 0) }
    }

    private func ready() throws -> (LoopbackHTTPClient, LocalModelProfile) {
        guard let client, case .ready(let listed, let serverContext) = status else {
            throw LanguageError.unavailable(availability().unavailableReason ?? .notSetUp)
        }
        return (client, LocalModelProfile(model: listed, serverContext: serverContext))
    }

    /// Looks at the server now and returns what it found; the availability handler is called when it changed.
    @discardableResult
    public func refresh() async -> LocalServerStatus {
        guard let client else { return .notSetUp }
        let (look, ollamaContext) = state.withLock { state in
            state.looks += 1
            return (state.looks, state.ollamaContext)
        }
        let finding = await LocalServerProbe.run(client: client, model: model, ollamaContext: ollamaContext)
        // A look that was cancelled (the poll was restarted, or the provider is going away) found nothing out.
        guard finding.failure != .cancelled else { return status }
        var found = finding.status
        let handler: (@Sendable () -> Void)? = state.withLock { state in
            // A later look is running or done: it decides, not this one.
            guard look == state.looks else {
                found = state.status
                return nil
            }
            state.isOllama = finding.isOllama
            guard state.status != found else { return nil }
            Self.log.notice("local model: \(Self.logName(found), privacy: .public) \(Self.logName(finding.failure), privacy: .public)")
            // A context that only became known (the model was loaded) changes what later jobs can use, not whether
            // the model is available, so it needs no announcement; every other change does.
            let announce = state.status.isReady != found.isReady || !found.isReady
            state.status = found
            guard announce else { return nil }
            if state.onChange == nil { state.missedChange = true }
            return state.onChange
        }
        handler?()
        return found
    }

    /// A call failed because the server or the model went away: look again at once, so the status and the jobs
    /// follow without waiting for the next poll, and keep looking at the pace of a missing server. A server that
    /// stops part way through an answer just closes the stream (`endedEarly`), and one that hangs times out.
    private func noteFailure(_ error: LanguageError) {
        switch error {
        case .unavailable, .timeout, .other(code: LocalErrors.Code.endedEarly): break
        default: return
        }
        if polls { startPolling() } else { Task { [weak self] in await self?.refresh() } }
    }

    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "summary")

    /// The status for the log: its case and the context, never the address or the model's name.
    static func logName(_ status: LocalServerStatus) -> String {
        switch status {
        case .notSetUp: "notSetUp"
        case .serverNotRunning: "serverNotRunning"
        case .modelNotDownloaded: "modelNotDownloaded"
        case .notOnThisMac: "notOnThisMac"
        case .ready(_, let serverContext): "ready context \(serverContext)"
        }
    }

    static func logName(_ failure: LoopbackHTTPClient.Failure?) -> String {
        switch failure {
        case nil: ""
        case .notRunning: "(no answer)"
        case .timedOut: "(timed out)"
        case .cancelled: "(cancelled)"
        case .invalidResponse(let status): "(not a model server, status \(status))"
        case .blockedBySystem: "(blocked by App Transport Security)"
        case .strayed: "(reached a non-loopback address)"
        case .other(let code): "(error \(code))"
        }
    }

    private func startPolling() {
        let intervals = intervals
        let task = Task { [weak self] in
            while !Task.isCancelled {
                guard let found = await self?.refresh() else { return }
                try? await Task.sleep(for: found.isReady ? intervals.ready : intervals.missing)
            }
        }
        state.withLock { state in
            state.poller?.cancel()
            state.poller = task
        }
    }
}

/// What requests have taught Transcribe about a model since the provider was made, shared by its generators and
/// chat sessions. Kept in memory only.
final class LocalModelTraits: Sendable {
    private struct Values {
        var refusesNoThinking = false
        var thinksAnyway = false
        var opensInThinking = false
    }

    private let values = Mutex(Values())

    /// The server answered an error to `reasoning_effort: none`: it is left out from then on.
    var refusesNoThinking: Bool {
        get { values.withLock { $0.refusesNoThinking } }
        set { values.withLock { $0.refusesNoThinking = newValue } }
    }

    /// The model spent a whole answer thinking although it was asked not to: requests get the thinking allowance
    /// from then on.
    var thinksAnyway: Bool {
        get { values.withLock { $0.thinksAnyway } }
        set { values.withLock { $0.thinksAnyway = newValue } }
    }

    /// An answer closed a thinking block it never opened: the model's chat template opens it in the prompt, so
    /// every answer starts inside the thinking and nothing shows until it closes.
    var opensInThinking: Bool {
        get { values.withLock { $0.opensInThinking } }
        set { values.withLock { $0.opensInThinking = newValue } }
    }
}
