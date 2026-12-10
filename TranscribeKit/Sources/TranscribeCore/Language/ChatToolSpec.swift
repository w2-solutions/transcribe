import Foundation

/// The two tools a chat over a long transcript offers a model (`summaries-ui.md` "Whole transcript or retrieval"),
/// in one place for every provider: Apple's model builds its `@Guide` strings from here, and a model server on this
/// Mac gets them as JSON Schema (`model-providers.md`, blueprint §6). Two tools, short descriptions: a small model
/// does best with few. The tools are carried out by a `ChatToolbox`.
public enum ChatToolSpec {
    /// One argument of a tool. Every argument is a string, and every one is required.
    public struct Parameter: Sendable, Equatable {
        public let name: String
        public let description: String
    }

    public struct Tool: Sendable, Equatable {
        public let name: String
        public let description: String
        public let parameters: [Parameter]
    }

    public enum Search {
        public static let name = "searchTranscript"
        public static let description =
            "Finds passages of the transcript that use the given words, with their times and speakers."
        public static let query = Parameter(name: "query",
                                            description: "A few words to look for, such as a name, a place or a topic.")
    }

    public enum Read {
        public static let name = "readTranscript"
        public static let description = "Reads what was said between two times of the recording."
        public static let from = Parameter(name: "from", description: "Where to start, written m:ss, for example 12:05.")
        public static let to = Parameter(name: "to", description: "Where to stop, written m:ss, for example 14:30.")
    }

    /// Both tools, search first.
    public static let tools: [Tool] = [
        Tool(name: Search.name, description: Search.description, parameters: [Search.query]),
        Tool(name: Read.name, description: Read.description, parameters: [Read.from, Read.to]),
    ]

    // MARK: Results a model gets back when its call cannot be carried out

    // A model that calls a tool badly is told how to call it, as `readTranscript` answers times it cannot read
    // ("Write times as m:ss…"). None of these repeats what the model wrote.

    /// The arguments were not a JSON object.
    public static let badArguments = "The arguments were not valid JSON. Call the tool again with JSON arguments, "
        + #"for example {"query": "budget"} or {"from": "1:05", "to": "2:30"}."#
    /// `searchTranscript` without words to look for.
    public static let missingQuery = "Give query: a few words to look for, such as a name, a place or a topic."
    /// A tool that does not exist.
    public static let unknownTool = "There is no tool by that name. Use \(Search.name) or \(Read.name)."

    /// What a chat answer reads when the model still asked for a tool after the last round it was allowed, and wrote
    /// nothing else (D24).
    public static let noAnswer = "Couldn't answer that from the transcript."
}
