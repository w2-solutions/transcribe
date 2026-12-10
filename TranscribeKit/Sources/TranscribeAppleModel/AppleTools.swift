import Foundation
import FoundationModels
import TranscribeCore

/// The two tools a chat over a long transcript gives Apple's model (`summaries-ui.md` "Whole transcript or
/// retrieval"), over TranscribeCore's `ChatToolbox`. Their names and descriptions are `ChatToolSpec`'s, which a model
/// server on this Mac gets too; each argument's property name is its `ChatToolSpec.Parameter` name. Each output is
/// already cut to what remains of the turn's retrieval budget by the toolbox; the tools only pass arguments through.
/// Two tools, short descriptions: a 3B model does best with few.
enum AppleTools {
    static func make(_ toolbox: any ChatToolbox) -> [any Tool] {
        [SearchTranscriptTool(toolbox: toolbox), ReadTranscriptTool(toolbox: toolbox)]
    }
}

struct SearchTranscriptTool: Tool {
    let toolbox: any ChatToolbox
    let name = ChatToolSpec.Search.name
    let description = ChatToolSpec.Search.description

    @Generable
    struct Arguments {
        @Guide(description: ChatToolSpec.Search.query.description)
        var query: String
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        await toolbox.searchTranscript(query: arguments.query)
    }
}

struct ReadTranscriptTool: Tool {
    let toolbox: any ChatToolbox
    let name = ChatToolSpec.Read.name
    let description = ChatToolSpec.Read.description

    @Generable
    struct Arguments {
        @Guide(description: ChatToolSpec.Read.from.description)
        var from: String
        @Guide(description: ChatToolSpec.Read.to.description)
        var to: String
    }

    @concurrent func call(arguments: Arguments) async throws -> String {
        await toolbox.readTranscript(from: arguments.from, to: arguments.to)
    }
}
