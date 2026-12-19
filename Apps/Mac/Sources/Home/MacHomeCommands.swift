import SwiftUI
import TranscribeCore
import TranscribeKit

/// The Mac home's Help item (glass build of 2026-12-19; `mac-menus.md`), beside `MacCommands`:
/// - Help: Get Started, which brings the main window forward with the first-launch pane in its detail area
///   (`MacHomeState.getStartedRequested`; the home clears the selection, and choosing a recording ends it).
///
/// The items this file held until the glass build moved to `MacCommands`, which draws the File and View menus in the
/// boards' order: File → New Space…, and View → Recordings ⌘1, People ⌘2, Manage Spaces… and Manage Tags….
/// Wired in `TranscribeMacApp`'s `.commands` (`MacHomeCommands(env: env)`).
struct MacHomeCommands: Commands {
    let env: AppEnvironment
    @Environment(\.openWindow) private var openWindow

    static let getStarted = "Get Started"

    private var home: MacHomeState { MacHomeState.shared }

    var body: some Commands {
        CommandGroup(before: .help) {
            Button(Self.getStarted) {
                openWindow(id: "main")
                home.getStartedRequested = true
            }
        }
    }
}
