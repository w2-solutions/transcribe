import Foundation
import os
import Synchronization
import TranscribeCore

/// Watches one address on this Mac for a model server (`model-providers.md`, blueprint §5, D20 to D22): one
/// `LoopbackHTTPClient` for the address, shared by every model's provider on it, and one quiet task that looks at the
/// server (`ServerProbe`) again and again, at D20's pace:
/// - before anything has answered at one of the usual ports, every 30 s (`Pace.idle`; a refused loopback connection
///   costs nothing);
/// - once a server has answered, every 10 s while it or its models are missing and every 60 s while it lists models;
/// - something that answers but is not an OpenAI-compatible server, every 5 min (a developer's own web app on 8080);
///   a server error (llama.cpp's 503 while its model loads) is a busy model server, looked at again in 10 s;
/// - at once when a call fails because the server or the model went away (`lookNow`).
/// Typed addresses use the 10 s and 60 s pace from the start.
///
/// Everything the providers answer on the main actor comes from the last look (`snapshot`), never from the network.
/// Ollama's context is learnt per model from Transcribe's own answers (`confirmContext`), not from looking.
///
/// Logs only the state, the kind and counts: never the address or a model's name.
final class LocalServerMonitor: Sendable {
    /// How often to look (D20).
    struct Pace: Sendable, Equatable {
        /// Nothing has answered yet in this run.
        var idle: Duration
        /// A server answered before, and it or its models are missing now.
        var missing: Duration
        /// The server lists models.
        var ready: Duration
        /// Something answers that is not a model server.
        var notOpenAI: Duration

        /// Ollama's, LM Studio's and 8080: looked at for whoever may start a server there.
        static let usual = Pace(idle: .seconds(30), missing: .seconds(10), ready: .seconds(60), notOpenAI: .seconds(300))
        /// An address the user typed: they said a model server is there.
        static let typed = Pace(idle: .seconds(10), missing: .seconds(10), ready: .seconds(60), notOpenAI: .seconds(10))
    }

    let endpoint: LoopbackEndpoint
    /// The one client of this address: every provider on it sends through this one.
    let client: LoopbackHTTPClient
    let pace: Pace

    private struct State {
        var rule: KindRule
        var snapshot = ServerSnapshot.notLooked
        /// A look has ended (the snapshot is no longer the placeholder).
        var looked = false
        /// An OpenAI-compatible server answered at least once in this run.
        var answered = false
        /// Counts the looks started, so that of two looks running at once the later one decides.
        var looks = 0
        var polls: Bool
        var poller: Task<Void, Never>?
        /// The context Ollama gave each model straight after one of Transcribe's own answers.
        var ollamaContext: [String: Int] = [:]
        /// What `/api/show` said per model.
        var shown: [String: OllamaShow] = [:]
        var observers: [UUID: @Sendable () -> Void] = [:]
    }

    private let state: Mutex<State>

    /// - Parameter polls: whether the monitor keeps looking by itself; tests turn it off and call `look()`.
    init(endpoint: LoopbackEndpoint, rule: KindRule, pace: Pace = .usual, polls: Bool = true) {
        self.endpoint = endpoint
        self.pace = pace
        client = LoopbackHTTPClient(endpoint: endpoint)
        state = Mutex(State(rule: rule, polls: polls))
        if polls { startPolling() }
    }

    deinit { state.withLock { $0.poller?.cancel() } }

    /// What the last look found (until the first look ends: nothing running).
    var snapshot: ServerSnapshot { state.withLock { $0.snapshot } }
    /// A look has ended.
    var hasLooked: Bool { state.withLock { $0.looked } }
    /// The kind of server at the address, once known (D22). It never changes after that.
    var kind: ServerKind? { state.withLock { $0.rule.kind } }
    var rule: KindRule { state.withLock { $0.rule } }

    /// Called (on any thread) after every change of `snapshot`. Returns nothing; remove it with the same id.
    func addObserver(_ id: UUID, _ handler: @escaping @Sendable () -> Void) {
        state.withLock { $0.observers[id] = handler }
    }

    func removeObserver(_ id: UUID) {
        _ = state.withLock { $0.observers.removeValue(forKey: id) }
    }

    /// Stops looking by itself (the address was removed).
    func stop() {
        state.withLock { state in
            state.polls = false
            state.poller?.cancel()
            state.poller = nil
        }
    }

    /// Looks again now: restarts the poll, or, when the monitor does not poll, runs one look.
    func lookNow() {
        if !startPolling() { Task { [weak self] in await self?.look() } }
    }

    /// Looks at the server now and returns what it found; the observers are told when it changed.
    @discardableResult
    func look() async -> ServerSnapshot {
        let (number, rule, ollamaContext, shown) = state.withLock { state in
            state.looks += 1
            return (state.looks, state.rule, state.ollamaContext, state.shown)
        }
        let look = await ServerProbe.look(client: client, rule: rule, ollamaContext: ollamaContext, shown: shown)
        // A cancelled look found nothing out.
        guard look.snapshot.failure != .cancelled else { return snapshot }
        let (found, observers): (ServerSnapshot, [@Sendable () -> Void]) = state.withLock { state in
            state.shown.merge(look.shown) { _, new in new }
            // A later look is running or done: it decides, not this one.
            guard number == state.looks else { return (state.snapshot, []) }
            var found = look.snapshot
            // Remembered from the first look that told it (D22), even when that look could not read the models.
            if state.rule.kind == nil, let kind = found.kind, found.state == .running || found.state == .unverified {
                state.rule = .known(kind)
                Self.log.notice("local server: kind \(kind.rawValue, privacy: .public)")
            }
            if found.kind == nil { found.kind = state.rule.kind }
            if found.state == .running || found.state == .unverified { state.answered = true }
            let first = !state.looked
            state.looked = true
            guard first || found != state.snapshot else { return (found, []) }
            if found.state != state.snapshot.state || found.models.count != state.snapshot.models.count {
                Self.log.notice("""
                    local server: \(Self.logName(found.state), privacy: .public) \
                    \(found.models.count, privacy: .public) models, \(found.offered.count, privacy: .public) offered \
                    \(Self.logName(found.failure), privacy: .public)
                    """)
            }
            state.snapshot = found
            return (found, Array(state.observers.values))
        }
        for observer in observers { observer() }
        return found
    }

    /// How long to wait after a look before the next one (D20).
    static func interval(after snapshot: ServerSnapshot, answered: Bool, pace: Pace) -> Duration {
        switch snapshot.state {
        case .running: snapshot.models.isEmpty && snapshot.offered.isEmpty ? pace.missing : pace.ready
        case .unverified: pace.missing
        case .notRunning: answered ? pace.missing : pace.idle
        case .notOpenAI, .strayed: pace.notOpenAI
        }
    }

    /// (Re)starts the poll, and returns true, while the monitor polls. Whether it polls is read in the same locked step
    /// that keeps the new poller, so a `stop()` from another thread (the address removed while a failed call asks for a
    /// look) is never followed by a poll that outlives it.
    @discardableResult
    private func startPolling() -> Bool {
        let pace = pace
        return state.withLock { state in
            guard state.polls else { return false }
            state.poller?.cancel()
            state.poller = Task { [weak self] in
                while !Task.isCancelled {
                    guard let found = await self?.look(), let answered = self?.state.withLock({ $0.answered }) else {
                        return
                    }
                    try? await Task.sleep(for: Self.interval(after: found, answered: answered, pace: pace))
                }
            }
            return true
        }
    }

    // MARK: Ollama's context, per model

    /// The context Ollama gave a model after one of Transcribe's own answers; nil until one did.
    func ollamaContext(of model: String) -> Int? { state.withLock { $0.ollamaContext[model] } }

    /// After an answer from Ollama: the context the model is loaded with now is the one that answer got. It is kept
    /// for this model's later jobs, and returned so that an answer made with less than its job was budgeted for is
    /// not kept. Nil when this is not Ollama or Ollama said nothing useful.
    func confirmContext(model: String) async -> Int? {
        guard kind == .ollama,
              let answer = try? await client.get("/api/ps", timeout: 1), answer.status == 200,
              let loaded = ServerProbe.ollamaContext(in: answer.body, model: model) else { return nil }
        let context = LocalModelProfile(model: model, serverContext: loaded).serverContext
        let observers: [@Sendable () -> Void] = state.withLock { state in
            guard state.ollamaContext[model] != context else { return [] }
            state.ollamaContext[model] = context
            guard let i = state.snapshot.models.firstIndex(where: { $0.name == model }) else { return [] }
            state.snapshot.models[i].context = context
            Self.log.notice("local model: context \(context, privacy: .public)")
            return Array(state.observers.values)
        }
        for observer in observers { observer() }
        return context
    }

    // MARK: Log

    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "summary")

    static func logName(_ state: ServerSnapshot.State) -> String {
        switch state {
        case .notRunning: "notRunning"
        case .running: "running"
        case .unverified: "unverified"
        case .strayed: "strayed"
        case .notOpenAI: "notOpenAI"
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
}
