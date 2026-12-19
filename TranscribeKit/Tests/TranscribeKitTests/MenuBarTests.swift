import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The menu bar item's new lines (board M-MenuBar): their titles and the keys shown beside them.
@Suite("MenuBar")
struct MenuBarTests {
    @Test func theDefaultKeys() {
        let hints = MenuBarState.keyHints(bindings: .defaults)
        #expect(hints.record == "fn Z")
        #expect(hints.dictateHold == "fn X")
        #expect(hints.dictateToggle == "fn ⇧ X")
    }

    @Test func aShortcutThatIsOffShowsNoKey() {
        let hints = MenuBarState.keyHints(bindings: ShortcutBindings(toggleRecording: nil, dictateHold: nil,
                                                                     dictateToggle: nil))
        #expect(hints.record == nil && hints.dictateHold == nil && hints.dictateToggle == nil)
        var some = ShortcutBindings.defaults
        some.dictateHold = nil
        some.toggleRecording = KeyCombo(keyCode: KeyCodes.a, modifiers: [.control, .option], keyLabel: "A")
        let changed = MenuBarState.keyHints(bindings: some)
        #expect(changed.record == "⌃⌥ A" && changed.dictateHold == nil && changed.dictateToggle == "fn ⇧ X")
    }

    @Test func theNewLines() {
        #expect(MenuBarCopy.dictate == "Dictate")
        #expect(MenuBarCopy.dictateHandsFree == "Dictate Hands-Free")
        #expect(MenuBarCopy.alwaysOnMenu == "Always-On")
        #expect(MenuBarCopy.askToRecordCalls == "Ask to Record Calls")
        #expect(MenuBarCopy.recordFrom == "Record From" && MenuBarCopy.recordFrom == RecordingSourceCopy.recordFromTitle)
        #expect(MenuBarCopy.holdHint("fn X") == "hold fn X")
        // The old lines stay.
        #expect(MenuBarCopy.newRecording == "New Recording" && MenuBarCopy.stopRecording == "Stop Recording")
    }
}
