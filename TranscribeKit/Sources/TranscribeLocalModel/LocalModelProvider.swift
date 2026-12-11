import Foundation
import Synchronization
import TranscribeCore

/// What one model on a model server on this Mac can do right now (`model-providers.md` "The model list": the live
/// status of a row), as the server's monitor last saw it.
public enum LocalModelStatus: Sendable, Equatable {
    /// Nothing answers at the address, what answers is not a model server, or it could not be told this time where
    /// the model runs (Ollama's model list did not answer).
    case serverNotRunning
    /// The server is running and does not list the model (or lists it as one that cannot chat).
    case modelNotDownloaded
    /// LM Studio lists the model but has not loaded it (D21).
    case notLoaded
    /// The server lists the model, but it does not run on this Mac: Ollama passes its "cloud" models on to
    /// ollama.com. Transcribe never uses one.
    case notOnThisMac
    /// The server lists the model. `serverContext` is how many tokens it holds for a request, as far as it says.
    case ready(model: String, serverContext: Int)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    /// The status of `model` in a snapshot of its server.
    init(_ snapshot: ServerSnapshot, model: String) {
        switch snapshot.state {
        case .notRunning, .unverified, .strayed, .notOpenAI:
            self = .serverNotRunning
        case .running:
            if let facts = snapshot.facts(of: model) {
                self = facts.loaded == false
                    ? .notLoaded : .ready(model: facts.name, serverContext: facts.context ?? LocalModelProfile.cautiousContext)
            } else if ServerSnapshot.contains(model, in: snapshot.offered) {
                // `mlx_lm.server` offers every model in its cache; a provider for one exists only once the user chose
                // it (`LocalModelHub.chosenOffered`).
                let name = ServerSnapshot.match(model, in: snapshot.offered) ?? model
                self = .ready(model: name,
                              serverContext: snapshot.offeredContext[name] ?? LocalModelProfile.cautiousContext)
            } else if ServerSnapshot.contains(model, in: snapshot.elsewhere) {
                self = .notOnThisMac
            } else {
                self = .modelNotDownloaded
            }
        }
    }

    var availability: LanguageAvailability {
        switch self {
        case .ready: .available
        case .serverNotRunning: .unavailable(.serverNotRunning)
        case .modelNotDownloaded: .unavailable(.modelNotDownloaded)
        case .notLoaded: .unavailable(.notLoaded)
        case .notOnThisMac: .unavailable(.notOnThisMac)
        }
    }
}

/// One model on a model server on this Mac (Ollama, LM Studio, `mlx_lm.server`, llama.cpp), behind TranscribeCore's
/// language protocols (`model-providers.md`, blueprint §5). It speaks the OpenAI-compatible API through its server's
/// monitor (`LocalServerMonitor`), whose one loopback client every model of that server shares.
///
/// `availability()`, `generator()` and `chatSession` are called from the main actor, also from view bodies, so they
/// never touch the network: they answer from the monitor's last look. A call that fails because the server or the
/// model went away makes the monitor look again at once.
///
/// Ollama's context is learnt from Transcribe's own answers, not from looking (`ServerProbe.ollamaLook` says why):
/// after each answer the monitor reads what the model is loaded with (`confirmContext`), later jobs use that, and an
/// answer made with less than its job was budgeted for is failed as `contextExceeded` rather than kept.
///
/// What the model is sent is what Apple's model is sent: transcript text, speaker names and titles. Never audio or
/// voice data. Prompts and answers are never logged.
public final class LocalModelProvider: LanguageProviding {
    public let kind = LanguageProviderKind.localServer
    /// The model as its server names it.
    public let model: String
    let monitor: LocalServerMonitor
    private let traits = LocalModelTraits()
    private let observerID = UUID()

    private struct State {
        var onChange: (@Sendable () -> Void)?
        /// The availability last announced (or found when there was no handler yet).
        var announced: LanguageAvailability
        /// A change came before there was a handler to tell.
        var missedChange = false
    }

    private let state: Mutex<State>

    init(monitor: LocalServerMonitor, model: String) {
        self.monitor = monitor
        self.model = model
        state = Mutex(State(announced: LocalModelStatus(monitor.snapshot, model: model).availability))
        monitor.addObserver(observerID) { [weak self] in self?.monitorChanged() }
    }

    deinit { monitor.removeObserver(observerID) }

    /// The client requests go through: the monitor's, shared by every model of the server.
    var client: LoopbackHTTPClient { monitor.client }

    /// What the monitor's last look says about this model.
    public var status: LocalModelStatus { LocalModelStatus(monitor.snapshot, model: model) }

    public func availability() -> LanguageAvailability { status.availability }

    /// The models people run locally are multilingual, and the server does not say which languages one knows.
    public func supports(languageCode: String) -> Bool { true }

    public func setOnAvailabilityChange(_ handler: @escaping @Sendable () -> Void) {
        // A change can come before the handler is here: that change is told now, once.
        let missed = state.withLock { state in
            state.onChange = handler
            defer { state.missedChange = false }
            return state.missedChange
        }
        if missed { handler() }
    }

    public func generator() throws -> any TextGenerating {
        let profile = try ready()
        return LocalTextGenerator(client: monitor.client, profile: profile, traits: traits,
                                  confirm: { [weak self] in try await self?.confirmContext(profile) },
                                  onFailure: { [weak self] error in self?.noteFailure(error) })
    }

    public func chatSession(instructions: String, toolbox: (any ChatToolbox)?,
                            history: [ChatExchange]) throws -> any ChatSessioning {
        let profile = try ready()
        return LocalChatSession(client: monitor.client, profile: profile, traits: traits, instructions: instructions,
                                toolbox: toolbox, history: history,
                                confirm: { [weak self] in try await self?.confirmContext(profile) },
                                onFailure: { [weak self] error in self?.noteFailure(error) })
    }

    /// Looks at the server now and returns what it found about this model; the availability handler is called when
    /// that changed.
    @discardableResult
    public func refresh() async -> LocalModelStatus {
        await monitor.look()
        return status
    }

    /// After an answer from Ollama: an answer that got less context than `profile` promised its job is not kept, since
    /// the start of its prompt, instructions included, may have been cut. The monitor keeps the context for later jobs.
    func confirmContext(_ profile: LocalModelProfile) async throws {
        guard let context = await monitor.confirmContext(model: profile.model) else { return }
        if context < profile.serverContext { throw LanguageError.contextExceeded(limit: context, used: 0) }
    }

    private func ready() throws -> LocalModelProfile {
        let status = status
        guard case .ready(let listed, let serverContext) = status else {
            throw LanguageError.unavailable(status.availability.unavailableReason ?? .serverNotRunning)
        }
        let snapshot = monitor.snapshot
        return LocalModelProfile(model: listed, serverContext: serverContext, tools: snapshot.facts(of: listed)?.tools,
                                 kind: snapshot.kind ?? monitor.kind)
    }

    /// The monitor's snapshot changed: the handler hears of it when this model's availability changed. A context that
    /// only became known changes what later jobs can use, not whether the model is available, so it is no
    /// announcement.
    private func monitorChanged() {
        let now = availability()
        let handler: (@Sendable () -> Void)? = state.withLock { state in
            guard state.announced != now else { return nil }
            state.announced = now
            if state.onChange == nil { state.missedChange = true }
            return state.onChange
        }
        handler?()
    }

    /// A call failed because the server or the model went away: the monitor looks again at once, so the status and
    /// the jobs follow without waiting for the next poll. A server that stops part way through an answer just closes
    /// the stream (`endedEarly`), and one that hangs times out.
    private func noteFailure(_ error: LanguageError) {
        switch error {
        case .unavailable, .timeout, .other(code: LocalErrors.Code.endedEarly): monitor.lookNow()
        default: return
        }
    }
}

/// What requests have taught Transcribe about a model since its provider was made, shared by its generators and
/// chat sessions. Kept in memory only.
final class LocalModelTraits: Sendable {
    private struct Values {
        var refusesNoThinking = false
        var acceptsNoThinking = false
        var thinksAnyway = false
        var opensInThinking = false
        var refusesTools = false
    }

    private let values = Mutex(Values())

    /// The server answered an error to `reasoning_effort: none`: it is left out from then on.
    var refusesNoThinking: Bool {
        get { values.withLock { $0.refusesNoThinking } }
        set { values.withLock { $0.refusesNoThinking = newValue } }
    }

    /// The server answered a request that asked for no thinking: a later 400 is about something else, so it is not
    /// asked again without the fields first (D24).
    var acceptsNoThinking: Bool {
        get { values.withLock { $0.acceptsNoThinking } }
        set { values.withLock { $0.acceptsNoThinking = newValue } }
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

    /// The server refused a request with tools, or the model wrote a call as text (D24): chats offer it no tools
    /// from then on (`LocalModelProfile.offersTools`), and the chat engine rebuilds the one that found out.
    var refusesTools: Bool {
        get { values.withLock { $0.refusesTools } }
        set { values.withLock { $0.refusesTools = newValue } }
    }
}
