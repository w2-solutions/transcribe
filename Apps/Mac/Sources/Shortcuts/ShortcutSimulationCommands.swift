#if DEBUG
import SwiftUI
import TranscribeKit

/// DEBUG only, and only in a simulated run (`TRANSCRIBE_SHORTCUTS=sim`, fake engine or UI tests): a Shortcut
/// Simulation menu that feeds the same backend events a real key press would, through `ShortcutCenter` (so the launch
/// gate and the dispatch rules apply). XCUITest cannot press fn or grant Accessibility; this is how the UI tests drive
/// the shortcuts.
struct ShortcutSimulationCommands: Commands {
    let center: ShortcutCenter

    var body: some Commands {
        CommandMenu("Shortcut Simulation") {
            Button("Start or Stop Recording") {
                center.simulate(.pressed(.toggleRecording))
                center.simulate(.released(.toggleRecording))
            }
            Divider()
            Button("Dictate: Press") { center.simulate(.pressed(.dictateHold)) }
            Button("Dictate: Release") { center.simulate(.released(.dictateHold)) }
            Button("Dictate Hands-free") {
                center.simulate(.pressed(.dictateToggle))
                center.simulate(.released(.dictateToggle))
            }
            Divider()
            Button("Cancel Dictation (Esc)") { center.simulate(.escape) }
            // A quick double press: it cancels however long the dictation has run (after 10 s one Esc only asks for a
            // second within 2 s, and a UI test's menu clicks can outlast both).
            Button("Cancel Dictation (Esc Twice)") {
                center.simulate(.escape)
                center.simulate(.escape)
            }
        }
    }
}
#endif
