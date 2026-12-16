import SwiftUI
import TranscribeCore
import TranscribeKit

/// The Mac home's menu items (redesign of 2026-12-16; `home-timeline.md` "Mac home as built"), beside `MacCommands`
/// and only while the new home shows (`AppEnvironment.usesNewHome`):
/// - File: New Space… (after the File menu's own items).
/// - View: Recordings ⌘1, People ⌘2, Group by ▸ Day / Week / Month / Year (⌃⌘1 to ⌃⌘4), Manage Spaces…, Manage Tags….
///
/// Wired by the lead in `TranscribeMacApp`'s `.commands` (`MacHomeCommands(env: env)`). Each item brings the main window
/// forward, since the sheets it asks for are the home's.
struct MacHomeCommands: Commands {
    let env: AppEnvironment
    @Environment(\.openWindow) private var openWindow

    private var home: MacHomeState { MacHomeState.shared }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            if env.usesNewHome {
                Divider()
                Button("New Space…") { ask { home.newSpaceRequested = true } }
            }
        }
        CommandGroup(before: .toolbar) {
            if env.usesNewHome {
                Button(MacHomePane.recordings.title) { ask { home.show(.recordings) } }
                    .keyboardShortcut("1")
                Button(MacHomePane.people.title) { ask { home.show(.people) } }
                    .keyboardShortcut("2")
                Menu("Group by") {
                    ForEach(Array(TimelineGrouping.allCases.enumerated()), id: \.element) { i, grouping in
                        Toggle(grouping.title, isOn: Binding(get: { env.settings.timelineGrouping == grouping },
                                                             set: { if $0 { env.settings.timelineGrouping = grouping } }))
                            .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [.command, .control])
                    }
                }
                Button("Manage Spaces…") { ask { home.manageSpacesRequested = true } }
                Button(SearchTabCopy.manageTagsMenu) { ask { home.manageTagsRequested = true } }
                Divider()
            }
        }
    }

    /// Brings the main window forward (it may be closed or behind Settings), then asks it.
    private func ask(_ request: () -> Void) {
        openWindow(id: "main")
        request()
    }
}
