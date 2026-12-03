import Foundation
import FoundationModels
import TranscribeCore

/// The two tools a chat over a long transcript gives Apple's model (`summaries-ui.md` "Whole transcript or
/// retrieval"), over TranscribeCore's `ChatToolbox`. Each output is already cut to what remains of the turn's
/// retrieval budget by the toolbox; the tools only pass arguments through. Two tools, short descriptions: a 3B model
/// does best with few.
enum AppleTools {
    static func make(_ toolbox: any ChatToolbox) -> [any Tool] {
        [SearchTranscriptTool(toolbox: toolbox), ReadTranscriptTool(toolbox: toolbox)]
    }
}

struct SearchTranscriptTool: Tool {
    let toolbox: any ChatToolbox
    let name = "searchTranscript"
    let description = "Finds passages of the transcript that use the given words, with their times and speakers."

    @Generable
    struct Arguments {
        @Guide(description: "A few words to look for, such as a name, a place or a topic.")
        var query: String
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        await toolbox.searchTranscript(query: arguments.query)
    }
}

struct ReadTranscriptTool: Tool {
    let toolbox: any ChatToolbox
    let name = "readTranscript"
    let description = "Reads what was said between two times of the recording."

    @Generable
    struct Arguments {
        @Guide(description: "Where to start, written m:ss, for example 12:05.")
        var from: String
        @Guide(description: "Where to stop, written m:ss, for example 14:30.")
        var to: String
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        await toolbox.readTranscript(from: arguments.from, to: arguments.to)
    }
}
