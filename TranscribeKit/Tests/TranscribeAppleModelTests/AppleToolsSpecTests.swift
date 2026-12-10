import Foundation
import FoundationModels
import Testing
import TranscribeCore
@testable import TranscribeAppleModel

/// Apple's two chat tools are built from `ChatToolSpec` (blueprint §6) with the words they had before it, so the
/// model is offered the same tools as before.
@Suite("Apple tools from the shared spec")
struct AppleToolsSpecTests {
    final class NoToolbox: ChatToolbox {
        func searchTranscript(query: String) async -> String { "" }
        func readTranscript(from: String, to: String) async -> String { "" }
    }

    @Test func theToolsKeepTheirNamesAndWords() throws {
        let search = SearchTranscriptTool(toolbox: NoToolbox())
        #expect(search.name == "searchTranscript")
        #expect(search.description
                == "Finds passages of the transcript that use the given words, with their times and speakers.")
        let read = ReadTranscriptTool(toolbox: NoToolbox())
        #expect(read.name == "readTranscript")
        #expect(read.description == "Reads what was said between two times of the recording.")
        #expect(AppleTools.make(NoToolbox()).map(\.name) == ChatToolSpec.tools.map(\.name))
    }

    @Test func theArgumentsKeepTheirNamesAndGuides() throws {
        let expected: [(GenerationSchema, [(String, String)])] = [
            (SearchTranscriptTool.Arguments.generationSchema,
             [("query", "A few words to look for, such as a name, a place or a topic.")]),
            (ReadTranscriptTool.Arguments.generationSchema,
             [("from", "Where to start, written m:ss, for example 12:05."),
              ("to", "Where to stop, written m:ss, for example 14:30.")]),
        ]
        for (schema, parameters) in expected {
            let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(schema))
                as? [String: Any])
            let properties = try #require(json["properties"] as? [String: [String: Any]])
            #expect(Set(properties.keys) == Set(parameters.map(\.0)))
            for (name, description) in parameters {
                #expect(properties[name]?["description"] as? String == description, "\(name)")
            }
        }
    }
}
