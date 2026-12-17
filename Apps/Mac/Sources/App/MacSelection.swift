import Foundation
import Observation
import TranscribeCore
import TranscribeKit

/// Whose recording the Mac home shows (the three-column window's sidebar until the swap of 2026-12-16 removed it, with
/// its tags and Voices items): one of the user's own, or a copy from a sender who shares with the user.
enum SidebarItem: Hashable {
    case all
    /// A sender who shares with the user (`sharing-ui.md`), by owner key: the selected copy
    /// (`MacSelection.sharedCopy`) shows in the home's right pane.
    case sharedFrom(String)

    /// The Library filter for the user's own recordings; nil for a sender.
    var libraryFilter: LibraryFilter? {
        switch self {
        case .all: .all
        case .sharedFrom: nil
        }
    }

    /// The owner key of a sender; nil for the user's own recordings.
    var sharedOwnerKey: String? {
        if case .sharedFrom(let key) = self { return key }
        return nil
    }
}

/// The Mac main window's selection: whose recording (`sidebar`), the recording or shared copy in the home's right pane,
/// and the voice People shows (`voice`). The shared `Router` still drives sheets and the recording window.
@MainActor @Observable
final class MacSelection {
    var sidebar: SidebarItem = .all
    var recording: UUID?
    var voice: UUID?
    /// Bumped by Find (⌘F); the home's header then focuses its search field.
    var searchFocusRequest = 0
    /// Set by Import Audio… (⌘O); the main window shows the file importer and clears it. A flag, not a counter, so a
    /// main window that the command itself reopens still sees it when it appears.
    var importRequested = false
    /// Tags… (⌘T): the recording whose tag picker the timeline shows, anchored to its row. Cleared when the picker
    /// closes.
    var tagPickerRequest: UUID?
    /// Export Transcript… (⇧⌘E) with no transcript of it on screen: the recording the main window exports. Cleared
    /// when the exporter closes.
    var exportRequest: UUID?
    /// "Always-On Listening…" (record control menu, menu bar item) the first time: the main window shows the consent
    /// sheet.
    var alwaysOnConsentRequested = false
    /// The Now card's always-on panel is open (a popover). The main window's toast host stays quiet meanwhile, since
    /// the panel shows its own toast.
    var alwaysOnPanelOpen = false
    /// The recording whose in-place rename the list's Rename… started: when Return or Esc ends it, the keyboard focus
    /// goes back to the list (`listFocusRequest`), not to the transcript.
    var renameFromList: UUID?
    /// Bumped to give the recording list the keyboard focus (after a rename started from a row).
    var listFocusRequest = 0
    /// The chat inspector shows beside the transcript (toolbar Chat, View → Show Chat ⌘J, ⋯ Chat About This
    /// Recording). In memory only; it stays open across recordings, each of which gets a new chat.
    var chatOpen = false
    /// The shared copy selected in the timeline (`SharedCopy.key`), shown in the right pane while `sidebar` is its
    /// sender.
    var sharedCopy: String?

    /// Shows one of the user's own recordings: back from a sender to the user's own, then the recording. Every place
    /// that selects a recording goes through here.
    func showLibraryRecording(_ id: UUID) {
        if sidebar.libraryFilter == nil { sidebar = .all }
        recording = id
    }
}
