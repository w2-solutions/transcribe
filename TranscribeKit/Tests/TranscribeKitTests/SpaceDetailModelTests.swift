import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// A space's page (`spaces.md` "A space's page"; tranche 2.9): the rows' values, the device picker, the toggles and
/// the delete confirmation.
@Suite("Space detail model")
struct SpaceDetailModelTests {
    static let now = Date(timeIntervalSince1970: 1_797_400_000)   // mid-December 2026
    static let sydney = TimeZone(identifier: "Australia/Sydney")!
    static let au = Locale(identifier: "en_AU")

    @Test func thePeopleRowNamesUpToThreeSorted() {
        #expect(SpaceDetailModel.peopleValue([]) == "No one yet")
        #expect(SpaceDetailModel.peopleValue(["Karan"]) == "Karan")
        #expect(SpaceDetailModel.peopleValue(["Priya", "Karan"]) == "Karan and Priya")
        #expect(SpaceDetailModel.peopleValue(["Priya", "Mei", "Karan"]) == "Karan, Mei and Priya")
        #expect(SpaceDetailModel.peopleValue(["Priya", "Mei", "Karan", "Sam"]) == "Karan, Mei, Priya and 1 other")
        #expect(SpaceDetailModel.peopleValue(["Priya", "Mei", "Karan", "Sam", "Dana"]) == "Dana, Karan, Mei and 2 others")
    }

    /// The picker toggles one voice and keeps every other one, "You" included.
    @Test func togglingAPersonKeepsTheOthers() {
        let me = UUID(), karan = UUID(), priya = UUID()
        #expect(SpaceDetailModel.toggled(priya, in: [me, karan]) == [me, karan, priya])
        #expect(SpaceDetailModel.toggled(karan, in: [me, karan]) == [me])
    }

    @Test func thisDeviceComesFirstThenOthersByWhenTheyJoined() {
        let me = UUID(), mbp = UUID(), oldMac = UUID(), ipad = UUID()
        let rows = [
            SpaceDetailModel.DeviceRow(id: oldMac, platform: .mac, createdAt: Self.now.addingTimeInterval(-90 * 86_400),
                                       activeAt: Self.now.addingTimeInterval(-70 * 86_400)),
            SpaceDetailModel.DeviceRow(id: mbp, platform: .mac, createdAt: Self.now.addingTimeInterval(-10 * 86_400),
                                       activeAt: Self.now.addingTimeInterval(-120), reportName: "MacBook Pro"),
            SpaceDetailModel.DeviceRow(id: me, platform: .iPhone, createdAt: Self.now.addingTimeInterval(-5 * 86_400),
                                       activeAt: Self.now),
            SpaceDetailModel.DeviceRow(id: ipad, platform: .iPad, createdAt: Self.now.addingTimeInterval(-1 * 86_400),
                                       activeAt: Self.now.addingTimeInterval(-3600)),
        ]
        let rules = SpaceRules(filingDeviceIDs: [mbp.uuidString])
        let options = SpaceDetailModel.deviceOptions(rows: rows, selfID: me, selfPlatform: .iPhone, rules: rules,
                                                     now: Self.now, locale: Self.au, timeZone: Self.sydney)
        #expect(options.map(\.title) == ["This iPhone", "Your Mac", "MacBook Pro", "Your iPad"])
        #expect(options.map(\.isThisDevice) == [true, false, false, false])
        #expect(options.map(\.isOn) == [false, false, true, false])
        #expect(options[1].detail?.hasPrefix("Last seen ") == true)
        #expect(options[2].detail == nil)
        #expect(options[0].id == me.uuidString)
        #expect(SpaceDetailModel.devicesValue(options, rules: rules) == "MacBook Pro")
    }

    /// Before this device has a row of its own it is still listed; with no id it is not.
    @Test func thisDeviceIsListedWithoutItsRow() {
        let me = UUID()
        let options = SpaceDetailModel.deviceOptions(rows: [], selfID: me, selfPlatform: .mac,
                                                     rules: SpaceRules(filingDeviceIDs: [me.uuidString.lowercased()]),
                                                     now: Self.now)
        #expect(options.map(\.title) == ["This Mac"])
        #expect(options[0].isOn)
        #expect(SpaceDetailModel.deviceOptions(rows: [], selfID: nil, selfPlatform: .mac, rules: SpaceRules(),
                                               now: Self.now).isEmpty)
    }

    @Test func theDevicesRowNamesWhatIsOnAndWhatIsNotHere() {
        let me = UUID(), mac = UUID(), gone = UUID()
        let rows = [SpaceDetailModel.DeviceRow(id: mac, platform: .mac, createdAt: Self.now, activeAt: Self.now)]
        func value(_ ids: [String]) -> String {
            let rules = SpaceRules(filingDeviceIDs: ids)
            let options = SpaceDetailModel.deviceOptions(rows: rows, selfID: me, selfPlatform: .iPhone, rules: rules,
                                                         now: Self.now)
            return SpaceDetailModel.devicesValue(options, rules: rules)
        }
        #expect(value([]) == "No device")
        #expect(value([me.uuidString, mac.uuidString]) == "This iPhone and your Mac")
        #expect(value([mac.uuidString]) == "Your Mac")
        #expect(value([gone.uuidString]) == "1 other device")
        #expect(value([me.uuidString, gone.uuidString, UUID().uuidString]) == "This iPhone and 2 other devices")
    }

    @Test func togglingADeviceAddsOrRemovesItOnly() {
        let a = UUID(), b = UUID()
        let rules = SpaceRules(filingDeviceIDs: [a.uuidString.lowercased()], claudeCanRead: false)
        let off = SpaceDetailModel.toggledDevice(a.uuidString, in: rules)
        #expect(off.filingDeviceIDs.isEmpty)
        #expect(off.claudeCanRead == false)
        let on = SpaceDetailModel.toggledDevice(b.uuidString, in: rules)
        #expect(on.filingDeviceIDs == [a.uuidString.lowercased(), b.uuidString])
        #expect(SpaceDetailModel.holds(on, b))
        #expect(!SpaceDetailModel.holds(off, a))
    }

    @Test func theShareRowAndTheDeleteMessage() {
        #expect(SpaceDetailModel.shareValue([]) == "No one")
        #expect(SpaceDetailModel.shareValue(["Sam"]) == "Sam")
        #expect(SpaceDetailModel.shareValue(["Sam", "Dana"]) == "Sam and Dana")
        #expect(SpaceDetailModel.deleteMessage(recordings: 42, sharedWith: [])
                == "Its 42 recordings stay in All, without a space. People stay too.")
        #expect(SpaceDetailModel.deleteMessage(recordings: 1, sharedWith: [])
                == "Its 1 recording stays in All, without a space. People stay too.")
        #expect(SpaceDetailModel.deleteMessage(recordings: 0, sharedWith: [])
                == "It holds no recordings. People stay too.")
        #expect(SpaceDetailModel.deleteMessage(recordings: 2, sharedWith: ["Sam"])
                == "Its 2 recordings stay in All, without a space. People stay too. Sam stops seeing the recordings shared through this space.")
        #expect(SpaceDetailModel.deleteMessage(recordings: 2, sharedWith: ["Sam", "Dana"]).hasSuffix(
            " Sam and Dana stop seeing the recordings shared through this space."))
        #expect(SpacesCopy.deleteTitle("Work") == "Delete “Work”?")
    }

    @Test func wordsThatNameTheSpace() {
        #expect(SpacesCopy.whatPutsARecordingIn("Work") == "What puts a recording in Work")
        #expect(SpacesCopy.rulesFor("Work") == "Rules for Work")
        #expect(SpacesCopy.letClaudeRead("Work") == "Let AI apps read Work")
        #expect(SpacesCopy.shareAllOf("Work") == "Share all of Work with")
        #expect(SpacesCopy.dragToReorder("Footy club") == "Drag to reorder Footy club")
        #expect(SpacesCopy.manageOrderNote(.mac) == "Drag to change the order. Recordings shows your spaces in this order.")
        #expect(SpacesCopy.manageOrderNote(.iPhone).hasSuffix("swipe the row of names to reach the rest."))
    }

    @Test func aRecordingsLine() {
        let line = SpaceDetailModel.recordingLine(createdAt: Self.now, duration: 2530, locale: Self.au,
                                                  timeZone: Self.sydney)
        #expect(line.hasSuffix(" · 42 min"))
        #expect(line.contains(" · "))
    }
}
