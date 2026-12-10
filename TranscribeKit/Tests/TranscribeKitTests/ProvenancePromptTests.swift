import CryptoKit
import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// `by.prompt` (`model-providers.md` D25, blueprint §7 "Provenance"): which summary instructions a summary was made
/// with, as "p1:" and 16 hex digits, nil for the default. Older summaries decode with nil, `v` stays 1, and the inputs
/// hash does not change with it.
@Suite struct ProvenancePromptTests {
    static let custom = "Lead with the decisions."

    static func by(prompt: String?) -> RecordingSummary.Provenance {
        RecordingSummary.Provenance(device: UUID(uuidString: "D8000000-0000-4000-8000-000000000001")!,
                                    channel: CaptureChannel.mac, provider: "localServer", model: "qwen3:14b",
                                    inputs: "h1:0dfea9ccc68090719dc9b1a071ff0881", promptVersion: 3, prompt: prompt,
                                    madeAt: Date(timeIntervalSince1970: 1_796_000_000.123), how: .auto)
    }

    static func summary(prompt: String?) -> RecordingSummary {
        .ready(title: "Launch plan", overview: "The team agreed to ship on Friday.", method: .plainText,
               by: by(prompt: prompt))
    }

    @Test func olderJSONDecodesWithNoPrompt() throws {
        // A summary as promptVersion 2 builds wrote it: no `prompt` key.
        let old = Data(#"{"actionItems":[],"by":{"channel":"mac","device":"D8000000-0000-4000-8000-000000000001","how":"auto","inputs":"h1:0dfea9ccc68090719dc9b1a071ff0881","inputsVersion":1,"madeAt":1796000000123,"model":"apple.core3","promptVersion":2,"provider":"apple"},"decisions":[],"keyPoints":[],"method":"structured","overview":"Ship on Friday.","status":"ready","title":"Launch plan","v":1}"#.utf8)
        guard case .ready(let s) = RecordingSummary.read(old) else {
            Issue.record("did not read: \(RecordingSummary.read(old))")
            return
        }
        #expect(s.by.prompt == nil && s.by.promptVersion == 2 && s.v == 1)
        // Written again, it is byte for byte what it was (nil is left out).
        #expect(try s.encode() == old)
    }

    @Test func theHashForm() throws {
        let id = try #require(SummaryPrompts.promptID(Self.custom))
        #expect(id.wholeMatch(of: /p1:[0-9a-f]{16}/) != nil, "\(id)")
        let digest = SHA256.hash(data: Data(Self.custom.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(id == "p1:" + digest.prefix(16))
        // The same text gives the same id on every device; another text another id.
        #expect(SummaryPrompts.promptID(Self.custom) == id)
        #expect(SummaryPrompts.promptID(Self.custom + " Then the actions.") != id)
        // The id is of the text as it is used: cleaned first.
        #expect(SummaryPrompts.promptID("  \(Self.custom)\r\n") == id)
        // The default (none, empty, or the default text) has no id.
        #expect(SummaryPrompts.promptID(nil) == nil)
        #expect(SummaryPrompts.promptID(" ") == nil)
        #expect(SummaryPrompts.promptID(SummaryPrompts.defaultGuidance) == nil)
    }

    @Test func theIdIsStoredAndNeverTheText() throws {
        let id = try #require(SummaryPrompts.promptID(Self.custom))
        let s = Self.summary(prompt: id)
        let json = String(decoding: try s.encode(), as: UTF8.self)
        #expect(json.contains(#""prompt":"\#(id)""#) && json.contains(#""promptVersion":3"#))
        #expect(!json.contains(Self.custom))
        #expect(json.hasSuffix(#""v":1}"#))
        #expect(RecordingSummary.read(try s.encode()) == .ready(s))
        // The default leaves the key out.
        #expect(!String(decoding: try Self.summary(prompt: nil).encode(), as: UTF8.self).contains(#""prompt""#))
    }

    /// The instructions are not part of the inputs, so a summary made with other instructions is never stale.
    @Test func anEditNeverMakesASummaryStale() {
        let hash = "h1:0dfea9ccc68090719dc9b1a071ff0881"
        for prompt in [nil, SummaryPrompts.promptID(Self.custom)] {
            let s = Self.summary(prompt: prompt)
            #expect(!SummaryPlanner.isStale(s, currentHash: hash, changeSeen: true))
        }
    }
}
