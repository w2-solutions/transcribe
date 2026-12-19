import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The Mac Record button's menu (board M-RecordMenu): a verb per source, the current one ticked.
@Suite("RecordMenuModel")
struct RecordMenuModelTests {
    @Test func theThreeVerbsWithTheCurrentOneTicked() {
        let menu = RecordMenuModel.make(current: .both, macAudioAvailable: true, busy: false)
        #expect(menu.verbs.map(\.title) == ["Record Mic and Mac Audio", "Record Microphone Only", "Record Mac Audio Only"])
        #expect(menu.verbs.map(\.source) == [.both, .microphone, .macAudio])
        #expect(menu.verbs.map(\.isCurrent) == [true, false, false])
        #expect(menu.verbs.map(\.id) == ["both", "microphone", "macAudio"])
        #expect(menu.isEnabled)
        for source in CaptureSources.allCases {
            let current = RecordMenuModel.make(current: source, macAudioAvailable: true, busy: false).verbs
            #expect(current.filter(\.isCurrent).map(\.source) == [source], "\(source)")
        }
        #expect(Set(RecordMenuModel.order) == Set(CaptureSources.allCases))
    }

    @Test func noVerbsWithoutMacAudio() {
        let menu = RecordMenuModel.make(current: .both, macAudioAvailable: false, busy: false)
        #expect(menu.verbs.isEmpty && menu.isEnabled)
    }

    @Test func disabledWhileRecordingOrStarting() {
        let menu = RecordMenuModel.make(current: .microphone, macAudioAvailable: true, busy: true)
        #expect(!menu.isEnabled)
        #expect(menu.verbs.count == 3, "the verbs still show, disabled")
    }

    @Test func words() {
        #expect(RecordMenuModel.heading == "Record From")
        #expect(RecordMenuModel.heading == RecordingSourceCopy.recordFromTitle)
        #expect(RecordMenuModel.buttonTitle == "Record")
        #expect(RecordMenuModel.stopTitle(elapsed: "12:04") == "Stop · 12:04")
        #expect(RecordMenuModel.footnote
                == "Choosing one starts a recording and makes it the source for the shortcut, the menu bar and call prompts.")
    }
}
