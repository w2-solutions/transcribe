import Foundation
import Observation
import TranscribeCore
import TranscribeKit

/// What the Mac sidebar has selected (redesign §3.3).
enum SidebarItem: Hashable {
    case all
    case tag(UUID)
    case voices
    /// A sender in "Shared with Me" (`sharing-ui.md` "Lists"), by owner key: their copies in the list column
    /// (`MacSharedList`), the selected copy (`MacSelection.sharedCopy`) in the detail.
    case sharedFrom(String)

    /// The Library filter for a library item; nil for Voices and a sender.
    var libraryFilter: LibraryFilter? {
        switch self {
        case .all: .all
        case .tag(let id): .tag(id)
        case .voices, .sharedFrom: nil
        }
    }

    /// The owner key of a "Shared with Me" sender; nil for the library items and Voices.
    var sharedOwnerKey: String? {
        if case .sharedFrom(let key) = self { return key }
        return nil
    }

    var tagID: UUID? {
        if case .tag(let id) = self { return id }
        return nil
    }
}

/// The Mac main window's selection: sidebar item, then the recording or voice in the middle column.
/// The shared `Router` still drives the detail column's stack, sheets and the recording window.
@MainActor @Observable
final class MacSelection {
    var sidebar: SidebarItem = .all
    var recording: UUID?
    var voice: UUID?
    /// Bumped by Find (⌘F); the recording list then focuses its search field.
    var searchFocusRequest = 0
    /// Set by Import Audio… (⌘O); the main window shows the file importer and clears it. A flag, not a counter, so a
    /// main window that the command itself reopens still sees it when it appears.
    var importRequested = false
    /// Tags… (⌘T): the recording whose tag picker the list shows, anchored to its row. Cleared when the picker closes.
    var tagPickerRequest: UUID?
    /// Export Transcript… (⇧⌘E) with no transcript of it on screen: the recording the main window exports. Cleared
    /// when the exporter closes.
    var exportRequest: UUID?
    /// "Always-On Listening…" (record control menu, menu bar item) the first time: the main window shows the consent
    /// sheet.
    var alwaysOnConsentRequested = false
    /// The sidebar's always-on chip has its panel open (a popover). The main window's toast host stays quiet
    /// meanwhile, since the panel shows its own toast.
    var alwaysOnPanelOpen = false
    /// The recording whose in-place rename the list's Rename… started: when Return or Esc ends it, the keyboard focus
    /// goes back to the list (`listFocusRequest`), not to the transcript.
    var renameFromList: UUID?
    /// Bumped to give the recording list the keyboard focus (after a rename started from a row).
    var listFocusRequest = 0
    /// The chat inspector shows beside the transcript (toolbar Chat, View → Show Chat ⌘J, ⋯ Chat About This
    /// Recording). In memory only; it stays open across recordings, each of which gets a new chat.
    var chatOpen = false
    /// The copy selected in a sender's list (`SharedCopy.key`), shown in the detail column while the sidebar is that
    /// sender.
    var sharedCopy: String?

    /// Shows one of the user's own recordings: All Recordings when the sidebar is not a library item (Voices or a
    /// sender), then the recording. Every place that selects a recording goes through here, so a recording is never
    /// selected behind a list that does not show it.
    func showLibraryRecording(_ id: UUID) {
        if sidebar.libraryFilter == nil { sidebar = .all }
        recording = id
    }
}
