import Foundation
import Observation
import TranscribeCore
import TranscribeKit

/// What the Mac sidebar has selected (redesign §3.3).
enum SidebarItem: Hashable {
    case all, favourites
    case tag(UUID)
    case voices

    /// The Library filter for a library item; nil for Voices.
    var libraryFilter: LibraryFilter? {
        switch self {
        case .all: .all
        case .favourites: .favourites
        case .tag(let id): .tag(id)
        case .voices: nil
        }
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
    /// Export Transcript… (⇧⌘E): the recording the main window exports. Cleared when the exporter closes.
    var exportRequest: UUID?
    /// The toast a menu command asks the main window to show ("Copied with speakers and times"); `commandToastCount`
    /// changes with every request, so the same text shows again.
    private(set) var commandToast: String?
    private(set) var commandToastCount = 0
    func showCommandToast(_ text: String) {
        commandToast = text
        commandToastCount += 1
    }
    /// "Always-On Listening…" (record control menu, menu bar item) the first time: the main window shows the consent
    /// sheet.
    var alwaysOnConsentRequested = false
    /// The sidebar's always-on chip has its panel open (a popover). The main window's toast host stays quiet
    /// meanwhile, since the panel shows its own toast.
    var alwaysOnPanelOpen = false
}
