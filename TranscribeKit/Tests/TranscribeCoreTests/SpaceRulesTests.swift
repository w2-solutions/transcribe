import Foundation
import Testing
@testable import TranscribeCore

/// `SpaceRules` and `TagKind` (schema V11, `schema-v11.md`): the stored JSON reads tolerantly and writes one canonical
/// form, so a newer or older build's rules never fail to read and equal rules hash the same on every device.
@Suite("SpaceRules and TagKind")
struct SpaceRulesTests {
    private func data(_ json: String) -> Data { Data(json.utf8) }

    @Test func nilEmptyAndUnreadableBytesReadAsTheDefaults() {
        #expect(SpaceRules.decode(nil) == SpaceRules())
        #expect(SpaceRules.decode(Data()) == SpaceRules())
        #expect(SpaceRules.decode(data("not json")) == SpaceRules())
        #expect(SpaceRules.decode(data("[1, 2]")) == SpaceRules())
        #expect(SpaceRules.decode(data("null")) == SpaceRules())
    }

    @Test func anEmptyObjectReadsAsTheDefaults() {
        let rules = SpaceRules.decode(data("{}"))
        #expect(rules.filingDeviceIDs.isEmpty)
        #expect(rules.claudeCanRead)
        #expect(rules == SpaceRules())
    }

    @Test func unknownKeysAreIgnored() {
        let rules = SpaceRules.decode(data(#"{"claudeCanRead": false, "futureRule": {"x": 1}, "colour": "red"}"#))
        #expect(rules == SpaceRules(filingDeviceIDs: [], claudeCanRead: false))
        // Written again, only the keys this build knows are kept.
        let text = String(decoding: rules.encoded(), as: UTF8.self)
        #expect(!text.contains("futureRule"))
        #expect(!text.contains("colour"))
    }

    @Test func aKeyOfTheWrongTypeReadsAsItsDefaultAndKeepsTheOthers() {
        let rules = SpaceRules.decode(data(#"{"filingDeviceIDs": "device-a", "claudeCanRead": false}"#))
        #expect(rules == SpaceRules(filingDeviceIDs: [], claudeCanRead: false))
        let other = SpaceRules.decode(data(#"{"filingDeviceIDs": ["device-a"], "claudeCanRead": "no"}"#))
        #expect(other == SpaceRules(filingDeviceIDs: ["device-a"], claudeCanRead: true))
    }

    @Test func aMissingKeyReadsAsItsDefault() {
        #expect(SpaceRules.decode(data(#"{"filingDeviceIDs": ["b", "a"]}"#)) == SpaceRules(filingDeviceIDs: ["b", "a"]))
        #expect(SpaceRules.decode(data(#"{"claudeCanRead": false}"#)) == SpaceRules(claudeCanRead: false))
    }

    @Test func theStoredFormIsCanonical() {
        let a = SpaceRules(filingDeviceIDs: ["d2", "d1", "d2"], claudeCanRead: false)
        let b = SpaceRules(filingDeviceIDs: ["d1", "d2"], claudeCanRead: false)
        #expect(a.encoded() == b.encoded())
        #expect(String(decoding: b.encoded(), as: UTF8.self) == #"{"claudeCanRead":false,"filingDeviceIDs":["d1","d2"]}"#)
        #expect(SpaceRules.decode(a.encoded()) == b)
        // The defaults are written whole too, never as empty bytes.
        #expect(String(decoding: SpaceRules().encoded(), as: UTF8.self) == #"{"claudeCanRead":true,"filingDeviceIDs":[]}"#)
        #expect(SpaceRules.decode(SpaceRules().encoded()) == SpaceRules())
    }

    @Test func theDeviceRuleNamesItsDevices() {
        let rules = SpaceRules(filingDeviceIDs: ["mac-1"])
        #expect(rules.files(deviceID: "mac-1"))
        #expect(!rules.files(deviceID: "iphone-1"))
        #expect(!SpaceRules().files(deviceID: "mac-1"))
    }

    @Test func tagKindsHaveStableRawValues() {
        #expect(TagKind.tag.rawValue == "tag")
        #expect(TagKind.space.rawValue == "space")
        #expect(TagKind(rawValue: "space") == .space)
        #expect(TagKind(rawValue: "album") == nil)
        #expect(TagKind.allCases == [.tag, .space])
    }
}
