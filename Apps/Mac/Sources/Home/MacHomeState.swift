import Foundation
import Observation
import TranscribeCore
import TranscribeKit

/// The Mac home's own state (redesign of 2026-12-16, `home-timeline.md` "Mac home as built"): which section shows, the
/// header's search, and the sheets the menus ask for. One per app, shared by the home's views and `MacHomeCommands`
/// (the menu bar), like `MacSelection`, so the View menu's Recordings ⌘1 / People ⌘2, Manage Spaces… and Manage Tags…
/// reach the window without a new environment value from `TranscribeMacApp`. In memory only: the search is gone at the
/// next launch, as the old Mac search was. The switcher's space is `AppSettings`'.
/// Where a running recording shows on the Mac (glass build of 2026-12-19): in the main window's detail pane, or in
/// the small recording window (after Pop Out, or a start from the shortcut, the menu bar item or a call prompt).
enum MacRecordingPlacement { case pane, window }

@MainActor @Observable
final class MacHomeState {
    static let shared = MacHomeState()

    /// Recordings or People (the header's Sections control, ⌘1 and ⌘2).
    var pane: MacHomePane = .recordings
    /// The header's search: the person, tag, When and Whose choices, and in `library.searchText` the keyword the
    /// timeline filters by (the field's words 150 ms after the last keystroke). Its `spaceIDs` are never set here: the
    /// switcher's space joins at use (`MacHomeModel.query(_:selectedSpace:)`).
    var query = SearchTabQuery()
    /// The search field's live text (read only by the field and its suggestions, so a keystroke never rebuilds the
    /// timeline).
    var fieldText = ""
    /// People's "Search People" field (board P-Mac-People): narrows the list by name, organisation, sample quote or
    /// recording title (`MacPeopleModel.content`). Its own text, so moving between the sections keeps both searches.
    var peopleSearchText = ""
    // Sheets over the window, asked for by the switcher's "+", the ⋯ menu and the View and File menus.
    var newSpaceRequested = false
    var manageSpacesRequested = false
    var manageTagsRequested = false
    /// A space's page (a switcher name's Open Space).
    var spaceDetail: UUID?

    /// The list's width while its divider is dragged (`MacListDivider`); `AppSettings.macListWidth` otherwise.
    var draggedListWidth: CGFloat?

    /// Where the running recording shows: `.window` after Pop Out or a start from the shortcut, the menu bar item or
    /// a call prompt (`MacRecordingStarter`).
    var recordingPlacement: MacRecordingPlacement = .pane
    /// Chat (⌘J) on the recording pane is open (`MacRecordingPane`).
    var liveChatOpen = false
    /// Help → Get Started: the detail pane shows `MacFirstLaunchPane` until a recording is chosen.
    var getStartedRequested = false
    /// The search field has the focus or holds a query: the scope bar shows (`MacSearchScopeBar`).
    var searchActive = false
    /// The search field has the keyboard focus (`MacHomeSearchText` keeps it in step).
    var searchFieldFocused = false
    /// The pointer is over the scope bar: it stays while one of its menus is used, even if the field lost the focus.
    var scopeBarHovered = false
    /// Bumped to take the keyboard focus out of the search field (the scope bar's Clear).
    var searchBlurRequest = 0
    /// How many rows the timeline shows while a search narrows it; nil with no search. Set by `MacTimelineColumn`,
    /// read by the scope bar's "3 results".
    var searchResultCount: Int?

    /// Clears the search: every choice and the words.
    func clearSearch() {
        query.clearAll()
        fieldText = ""
    }

    /// Shows a section; People clears nothing, so coming back finds the timeline as it was.
    func show(_ pane: MacHomePane) {
        self.pane = pane
    }
}
