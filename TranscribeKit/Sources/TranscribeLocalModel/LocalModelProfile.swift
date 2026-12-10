import Foundation
import TranscribeCore

/// What Transcribe assumes about one model on one local server: its name, how many tokens the server holds for a
/// request, and how requests to it are written. Made from the server monitor's last look (`ServerProbe`), then fixed for
/// the generators and chat sessions handed out from it.
struct LocalModelProfile: Sendable, Equatable {
    /// The context assumed when the server does not say: what Ollama gives a request by default, and the smallest
    /// context the summariser is designed for. A server that holds more only leaves room unused; one that holds
    /// less would cut the prompt without saying so.
    static let cautiousContext = 4_096
    /// More than this is not used even when the server offers it: a prompt this long already takes a local model
    /// minutes to read, and its answer gets worse, not better, as the prompt grows.
    static let largestContext = 32_768

    /// Tokens set aside, on top of the answer the caller asked for, for a model that thinks first although it was
    /// asked not to (`LocalModelTraits.thinksAnyway`). Such a model would otherwise spend the whole answer thinking.
    static let thinkingAllowance = 1_024

    /// The name as the server lists it (`qwen3:14b`). It is the summary's `by.model`.
    var model: String
    /// Tokens the server holds for one request: the prompt and everything the model writes.
    var serverContext: Int
    /// Whether the server says the model takes tools; nil when it does not say.
    var tools: Bool?
    /// The kind of server, when known.
    var kind: ServerKind?

    init(model: String, serverContext: Int = LocalModelProfile.cautiousContext, tools: Bool? = nil,
         kind: ServerKind? = nil) {
        self.model = model
        self.serverContext = min(max(serverContext, 1_024), Self.largestContext)
        self.tools = tools
        self.kind = kind
    }

    /// Whether a chat offers the model its tools (blueprint §6): unless the server says it takes none, or a request
    /// with tools was refused (`LocalModelTraits.refusesTools`). `mlx_lm.server` never gets them: what it does with
    /// tools depends on each model's chat template, and it does not say.
    func offersTools(refusesTools: Bool) -> Bool {
        kind != .mlx && (tools ?? true) && !refusesTools
    }

    /// The context the summariser and the chat budget against: the server's, less the thinking allowance when the
    /// model thinks anyway, and less a twentieth kept back because the token counts are estimates.
    func contextSize(thinks: Bool) -> Int {
        let usable = serverContext - (thinks ? Self.thinkingAllowance : 0)
        return max(1_024, usable - usable / 20)
    }

    func info(thinks: Bool, refusesTools: Bool = false) -> LanguageModelInfo {
        // No guided generation: the summariser's labelled plain text works on every server and model, where JSON
        // schemas differ between servers and fight with thinking output.
        LanguageModelInfo(kind: .localServer, modelID: model, contextSize: contextSize(thinks: thinks),
                          supportsGuidedGeneration: false, supportsTools: offersTools(refusesTools: refusesTools))
    }

    /// A chat request for this model. `maxResponseTokens` is the answer the caller wants; with `thinks` the server
    /// is given the thinking allowance on top, as far as the context has room for it beside the prompt (a job
    /// budgeted before the model was found to think has none to spare, and a request past the context loses the
    /// start of its prompt). `sampling` nil leaves the server's own sampling (chat).
    func request(messages: [OpenAIWire.Message], tools: [OpenAIWire.Tool]? = nil, maxResponseTokens: Int?,
                 temperature: Double?, sampling: GenerationSampling?, asksForNoThinking: Bool,
                 thinks: Bool) -> OpenAIWire.ChatRequest {
        var request = OpenAIWire.ChatRequest(model: model, messages: messages)
        request.tools = tools.flatMap { $0.isEmpty ? nil : $0 }
        request.maxTokens = maxResponseTokens.map { wanted in
            guard thinks else { return wanted }
            let prompt = messages.reduce(0) { $0 + LocalTokenEstimate.message($1) }
                + LocalTokenEstimate.tools(request.tools ?? [])
            return min(wanted + Self.thinkingAllowance, max(wanted, serverContext - prompt))
        }
        switch sampling {
        case .greedy:
            request.temperature = 0
        case .random(let threshold, let seed):
            request.temperature = temperature
            request.topP = threshold
            request.seed = OpenAIWire.seed(seed)
        case nil:
            request.temperature = temperature
        }
        // Asks a reasoning model to answer straight away, in the two forms the servers read. On Ollama
        // `reasoning_effort` is the only switch its OpenAI-compatible API honours for Qwen3 (measured on 0.14.2:
        // `think: false` and `/no_think` are both ignored there); `mlx_lm.server` reads only the template's own.
        if asksForNoThinking {
            request.reasoningEffort = "none"
            request.chatTemplateArguments = .init()
        }
        return request
    }
}
