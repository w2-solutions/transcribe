import Foundation
import FoundationModels
import Synchronization
import TranscribeCore

/// A chat over one transcript on Apple's on-device model (`summaries-ui.md` "Model"): one `LanguageModelSession`
/// that keeps the exchanges, with permissive guardrails (the provider's model), `.revertTranscript` so a failed
/// answer leaves no half exchange behind, and the two tools when the transcript is not in the instructions. Earlier
/// questions and answers carried into a rebuilt session go in as transcript entries after the instructions.
///
/// Throws only `LanguageError` (`AppleErrors.map`). Holds no text beyond the session and logs nothing.
final class AppleChatSession: ChatSessioning {
    let info: LanguageModelInfo
    private let model: SystemLanguageModel
    private let session: LanguageModelSession
    private let instructions: String
    private let tools: [any Tool]
    /// I: the instructions and the tools, counted once (`tokenCount(for: Instructions)` plus `tokenCount(for:
    /// tools)`).
    private let fixedTokens = Mutex<Int?>(nil)

    init(model: SystemLanguageModel, instructions: String, toolbox: (any ChatToolbox)?, history: [ChatExchange]) {
        self.model = model
        self.instructions = instructions
        info = LanguageModelInfo(kind: .apple, modelID: AppleErrors.modelID(model.variant),
                                 contextSize: model.contextSize,
                                 supportsGuidedGeneration: model.capabilities.contains(.guidedGeneration))
        let tools = toolbox.map(AppleTools.make) ?? []
        self.tools = tools
        let session = LanguageModelSession(model: model, tools: tools,
                                           transcript: Self.transcript(instructions: instructions, tools: tools,
                                                                       history: history))
        session.transcriptErrorHandlingPolicy = .revertTranscript
        self.session = session
    }

    /// The instructions entry (with the tools' definitions), then each carried question and answer.
    static func transcript(instructions: String, tools: [any Tool], history: [ChatExchange]) -> Transcript {
        var entries: [Transcript.Entry] = [
            .instructions(Transcript.Instructions(segments: [.text(Transcript.TextSegment(content: instructions))],
                                                  toolDefinitions: tools.map { Transcript.ToolDefinition(tool: $0) })),
        ]
        for exchange in history {
            entries.append(.prompt(Transcript.Prompt(metadata: [:],
                                                     segments: [.text(Transcript.TextSegment(content: exchange.question))])))
            entries.append(.response(Transcript.Response(metadata: [:],
                                                         segments: [.text(Transcript.TextSegment(content: exchange.answer))])))
        }
        return Transcript(entries: entries)
    }

    func prewarm() { session.prewarm(promptPrefix: nil) }

    func countTokens(_ text: String) async throws -> Int {
        do { return try await model.tokenCount(for: Prompt(text)) } catch { throw AppleErrors.map(error) }
    }

    /// I, counted once, plus every entry after the instructions (carried history, questions, tool calls and their
    /// outputs, answers).
    func transcriptTokens() async throws -> Int {
        do {
            let fixed: Int
            if let known = fixedTokens.withLock({ $0 }) {
                fixed = known
            } else {
                var n = try await model.tokenCount(for: Instructions(instructions))
                if !tools.isEmpty { n += try await model.tokenCount(for: tools) }
                fixed = n
                fixedTokens.withLock { $0 = n }
            }
            let entries = session.transcript.filter { entry in
                if case .instructions = entry { return false }
                return true
            }
            guard !entries.isEmpty else { return fixed }
            return fixed + (try await model.tokenCount(for: entries))
        } catch {
            throw AppleErrors.map(error)
        }
    }

    /// The answer's snapshots, newest kept when the reader is slower than the model (each is the whole answer so
    /// far). Ending the stream (the reader stops or is cancelled) cancels the model's answer.
    func respond(to question: String, maxResponseTokens: Int?) -> AsyncThrowingStream<String, any Error> {
        let session = session
        let options = GenerationOptions(maximumResponseTokens: maxResponseTokens)
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                do {
                    try Task.checkCancellation()
                    let stream = session.streamResponse(to: Prompt(question), options: options,
                                                        contextOptions: ContextOptions())
                    for try await snapshot in stream { continuation.yield(snapshot.content) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: AppleErrors.map(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
